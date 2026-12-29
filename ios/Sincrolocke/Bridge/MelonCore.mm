#import "MelonCore.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreGraphics/CoreGraphics.h>

#include "Args.h"
#include "GPU.h"
#include "NDS.h"
#include "NDSCart.h"
#include "SPU.h"

#include <atomic>
#include <chrono>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

static constexpr int kScreenW = 256;
static constexpr int kScreenH = 192;
static constexpr size_t kScreenPixels = kScreenW * kScreenH;
static constexpr size_t kRAMSize = 0x400000;
static constexpr double kSampleRate = 48000.0;

@interface MelonCore () {
    std::unique_ptr<melonDS::NDS> _nds;
    std::mutex _ndsMutex;
    std::mutex _videoMutex;
    std::vector<uint32_t> _topFB;
    std::vector<uint32_t> _bottomFB;
    std::atomic<bool> _running;
    std::atomic<bool> _paused;
    std::atomic<uint32_t> _keyMask;
    std::atomic<bool> _touchActive;
    std::atomic<uint16_t> _touchX;
    std::atomic<uint16_t> _touchY;
    std::atomic<uint64_t> _frames;
    std::thread _emuThread;
    NSString* _rutaSav;
    AVAudioEngine* _audioEngine;
    AVAudioSourceNode* _audioNode;
    std::mutex _audioMutex;
    std::vector<int16_t> _audioRing;
    size_t _audioRead;
    size_t _audioWrite;
    size_t _audioCount;
}
- (void)escribirSav:(const uint8_t*)data length:(uint32_t)len;
@end

extern "C" void SincrolockeOnWriteNDSSave(const uint8_t* savedata, uint32_t savelen, void* userdata)
{
    if (!userdata || !savedata || savelen == 0) return;
    MelonCore* core = (__bridge MelonCore*)userdata;
    [core escribirSav:savedata length:savelen];
}

static CGImageRef CreateCGImageFromBGRA(const uint32_t* pixels)
{
    if (!pixels) return nullptr;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo info = kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst;
    CGContextRef ctx = CGBitmapContextCreate(
        const_cast<uint32_t*>(pixels),
        kScreenW, kScreenH, 8, kScreenW * 4, cs, info);
    CGImageRef img = ctx ? CGBitmapContextCreateImage(ctx) : nullptr;
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    return img;
}

@implementation MelonCore

- (instancetype)init
{
    self = [super init];
    if (self) {
        _topFB.assign(kScreenPixels, 0xFF000000);
        _bottomFB.assign(kScreenPixels, 0xFF000000);
        _running = false;
        _paused = false;
        _keyMask = 0xFFF; // todos soltados
        _touchActive = false;
        _touchX = 0;
        _touchY = 0;
        _frames = 0;
        _audioRing.assign(16384 * 2, 0);
        _audioRead = 0;
        _audioWrite = 0;
        _audioCount = 0;
    }
    return self;
}

- (void)dealloc
{
    [self detener];
}

- (BOOL)ejecutando { return _running.load(); }
- (NSUInteger)framesRenderizados { return (NSUInteger)_frames.load(); }

- (void)escribirSav:(const uint8_t*)data length:(uint32_t)len
{
    if (!_rutaSav || !data || len == 0) return;
    NSData* d = [NSData dataWithBytes:data length:len];
    [d writeToFile:_rutaSav atomically:YES];
}

