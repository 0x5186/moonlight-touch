#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Main-thread lifecycle; capture and analysis run off the main thread.
@interface MoonlightNeuralCoach : NSObject
- (void)startWithTargetFPS:(NSUInteger)fps;
- (void)stop;
- (void)setPaused:(BOOL)paused;
- (NSString *)report;
@end

NS_ASSUME_NONNULL_END
