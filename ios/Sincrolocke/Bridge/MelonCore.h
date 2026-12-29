#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// Envoltorio mínimo alrededor del núcleo de melonDS 1.1 para iOS.
/// Sin savestates ni trucos, respetando el diseño de Sincrolocke.
@interface MelonCore : NSObject

@property (nonatomic, readonly) BOOL ejecutando;
@property (nonatomic, readonly) NSUInteger framesRenderizados;

- (BOOL)iniciarConROM:(NSString *)rutaROM
              rutaSav:(NSString *)rutaSav
                error:(NSError * _Nullable * _Nullable)error;
- (void)detener;
- (void)pausar:(BOOL)pausado;
- (void)guardarPartida;

/// Máscara de botones DS (bits activos en 0, como `NDS::SetKeyMask`).
- (void)setKeyMask:(uint32_t)mask;
- (void)touchScreenX:(uint16_t)x y:(uint16_t)y;
- (void)releaseScreen;

/// Copia atómica de los 4 MiB de MainRAM (`0x02000000..0x02400000`).
- (nullable NSData *)copiarRAM;

/// Imágenes CGImage de las pantallas superior e inferior (256x192).
- (nullable CGImageRef)copiarPantallaSuperior CF_RETURNS_RETAINED;
- (nullable CGImageRef)copiarPantallaInferior CF_RETURNS_RETAINED;

@end

NS_ASSUME_NONNULL_END