- (void)configurarAudio
{
    AVAudioSession* session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryAmbient error:nil];
    [session setActive:YES error:nil];

    _audioEngine = [[AVAudioEngine alloc] init];
    AVAudioFormat* fmt = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
                                                          sampleRate:kSampleRate
                                                            channels:2
                                                         interleaved:YES];
    __weak MelonCore* weakSelf = self;
    _audioNode = [[AVAudioSourceNode alloc] initWithFormat:fmt renderBlock:^OSStatus(
        BOOL* isSilence,
        const AudioTimeStamp* timestamp,
        AVAudioFrameCount frameCount,
        AudioBufferList* outputData)
    {
        MelonCore* selfPtr = weakSelf;
        if (!selfPtr || outputData->mNumberBuffers == 0) {
            *isSilence = YES;
            return noErr;
        }
        int16_t* dst = static_cast<int16_t*>(outputData->mBuffers[0].mData);
        size_t need = static_cast<size_t>(frameCount) * 2;
        std::lock_guard<std::mutex> lk(selfPtr->_audioMutex);
        size_t avail = std::min(need, selfPtr->_audioCount);
        for (size_t i = 0; i < avail; ++i) {
            dst[i] = selfPtr->_audioRing[selfPtr->_audioRead];
            selfPtr->_audioRead = (selfPtr->_audioRead + 1) % selfPtr->_audioRing.size();
        }
        selfPtr->_audioCount -= avail;
        if (avail < need) {
            std::memset(dst + avail, 0, (need - avail) * sizeof(int16_t));
        }
        *isSilence = (avail == 0);
        return noErr;
    }];
    [_audioEngine attachNode:_audioNode];
    [_audioEngine connect:_audioNode to:_audioEngine.mainMixerNode format:fmt];
    [_audioEngine startAndReturnError:nil];
}

- (void)detenerAudio
{
    if (_audioEngine) {
        [_audioEngine stop];
        _audioEngine = nil;
        _audioNode = nil;
    }
}

- (BOOL)iniciarConROM:(NSString *)rutaROM
              rutaSav:(NSString *)rutaSav
                error:(NSError * _Nullable * _Nullable)error
{
    [self detener];
    _rutaSav = [rutaSav copy];

    NSData* romData = [NSData dataWithContentsOfFile:rutaROM];
    if (!romData || romData.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"Sincrolocke" code:1 userInfo:@{
                NSLocalizedDescriptionKey: @"No se pudo leer la ROM del locke."
            }];
        }
        return NO;
    }

    auto cart = melonDS::NDSCart::ParseROM(
        static_cast<const uint8_t*>(romData.bytes),
        static_cast<uint32_t>(romData.length),
        (__bridge void*)self);
    if (!cart) {
        if (error) {
            *error = [NSError errorWithDomain:@"Sincrolocke" code:2 userInfo:@{
                NSLocalizedDescriptionKey: @"La ROM del locke no es válida."
            }];
        }
        return NO;
    }

    melonDS::NDSArgs args;
    args.JIT = std::nullopt;
    args.OutputSampleRate = kSampleRate;
    args.BitDepth = melonDS::AudioBitDepth::_16Bit;

    _nds = std::make_unique<melonDS::NDS>(std::move(args), (__bridge void*)self);
    _nds->SetNDSCart(std::move(cart));

    NSData* savData = [NSData dataWithContentsOfFile:rutaSav];
    if (savData && savData.length > 0) {
        _nds->SetNDSSave(static_cast<const uint8_t*>(savData.bytes), static_cast<uint32_t>(savData.length));
    }

    _nds->Reset();
    _nds->Start();

    _running = true;
    _paused = false;
    _frames = 0;

    [self configurarAudio];

    MelonCore* selfPtr = self;
    _emuThread = std::thread([selfPtr]() {
        using clock = std::chrono::steady_clock;
        constexpr auto kFrameDuration = std::chrono::microseconds(16715); // ~59.826 Hz
        auto nextFrame = clock::now();
        int16_t audioBuf[4096];

        while (selfPtr->_running.load()) {
            if (selfPtr->_paused.load()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(16));
                nextFrame = clock::now();
                continue;
            }

            {
                std::lock_guard<std::mutex> lk(selfPtr->_ndsMutex);
                if (!selfPtr->_nds || !selfPtr->_nds->IsRunning()) break;

                selfPtr->_nds->SetKeyMask(selfPtr->_keyMask.load());
                if (selfPtr->_touchActive.load()) {
                    selfPtr->_nds->TouchScreen(selfPtr->_touchX.load(), selfPtr->_touchY.load());
                } else {
                    selfPtr->_nds->ReleaseScreen();
                }

                selfPtr->_nds->RunFrame();

                int fb = selfPtr->_nds->GPU.FrontBuffer;
                const uint32_t* topPtr = selfPtr->_nds->GPU.Framebuffer[fb][0].get();
                const uint32_t* botPtr = selfPtr->_nds->GPU.Framebuffer[fb][1].get();
                if (topPtr || botPtr) {
                    std::lock_guard<std::mutex> vlk(selfPtr->_videoMutex);
                    if (topPtr) std::memcpy(selfPtr->_topFB.data(), topPtr, kScreenPixels * sizeof(uint32_t));
                    if (botPtr) std::memcpy(selfPtr->_bottomFB.data(), botPtr, kScreenPixels * sizeof(uint32_t));
                }

                int availSamples = selfPtr->_nds->SPU.GetOutputSize();
                if (availSamples > 0) {
                    int want = std::min(availSamples, 2048);
                    int got = selfPtr->_nds->SPU.ReadOutput(audioBuf, want);
                    if (got > 0) {
                        std::lock_guard<std::mutex> alk(selfPtr->_audioMutex);
                        size_t count = static_cast<size_t>(got) * 2;
                        for (size_t i = 0; i < count; ++i) {
                            if (selfPtr->_audioCount == selfPtr->_audioRing.size()) {
                                selfPtr->_audioRead = (selfPtr->_audioRead + 1) % selfPtr->_audioRing.size();
                                --selfPtr->_audioCount;
                            }
                            selfPtr->_audioRing[selfPtr->_audioWrite] = audioBuf[i];
                            selfPtr->_audioWrite = (selfPtr->_audioWrite + 1) % selfPtr->_audioRing.size();
                            ++selfPtr->_audioCount;
                        }
                    }
                }
            }

            selfPtr->_frames.fetch_add(1);
            nextFrame += kFrameDuration;
            auto now = clock::now();
            if (nextFrame > now) {
                std::this_thread::sleep_until(nextFrame);
            } else if (now - nextFrame > std::chrono::milliseconds(100)) {
                nextFrame = now;
            }
        }
        selfPtr->_running = false;
    });

    return YES;
}

