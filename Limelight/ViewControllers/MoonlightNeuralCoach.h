#import <Foundation/Foundation.h>

@class UIImage;

NS_ASSUME_NONNULL_BEGIN

// Main-thread lifecycle; capture and analysis run off the main thread.
@interface MoonlightNeuralCoach : NSObject
- (void)startWithTargetFPS:(NSUInteger)fps;
- (void)stop;
- (void)setPaused:(BOOL)paused;
- (NSString *)report;
- (BOOL)isPreviewEnabled;
- (void)setPreviewEnabled:(BOOL)enabled;
- (nullable UIImage *)previewImage;
@end

NS_ASSUME_NONNULL_END
