#import <Foundation/Foundation.h>

@class UIImage, UIView;

NS_ASSUME_NONNULL_BEGIN

// Main-thread lifecycle; capture and analysis run off the main thread.
@interface MoonlightNeuralCoach : NSObject
- (void)startWithTargetFPS:(NSUInteger)fps;
// Returns NO if there is no compiled model or the capture cannot start.
// The live mode is opt-in and never sends input events.
- (BOOL)startDetectionWithTargetFPS:(NSUInteger)fps;
- (void)attachDetectionOverlayToView:(UIView *)view;
- (void)stop;
- (void)setPaused:(BOOL)paused;
- (NSString *)report;
- (BOOL)isPreviewEnabled;
- (void)setPreviewEnabled:(BOOL)enabled;
- (nullable UIImage *)previewImage;
@end

NS_ASSUME_NONNULL_END