- (void)pausar:(BOOL)pausado
{
    _paused = (bool)pausado;
}

- (void)guardarPartida
{
    std::lock_guard<std::mutex> lk(_ndsMutex);
    if (!_nds) return;
    const uint8_t* save = _nds->GetNDSSave();
    uint32_t len = _nds->GetNDSSaveLength();
    if (save && len > 0) {
        [self escribirSav:save length:len];
    }
}

- (void)detener
{
    _running = false;
    if (_emuThread.joinable()) {
        _emuThread.join();
    }
    [self detenerAudio];
    [self guardarPartida];
    std::lock_guard<std::mutex> lk(_ndsMutex);
    if (_nds) {
        _nds->Stop();
        _nds.reset();
    }
}

- (void)setKeyMask:(uint32_t)mask { _keyMask = mask; }

- (void)touchScreenX:(uint16_t)x y:(uint16_t)y
{
    _touchX = x < kScreenW ? x : (kScreenW - 1);
    _touchY = y < kScreenH ? y : (kScreenH - 1);
    _touchActive = true;
}

- (void)releaseScreen
{
    _touchActive = false;
}

- (nullable NSData *)copiarRAM
{
    std::lock_guard<std::mutex> lk(_ndsMutex);
    if (!_nds || !_nds->MainRAM) return nil;
    size_t len = std::min<size_t>(kRAMSize, _nds->MainRAMMask + 1);
    if (len < kRAMSize) return nil;
    return [NSData dataWithBytes:_nds->MainRAM length:kRAMSize];
}

- (nullable CGImageRef)copiarPantallaSuperior
{
    std::lock_guard<std::mutex> lk(_videoMutex);
    return CreateCGImageFromBGRA(_topFB.data());
}

- (nullable CGImageRef)copiarPantallaInferior
{
    std::lock_guard<std::mutex> lk(_videoMutex);
    return CreateCGImageFromBGRA(_bottomFB.data());
}

@end
