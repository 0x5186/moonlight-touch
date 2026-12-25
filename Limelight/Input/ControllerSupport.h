//
//  ControllerSupport.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamConfiguration.h"
#import "Controller.h"

@class OnScreenControls;

@protocol ControllerSupportDelegate <NSObject>

- (void) gamepadPresenceChanged;
- (void) mousePresenceChanged;
- (void) streamExitRequested;

@end

@interface ControllerSupport : NSObject

-(id) initWithConfig:(StreamConfiguration*)streamConfig delegate:(id<ControllerSupportDelegate>)delegate;
-(void) connectionEstablished;
-(BOOL)setFollowStickX:(short)x y:(short)y;
-(void)clearFollowStick;

-(void) initAutoOnScreenControlMode:(OnScreenControls*)osc;
-(void) cleanup;
-(Controller*) getOscController;

// Session-only, explicit virtual HUD input experiment.
@property (nonatomic, readonly) NSInteger touchRightPattern;
@property (nonatomic, readonly) BOOL touchLeftPatternEnabled;
@property (nonatomic, readonly) BOOL touchRealtimeMovementEnabled;
-(void) configureTouchRealtimeMovementEnabled:(BOOL)enabled;
-(void) setTouchMovementManualHeld:(BOOL)held;
@property (nonatomic, readonly) BOOL touchRecoilEnabled;
@property (nonatomic, readonly) BOOL touchJitterEnabled;
@property (nonatomic, readonly) NSInteger touchRecoilStrength;
@property (nonatomic, readonly) NSInteger touchJitterStrength;
-(void) configureTouchRecoil:(BOOL)recoil strength:(NSInteger)recoilStrength jitter:(BOOL)jitter intensity:(NSInteger)jitterStrength;
@property (nonatomic, readonly) NSInteger touchPatternStrength;
@property (nonatomic, readonly) NSInteger touchMovementStrength;
@property (nonatomic, readonly) NSInteger touchMovementIntervalMs;
-(void) configureTouchMovementEnabled:(BOOL)enabled strength:(NSInteger)strength intervalMs:(NSInteger)intervalMs;
-(void) configureTouchPatternsRight:(NSInteger)right left:(BOOL)left strength:(NSInteger)strength;
-(void) setTouchPatternAvailable:(BOOL)available;

-(void) updateLeftStick:(Controller*)controller x:(short)x y:(short)y;
-(void) updateRightStick:(Controller*)controller x:(short)x y:(short)y;

-(void) updateLeftTrigger:(Controller*)controller left:(unsigned char)left;
-(void) updateRightTrigger:(Controller*)controller right:(unsigned char)right;
-(void) updateTriggers:(Controller*)controller left:(unsigned char)left right:(unsigned char)right;

-(void) updateButtonFlags:(Controller*)controller flags:(int)flags;
-(void) setButtonFlag:(Controller*)controller flags:(int)flags;
-(void) clearButtonFlag:(Controller*)controller flags:(int)flags;

-(void) updateFinished:(Controller*)controller;

-(void) rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor;
-(void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger;
-(void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz;
-(void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b;

+(int) getConnectedGamepadMask:(StreamConfiguration*)streamConfig;

-(NSUInteger) getConnectedGamepadCount;

@end
