#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>

@class UIImage, UIView;

NS_ASSUME_NONNULL_BEGIN

// Main-thread lifecycle; capture and analysis run off the main thread.
@interface MoonlightNeuralCoach : NSObject
- (void)startWithTargetFPS:(NSUInteger)fps;
// Returns NO if there is no compiled model or the capture cannot start.
// The default live mode is read-only. Tracking is a separate opt-in mode.
- (BOOL)startDetectionWithTargetFPS:(NSUInteger)fps;
// Experimental, direct-video-only hybrid visualization; no cursor input.
- (BOOL)startHybridDetectionAdaptive:(BOOL)adaptive latest:(BOOL)latest;
// Explicit follow mode keeps the selected source and refuses silent fallback.
- (BOOL)startFollowingRelative:(BOOL)relative;
- (nullable NSString *)captureError;
- (void)attachDetectionOverlayToView:(UIView *)view;
// The decoder supplies borrowed NV12 frames from the local video path.
- (void)setDecodedVideoAvailable:(BOOL)available reason:(NSString *)reason;
- (void)acceptDecodedVideoFrame:(CVPixelBufferRef)buffer videoRect:(CGRect)videoRect sourceTime:(double)sourceTime;
// The callback receives a point in the attached view's coordinate system.
// Return NO if the stream or selected input destination is unavailable.
// firstFrame resets the relative filter at the beginning of each new hold.
@property(nonatomic,copy,nullable) BOOL (^driveHandler)(short dx,short dy);
@property(nonatomic,copy,nullable) BOOL (^recoilHandler)(short verticalCounts);
- (void)setCursorHandler:(BOOL (^ _Nullable)(CGPoint location, BOOL relative, BOOL firstFrame))handler;
- (void)setTrackingEnabled:(BOOL)enabled relative:(BOOL)relative;
// Only a live Sunshine companion can confirm a cached association.
- (void)resumeSunshineHost:(NSString *)host certificate:(NSData *)certificate
                 needsPIN:(void (^)(NSString *address))needsPIN;
- (void)cancelSunshineProbe;
- (BOOL)beginM2PairingHost:(NSString *)host
               requestPIN:(void (^)(void))requestPIN
                verifiedPIN:(void (^)(void))verifiedPIN
                completion:(void (^)(BOOL success, NSString *message))completion;
- (void)submitM2PairingPIN:(NSString *)pin;
- (void)cancelM2Pairing;
- (void)clearM2Bridge;
- (BOOL)isM2BridgeConfigured;
- (nullable NSString *)m2BridgeHost;
- (NSArray<NSNumber *> *)pcFollowKeys;
+ (NSUInteger)pcFollowKeyLimit;
- (NSString *)pcFollowKeyLabel;
- (BOOL)setPCFollowKeys:(NSArray<NSNumber *> *)keys;
+ (NSString *)pcFollowLabelForKey:(NSUInteger)key;
- (void)stop;
- (void)setPaused:(BOOL)paused;
- (NSString *)report;
- (BOOL)isPreviewEnabled;
- (void)setPreviewEnabled:(BOOL)enabled;
- (nullable UIImage *)previewImage;
@end

NS_ASSUME_NONNULL_END
