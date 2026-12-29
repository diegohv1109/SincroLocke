#include "Platform.h"
#include "SPI_Firmware.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <unistd.h>

#import <Foundation/Foundation.h>

// Callback para guardar locke.sav de forma atómica desde WriteNDSSave.
extern "C" void SincrolockeOnWriteNDSSave(const uint8_t* savedata, uint32_t savelen, void* userdata);

namespace melonDS::Platform
{

struct FileHandle
{
    FILE* f;
};

struct Thread
{
    std::thread t;
    explicit Thread(std::function<void()> fn) : t(std::move(fn)) {}
};

struct Semaphore
{
    std::mutex m;
    std::condition_variable cv;
    int count = 0;
};

struct Mutex
{
    std::mutex m;
};

static std::string LocalBaseDir()
{
    @autoreleasepool {
        NSArray<NSURL*>* urls = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                                       inDomains:NSUserDomainMask];
        NSURL* dir = [[urls firstObject] URLByAppendingPathComponent:@"Sincrolocke/melonds" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
        return std::string([[dir path] UTF8String]);
    }
}

static const char* ModeString(FileMode mode)
{
    bool r = (mode & Read) != 0;
    bool w = (mode & Write) != 0;
    bool preserve = (mode & Preserve) != 0;
    bool append = (mode & Append) != 0;
    bool text = (mode & Text) != 0;

    if (append) return r ? (text ? "a+" : "a+b") : (text ? "a" : "ab");
    if (r && w) return preserve ? (text ? "r+" : "r+b") : (text ? "w+" : "w+b");
    if (w) return preserve ? (text ? "r+" : "r+b") : (text ? "w" : "wb");
    return text ? "r" : "rb";
}

void SignalStop(StopReason, void*) {}

std::string GetLocalFilePath(const std::string& filename)
{
    if (!filename.empty() && filename[0] == '/') return filename;
    return LocalBaseDir() + "/" + filename;
}

FileHandle* OpenFile(const std::string& path, FileMode mode)
{
    bool w = (mode & Write) != 0;
    bool noCreate = (mode & NoCreate) != 0;
    bool preserve = (mode & Preserve) != 0;
    if (w && preserve && !noCreate && access(path.c_str(), F_OK) != 0)
    {
        FILE* cf = std::fopen(path.c_str(), "wb");
        if (cf) std::fclose(cf);
    }
    FILE* f = std::fopen(path.c_str(), ModeString(mode));
    if (!f) return nullptr;
    return new FileHandle{f};
}

FileHandle* OpenLocalFile(const std::string& path, FileMode mode)
{
    return OpenFile(GetLocalFilePath(path), mode);
}

bool FileExists(const std::string& name)
{
    return access(name.c_str(), F_OK) == 0;
}

bool LocalFileExists(const std::string& name)
{
    return FileExists(GetLocalFilePath(name));
}

bool CheckFileWritable(const std::string& filepath)
{
    FILE* f = std::fopen(filepath.c_str(), "ab");
    if (!f) return false;
    std::fclose(f);
    return true;
}

bool CheckLocalFileWritable(const std::string& filepath)
{
    return CheckFileWritable(GetLocalFilePath(filepath));
}

bool CloseFile(FileHandle* file)
{
    if (!file) return false;
    bool ok = std::fclose(file->f) == 0;
    delete file;
    return ok;
}

bool IsEndOfFile(FileHandle* file)
{
    return !file || std::feof(file->f) != 0;
}

bool FileReadLine(char* str, int count, FileHandle* file)
{
    return file && std::fgets(str, count, file->f) != nullptr;
}

u64 FilePosition(FileHandle* file)
{
    if (!file) return 0;
    long p = std::ftell(file->f);
    return p < 0 ? 0 : static_cast<u64>(p);
}

bool FileSeek(FileHandle* file, s64 offset, FileSeekOrigin origin)
{
    if (!file) return false;
    int whence = SEEK_SET;
    if (origin == FileSeekOrigin::Current) whence = SEEK_CUR;
    else if (origin == FileSeekOrigin::End) whence = SEEK_END;
    return std::fseek(file->f, static_cast<long>(offset), whence) == 0;
}

void FileRewind(FileHandle* file)
{
    if (file) std::rewind(file->f);
}

u64 FileRead(void* data, u64 size, u64 count, FileHandle* file)
{
    if (!file) return 0;
    return std::fread(data, static_cast<size_t>(size), static_cast<size_t>(count), file->f);
}

bool FileFlush(FileHandle* file)
{
    return file && std::fflush(file->f) == 0;
}

u64 FileWrite(const void* data, u64 size, u64 count, FileHandle* file)
{
    if (!file) return 0;
    return std::fwrite(data, static_cast<size_t>(size), static_cast<size_t>(count), file->f);
}

u64 FileWriteFormatted(FileHandle* file, const char* fmt, ...)
{
    if (!file) return 0;
    va_list args;
    va_start(args, fmt);
    int written = std::vfprintf(file->f, fmt, args);
    va_end(args);
    return written < 0 ? 0 : static_cast<u64>(written);
}

u64 FileLength(FileHandle* file)
{
    if (!file) return 0;
    long cur = std::ftell(file->f);
    if (cur < 0) return 0;
    std::fseek(file->f, 0, SEEK_END);
    long end = std::ftell(file->f);
    std::fseek(file->f, cur, SEEK_SET);
    return end < 0 ? 0 : static_cast<u64>(end);
}

void Log(LogLevel level, const char* fmt, ...)
{
    if (level < Warn) return;
    va_list args;
    va_start(args, fmt);
    char buf[512];
    std::vsnprintf(buf, sizeof(buf), fmt, args);
    va_end(args);
    NSLog(@"[melonDS] %s", buf);
}

Thread* Thread_Create(std::function<void()> func)
{
    return new Thread(std::move(func));
}

void Thread_Free(Thread* thread)
{
    if (!thread) return;
    if (thread->t.joinable()) thread->t.detach();
    delete thread;
}

void Thread_Wait(Thread* thread)
{
    if (thread && thread->t.joinable()) thread->t.join();
}

Semaphore* Semaphore_Create() { return new Semaphore(); }
void Semaphore_Free(Semaphore* sema) { delete sema; }

void Semaphore_Reset(Semaphore* sema)
{
    if (!sema) return;
    std::lock_guard<std::mutex> lk(sema->m);
    sema->count = 0;
}

void Semaphore_Wait(Semaphore* sema)
{
    if (!sema) return;
    std::unique_lock<std::mutex> lk(sema->m);
    sema->cv.wait(lk, [&] { return sema->count > 0; });
    --sema->count;
}

bool Semaphore_TryWait(Semaphore* sema, int timeout_ms)
{
    if (!sema) return false;
    std::unique_lock<std::mutex> lk(sema->m);
    if (timeout_ms <= 0)
    {
        if (sema->count <= 0) return false;
        --sema->count;
        return true;
    }
    if (!sema->cv.wait_for(lk, std::chrono::milliseconds(timeout_ms), [&] { return sema->count > 0; }))
        return false;
    --sema->count;
    return true;
}

void Semaphore_Post(Semaphore* sema, int count)
{
    if (!sema || count <= 0) return;
    std::lock_guard<std::mutex> lk(sema->m);
    sema->count += count;
    if (count == 1) sema->cv.notify_one();
    else sema->cv.notify_all();
}

Mutex* Mutex_Create() { return new Mutex(); }
void Mutex_Free(Mutex* mutex) { delete mutex; }
void Mutex_Lock(Mutex* mutex) { if (mutex) mutex->m.lock(); }
void Mutex_Unlock(Mutex* mutex) { if (mutex) mutex->m.unlock(); }
bool Mutex_TryLock(Mutex* mutex) { return mutex && mutex->m.try_lock(); }

void Sleep(u64 usecs)
{
    std::this_thread::sleep_for(std::chrono::microseconds(usecs));
}

u64 GetMSCount()
{
    auto now = std::chrono::steady_clock::now().time_since_epoch();
    return static_cast<u64>(std::chrono::duration_cast<std::chrono::milliseconds>(now).count());
}

u64 GetUSCount()
{
    auto now = std::chrono::steady_clock::now().time_since_epoch();
    return static_cast<u64>(std::chrono::duration_cast<std::chrono::microseconds>(now).count());
}

void WriteNDSSave(const u8* savedata, u32 savelen, u32, u32, void* userdata)
{
    SincrolockeOnWriteNDSSave(savedata, savelen, userdata);
}

void WriteGBASave(const u8*, u32, u32, u32, void*) {}
void WriteFirmware(const Firmware&, u32, u32, void*) {}
void WriteDateTime(int, int, int, int, int, int, void*) {}

void MP_Begin(void*) {}
void MP_End(void*) {}
int MP_SendPacket(u8*, int, u64, void*) { return 0; }
int MP_RecvPacket(u8*, u64*, void*) { return 0; }
int MP_SendCmd(u8*, int, u64, void*) { return 0; }
int MP_SendReply(u8*, int, u64, u16, void*) { return 0; }
int MP_SendAck(u8*, int, u64, void*) { return 0; }
int MP_RecvHostPacket(u8*, u64*, void*) { return 0; }
u16 MP_RecvReplies(u8*, u64, u16, void*) { return 0; }

int Net_SendPacket(u8*, int, void*) { return 0; }
int Net_RecvPacket(u8*, void*) { return 0; }

void Camera_Start(int, void*) {}
void Camera_Stop(int, void*) {}
void Camera_CaptureFrame(int, u32*, int, int, bool, void*) {}

void Mic_Start(void*) {}
void Mic_Stop(void*) {}
int Mic_ReadInput(s16* data, int maxlength, void*)
{
    if (data && maxlength > 0) std::memset(data, 0, static_cast<size_t>(maxlength) * sizeof(s16));
    return 0;
}

struct AACDecoder {};
AACDecoder* AAC_Init() { return nullptr; }
void AAC_DeInit(AACDecoder*) {}
bool AAC_Configure(AACDecoder*, int, int) { return false; }
bool AAC_DecodeFrame(AACDecoder*, const void*, int, void*, int) { return false; }

bool Addon_KeyDown(KeyType, void*) { return false; }
void Addon_RumbleStart(u32, void*) {}
void Addon_RumbleStop(void*) {}
float Addon_MotionQuery(MotionQueryType, void*) { return 0.f; }

DynamicLibrary* DynamicLibrary_Load(const char*) { return nullptr; }
void DynamicLibrary_Unload(DynamicLibrary*) {}
void* DynamicLibrary_LoadFunction(DynamicLibrary*, const char*) { return nullptr; }

} // namespace melonDS::Platform
