//
//  StreamView.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "ControllerSupport.h"
#import "OnScreenControls.h"
#import "Moonlight-Swift.h"
#import "StreamConfiguration.h"
#import <CoreVideo/CoreVideo.h>

@protocol UserInteractionDelegate <NSObject>

- (void) userInteractionBegan;
- (void) userInteractionEnded;

@end

#if TARGET_OS_TV
@interface StreamView : UIView <X1KitMouseDelegate, UITextFieldDelegate>
#else
@interface StreamView : UIView <X1KitMouseDelegate, UITextFieldDelegate, UIPointerInteractionDelegate>
#endif

- (void) setupStreamView:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
                  config:(StreamConfiguration*)streamConfig;
- (void) showOnScreenControls;
- (void) beginHUDEditing;
- (OnScreenControlsLevel) getCurrentOscState;

#if !TARGET_OS_TV
// Called on the main thread with a borrowed decoded frame and its video rect.
@property(nonatomic,copy) void (^neuralVideoFrameHandler)(CVPixelBufferRef buffer, CGRect videoRect, double sourceTime);
@property(nonatomic,copy) void (^neuralVideoStateHandler)(BOOL available, NSString *reason);
// Main-thread only: skip presentation for an explicit, read-only benchmark.
@property(atomic) BOOL neuralSuppressPresentation;
- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse;
// Absolute desktop pointer only. Reject points outside the video area.
- (BOOL)sendNeuralCursorPoint:(CGPoint)location;
// Explicit separate opt-in mode for a full-screen pointer-lock demo.
- (BOOL)sendNeuralRelativeCursorPoint:(CGPoint)location reset:(BOOL)reset;
#endif

@end
