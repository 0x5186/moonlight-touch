//
//  OnScreenControls.m
//  Moonlight
//
//  Created by Diego Waxemberg on 12/28/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "OnScreenControls.h"
#import "StreamView.h"
#import "ControllerSupport.h"
#import "Controller.h"
#include "Limelight.h"
#include <math.h>

#define UPDATE_BUTTON(x, y) (buttonFlags = \
(y) ? (buttonFlags | (x)) : (buttonFlags & ~(x)))

@interface OnScreenControls ()
- (void)updateControls;
- (void)hudCancel;
- (void)resetRelativeAim;
- (void)releaseTouchInputs;
- (BOOL)isMNKMode;
- (void)setMNKMode:(BOOL)enabled;
- (void)beginHUDEditing;
- (NSString *)hudLayoutKey;
- (NSString *)mnkBindingNameForSlot:(NSString *)slot;
- (void)clearMNKLabels;
- (void)drawMNKLabels;
- (NSArray<NSString *> *)mnkSlots;
- (NSDictionary<NSString *, CALayer *> *)hudButtons;
- (NSArray<NSString *> *)normalizeKeys:(id)raw;
- (void)rebuildCustomLayers;
- (NSMutableArray<NSDictionary *> *)loadCustomButtonsRaw;
- (void)saveCustomButtonsRaw:(NSArray<NSDictionary *> *)arr;
- (BOOL)isCustomButtonID:(NSString *)bid;
- (void)updateCustomButtonFrame:(UIButton *)b;
- (void)hudSelect:(UIButton *)b;
- (void)hudSelectCustom:(UIButton *)b;
- (void)hudDrag:(UIPanGestureRecognizer *)g;
- (void)hudDragCustom:(UIPanGestureRecognizer *)g;
- (void)hudAdjust:(UISlider *)slider;
- (void)hudRecord:(UIButton *)b;
- (void)hudAddCustom:(UIButton *)sender;
- (void)hudDeleteCustom:(UILongPressGestureRecognizer *)g;
- (void)hudSave;
- (void)hudReset;
- (BOOL)mnkTouchDown:(NSSet *)touches;
- (BOOL)mnkTouchMoved:(NSSet *)touches;
- (BOOL)mnkTouchUp:(NSSet *)touches;
- (void)mnkMove:(CGPoint)p;
- (void)mnkAim:(CGPoint)p;
- (char)mnkModifiers;
- (void)mnkSend:(NSNumber *)code down:(BOOL)down;
- (void)mnkHold:(NSNumber *)code;
- (void)mnkRelease:(NSNumber *)code;
- (void)mnkSetDirections:(NSSet<NSNumber *> *)next;
@end

@implementation OnScreenControls {
    CALayer* _aButton;
    CALayer* _bButton;
    CALayer* _xButton;
    CALayer* _yButton;
    CALayer* _upButton;
    CALayer* _downButton;
    CALayer* _leftButton;
    CALayer* _rightButton;
    CALayer* _leftStickBackground;
    CALayer* _leftStick;
    CALayer* _rightStickBackground;
    CALayer* _rightStick;
    CALayer* _startButton;
    CALayer* _selectButton;
    CALayer* _r1Button;
    CALayer* _r2Button;
    CALayer* _r3Button;
    CALayer* _l1Button;
    CALayer* _l2Button;
    CALayer* _l3Button;
    
    UITouch* _aTouch;
    UITouch* _bTouch;
    UITouch* _xTouch;
    UITouch* _yTouch;
    UITouch* _dpadTouch;
    UITouch* _lsTouch;
    UITouch* _rsTouch;
    CGPoint _rsAnchor;
    CGPoint _aimPrevious;
    NSTimeInterval _aimTimestamp;
    CGPoint _aimFiltered;
    NSUInteger _aimGeneration;
    UITouch* _startTouch;
    UITouch* _selectTouch;
    UITouch* _r1Touch;
    UITouch* _r2Touch;
    UITouch* _r3Touch;
    UITouch* _l1Touch;
    UITouch* _l2Touch;
    UITouch* _l3Touch;
    
    NSDate* l3TouchStart;
    
    BOOL l3Set;
    BOOL r3Set;
    
    BOOL _iPad;
    CGRect _controlArea;
    UIView* _view;
    OnScreenControlsLevel _level;
    BOOL _visible;
    
    ControllerSupport *_controllerSupport;
    Controller *_controller;
    NSMutableArray* _deadTouches;
    BOOL _swapABXY;
    UIView *_hudEditor;
    NSMutableDictionary *_hudDraft;
    NSString *_hudSelected;
    UISlider *_hudSize;
    UISlider *_hudOpacity;
    NSMutableDictionary *_hudPreviews;
    BOOL _mnkMode;
    NSMapTable<UITouch *, NSArray<NSNumber *> *> *_mnkButtons;
    NSMutableDictionary<NSNumber *, NSNumber *> *_mnkHeld;
    NSSet<NSNumber *> *_mnkDirections;
    UITouch *_mnkMoveTouch;
    UITouch *_mnkAimTouch;
    CGPoint _mnkPrevious;
    CGPoint _mnkRemainder;

    // Boutons virtuels MNK
    NSMutableDictionary<NSString *, CALayer *> *_customLayers;
    NSMapTable<UITouch *, NSString *> *_customButtonTouches;
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *_customHeld;
    NSInteger _customButtonCounter;
}

static const float EDGE_WIDTH = .05;

static const float BUTTON_DIST = 20;
static float BUTTON_CENTER_X;
static float BUTTON_CENTER_Y;

static const float D_PAD_DIST = 10;
static float D_PAD_CENTER_X;
static float D_PAD_CENTER_Y;

static const float DEAD_ZONE_PADDING = 15;

static const double STICK_CLICK_RATE = 100;
static const float STICK_DEAD_ZONE = .1;
static float STICK_INNER_SIZE;
static float STICK_OUTER_SIZE;
static float LS_CENTER_X;
static float LS_CENTER_Y;
static float RS_CENTER_X;
static float RS_CENTER_Y;

static float START_X;
static float START_Y;

static float SELECT_X;
static float SELECT_Y;

static float R1_X;
static float R1_Y;
static float R2_X;
static float R2_Y;
static float R3_X;
static float R3_Y;
static float L1_X;
static float L1_Y;
static float L2_X;
static float L2_Y;
static float L3_X;
static float L3_Y;

- (id) initWithView:(UIView*)view controllerSup:(ControllerSupport*)controllerSupport streamConfig:(StreamConfiguration*)streamConfig {
    self = [self init];
    _view = view;
    _controllerSupport = controllerSupport;
    _controller = [controllerSupport getOscController];
    _deadTouches = [[NSMutableArray alloc] init];
    _mnkButtons = [NSMapTable strongToStrongObjectsMapTable];
    _mnkHeld = [NSMutableDictionary dictionary];
    _mnkDirections = [NSSet set];
    _swapABXY = streamConfig.swapABXYButtons;
    
    _iPad = ([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad);
    _controlArea = CGRectMake(0, 0, _view.frame.size.width, _view.frame.size.height);
    if (_iPad)
    {
        // Cut down the control area on an iPad so the controls are more reachable
        _controlArea.size.height = _view.frame.size.height / 2.0;
        _controlArea.origin.y = _view.frame.size.height - _controlArea.size.height;
    }
    else
    {
        _controlArea.origin.x = _controlArea.size.width * EDGE_WIDTH;
        _controlArea.size.width -= _controlArea.origin.x * 2;
    }
    
    _aButton = [CALayer layer];
    _bButton = [CALayer layer];
    _xButton = [CALayer layer];
    _yButton = [CALayer layer];
    _upButton = [CALayer layer];
    _downButton = [CALayer layer];
    _leftButton = [CALayer layer];
    _rightButton = [CALayer layer];
    _l1Button = [CALayer layer];
    _r1Button = [CALayer layer];
    _l2Button = [CALayer layer];
    _r2Button = [CALayer layer];
    _l3Button = [CALayer layer];
    _r3Button = [CALayer layer];
    _startButton = [CALayer layer];
    _selectButton = [CALayer layer];
    _leftStickBackground = [CALayer layer];
    _rightStickBackground = [CALayer layer];
    _leftStick = [CALayer layer];
    _rightStick = [CALayer layer];

    // Boutons virtuels MNK
    _customLayers = [NSMutableDictionary dictionary];
    _customButtonTouches = [NSMapTable strongToStrongObjectsMapTable];
    _customHeld = [NSMutableDictionary dictionary];
    _customButtonCounter = 0;
    
    return self;
}

- (void) show {
    _visible = YES;
        
    [self updateControls];
}

- (void) setLevel:(OnScreenControlsLevel)level {
    if (_level != level && _mnkMode) {
        [self releaseTouchInputs];
        if (level != OnScreenControlsLevelFull) {
            [self hudCancel];
            _mnkMode = NO;
        }
    }
    _level = level;
    
    // Only update controls if we're showing, otherwise
    // show will do it for us.
    if (_visible) {
        [self updateControls];
    }
}

- (OnScreenControlsLevel) getLevel {
    return _level;
}


- (NSString *)hudLayoutKey {
    return _mnkMode ? @"MoonlightTouchMNKHUD1" : @"MoonlightTouchHUD1";
}

- (NSDictionary *)hudButtons {
    return @{@"A":_aButton,@"B":_bButton,@"X":_xButton,@"Y":_yButton,
      @"Up":_upButton,@"Down":_downButton,@"Left":_leftButton,@"Right":_rightButton,
      @"Start":_startButton,@"Select":_selectButton,@"LB":_l1Button,@"RB":_r1Button,
      @"LT":_l2Button,@"RT":_r2Button,@"L3":_l3Button,@"R3":_r3Button,@"LS":_leftStickBackground};
}

#pragma mark - Boutons virtuels : persistance

static NSString *const kCustomButtonsKey = @"MoonlightTouchMNKCustomButtons1";

- (NSMutableArray<NSDictionary *> *)loadCustomButtonsRaw {
    NSArray *arr = [[NSUserDefaults standardUserDefaults] arrayForKey:kCustomButtonsKey];
    return arr ? [arr mutableCopy] : [NSMutableArray array];
}

- (void)saveCustomButtonsRaw:(NSArray<NSDictionary *> *)arr {
    [[NSUserDefaults standardUserDefaults] setObject:arr forKey:kCustomButtonsKey];
}

- (NSArray<NSDictionary *> *)customButtons {
    return [self loadCustomButtonsRaw];
}

- (BOOL)isCustomButtonID:(NSString *)bid {
    for (NSDictionary *e in [self loadCustomButtonsRaw])
        if ([e[@"id"] isEqual:bid]) return YES;
    return NO;
}

- (NSString *)addCustomButtonAtPosition:(CGPoint)pos size:(CGSize)size {
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    _customButtonCounter++;
    NSString *bid = [NSString stringWithFormat:@"custom%ld_%@",
                     (long)_customButtonCounter,
                     [[NSUUID UUID].UUIDString substringToIndex:6]];
    NSDictionary *entry = @{@"id":bid,
        @"x":@(pos.x),@"y":@(pos.y),
        @"w":@(size.width),@"h":@(size.height),
        @"keys":@[]};
    [arr addObject:entry];
    [self saveCustomButtonsRaw:arr];
    [self rebuildCustomLayers];
    if (_visible) [self updateControls];
    return bid;
}

- (BOOL)removeCustomButtonWithID:(NSString *)bid {
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    NSIndexSet *toRemove = [arr indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop){
        return [e[@"id"] isEqual:bid];
    }];
    if (!toRemove.count) return NO;
    [arr removeObjectsAtIndexes:toRemove];
    [self saveCustomButtonsRaw:arr];
    [_customLayers[bid] removeFromSuperlayer];
    [_customLayers removeObjectForKey:bid];
    [_customHeld removeObjectForKey:bid];
    return YES;
}

- (NSArray<NSString *> *)mnkKeysForCustomButton:(NSString *)bid {
    for (NSDictionary *e in [self loadCustomButtonsRaw]) {
        if ([e[@"id"] isEqual:bid]) return [self normalizeKeys:e[@"keys"]];
    }
    return @[];
}

- (BOOL)setMNKKeys:(NSArray<NSString *> *)keys forCustomButton:(NSString *)bid {
    NSMutableArray *valid = [NSMutableArray array];
    for (NSString *k in keys) if ([self mnkKeyCodes][k]) [valid addObject:k];
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    BOOL found = NO;
    for (NSMutableDictionary *e in arr) {
        if ([e[@"id"] isEqual:bid]) {
            e[@"keys"] = valid;
            found = YES; break;
        }
    }
    if (!found) return NO;
    [self saveCustomButtonsRaw:arr];
    if (_visible) [self updateControls];
    return YES;
}

- (void)rebuildCustomLayers {
    for (CALayer *l in _customLayers.allValues) [l removeFromSuperlayer];
    [_customLayers removeAllObjects];
    if (_level != OnScreenControlsLevelFull) return;

    CGSize screen = _view.bounds.size;
    if (screen.width <= 0 || screen.height <= 0) return;

    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (NSDictionary *e in [self loadCustomButtonsRaw]) {
        CALayer *layer = [CALayer layer];
        layer.name = @"MoonlightCustomButton";
        layer.frame = CGRectMake([e[@"x"] doubleValue]*screen.width,
                                 [e[@"y"] doubleValue]*screen.height,
                                 [e[@"w"] doubleValue]*screen.width,
                                 [e[@"h"] doubleValue]*screen.height);
        layer.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35].CGColor;
        layer.borderColor = [UIColor colorWithRed:0.4 green:0.9 blue:1 alpha:0.9].CGColor;
        layer.borderWidth = 1.5;
        layer.cornerRadius = MIN(layer.bounds.size.width, layer.bounds.size.height)/3;
        layer.hidden = YES; // visible seulement en MNK
        [_view.layer addSublayer:layer];
        _customLayers[e[@"id"]] = layer;
    }
    [CATransaction commit];
}

#pragma mark - Bindings multi-keys

- (NSArray<NSString *> *)normalizeKeys:(id)raw {
    if ([raw isKindOfClass:NSString.class]) {
        return [(NSString *)raw length] ? @[raw] : @[];
    }
    if ([raw isKindOfClass:NSArray.class]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id k in raw) if ([k isKindOfClass:NSString.class] && [self mnkKeyCodes][k]) [out addObject:k];
        return out;
    }
    return @[];
}

- (NSString *)mnkBindingNameForSlot:(NSString *)slot {
    NSDictionary *defaults = @{@"A":@"Space",@"B":@"Ctrl",@"X":@"R",@"Y":@"E",
        @"LT":@"Mouse Right",@"RT":@"Mouse Left",@"LB":@"Q",@"RB":@"F",
        @"Up":@"1",@"Down":@"2",@"Left":@"3",@"Right":@"4",
        @"Start":@"Esc",@"Select":@"Tab"};
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults]
        dictionaryForKey:@"MoonlightTouchMNKBindings1"];
    NSArray *keys = [self normalizeKeys:saved[slot]];
    if (keys.count) return keys.firstObject;
    return defaults[slot] ?: @"";
}

- (NSArray<NSString *> *)mnkKeysForSlot:(NSString *)slot {
    NSDictionary *defaults = @{@"A":@[@"Space"],@"B":@[@"Ctrl"],@"X":@[@"R"],@"Y":@[@"E"],
        @"LT":@[@"Mouse Right"],@"RT":@[@"Mouse Left"],@"LB":@[@"Q"],@"RB":@[@"F"],
        @"Up":@[@"1"],@"Down":@[@"2"],@"Left":@[@"3"],@"Right":@[@"4"],
        @"Start":@[@"Esc"],@"Select":@[@"Tab"]};
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults]
        dictionaryForKey:@"MoonlightTouchMNKBindings1"];
    NSArray *keys = [self normalizeKeys:saved[slot]];
    if (keys.count) return keys;
    NSArray *def = defaults[slot];
    return [def isKindOfClass:NSArray.class] ? def : (def ? @[def] : @[]);
}

- (BOOL)setMNKKeys:(NSArray<NSString *> *)keys forSlot:(NSString *)slot {
    if (![[self mnkSlots] containsObject:slot]) return NO;
    NSMutableArray *valid = [NSMutableArray array];
    for (NSString *k in keys) if ([self mnkKeyCodes][k]) [valid addObject:k];
    if (!valid.count) return NO;
    [self releaseTouchInputs];
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map = [[d dictionaryForKey:@"MoonlightTouchMNKBindings1"] mutableCopy]
                                ?: [NSMutableDictionary dictionary];
    map[slot] = valid;
    [d setObject:map forKey:@"MoonlightTouchMNKBindings1"];
    if (_visible) [self updateControls];
    return YES;
}

- (BOOL)addMNKKey:(NSString *)key forSlot:(NSString *)slot {
    if (![self mnkKeyCodes][key]) return NO;
    NSMutableArray *keys = [[self mnkKeysForSlot:slot] mutableCopy];
    if ([keys containsObject:key]) return YES;
    [keys addObject:key];
    return [self setMNKKeys:keys forSlot:slot];
}

- (BOOL)removeMNKKey:(NSString *)key forSlot:(NSString *)slot {
    NSMutableArray *keys = [[self mnkKeysForSlot:slot] mutableCopy];
    if (![keys containsObject:key]) return NO;
    [keys removeObject:key];
    if (!keys.count) return NO;
    return [self setMNKKeys:keys forSlot:slot];
}

#pragma mark - HUD édition

- (void)applyHUDLayout {
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self hudLayoutKey]];
    CGSize size = _view.bounds.size;
    if (size.width <= 0 || size.height <= 0) return;
    NSDictionary *buttons = [self hudButtons];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (NSString *key in buttons) {
        CALayer *layer = buttons[key]; NSDictionary *entry = saved[key];
        layer.opacity = entry ? [entry[@"opacity"] floatValue] : 1;
        if (!entry || !layer.superlayer) continue;
        layer.bounds = CGRectMake(0,0,[entry[@"w"] doubleValue]*size.width,[entry[@"h"] doubleValue]*size.height);
        layer.position = CGPointMake([entry[@"x"] doubleValue]*size.width,[entry[@"y"] doubleValue]*size.height);
    }
    if (_leftStickBackground.superlayer) {
        UIImage *outer = [UIImage imageNamed:@"StickOuter"];
        UIImage *inner = [UIImage imageNamed:@"StickInner"];
        CGFloat scale = _leftStickBackground.bounds.size.width / MAX(1, outer.size.width);
        _leftStick.bounds = CGRectMake(0,0,inner.size.width*scale,inner.size.height*scale);
        _leftStick.position = _leftStickBackground.position;
        _leftStick.opacity = _leftStickBackground.opacity;
    }
    [CATransaction commit];
}

- (void)beginHUDEditing {
    if (_hudEditor || _level != OnScreenControlsLevelFull) return;
    [self releaseTouchInputs];
    _hudDraft = [NSMutableDictionary dictionary]; _hudPreviews = [NSMutableDictionary dictionary];
    _hudEditor = [[UIView alloc] initWithFrame:_view.bounds];
    _hudEditor.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    [_view addSubview:_hudEditor];
    CGSize size = _hudEditor.bounds.size;
    NSDictionary *buttons = [self hudButtons];
    for (NSString *key in buttons) {
        CALayer *layer = buttons[key]; if (!layer.superlayer) continue;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = layer.frame; b.accessibilityIdentifier = key;
        [b setTitle:(_mnkMode && ![key isEqualToString:@"LS"] ? [self mnkBindingNameForSlot:key] : key) forState:UIControlStateNormal]; [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithWhite:0.3 alpha:0.8]; b.layer.borderWidth = 1; b.layer.borderColor = UIColor.whiteColor.CGColor;
        [b addTarget:self action:@selector(hudSelect:) forControlEvents:UIControlEventTouchUpInside];
        [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(hudDrag:)]];
        [_hudEditor addSubview:b]; _hudPreviews[key] = b;
        _hudDraft[key] = [@{@"x":@(b.center.x/size.width),@"y":@(b.center.y/size.height),@"w":@(b.bounds.size.width/size.width),@"h":@(b.bounds.size.height/size.height),@"opacity":@(layer.opacity)} mutableCopy];
    }

    // Boutons virtuels existants
    for (NSDictionary *e in [self loadCustomButtonsRaw]) {
        NSString *bid = e[@"id"];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.accessibilityIdentifier = bid;
        b.frame = CGRectMake([e[@"x"] doubleValue]*size.width,
                             [e[@"y"] doubleValue]*size.height,
                             [e[@"w"] doubleValue]*size.width,
                             [e[@"h"] doubleValue]*size.height);
        NSArray *keys = [self mnkKeysForCustomButton:bid];
        [b setTitle:(keys.count ? [keys componentsJoinedByString:@"+"] : @"?") forState:UIControlStateNormal];
        [b setTitleColor:UIColor.cyanColor forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.85];
        b.layer.borderWidth = 2; b.layer.borderColor = UIColor.cyanColor.CGColor;
        [b addTarget:self action:@selector(hudSelectCustom:) forControlEvents:UIControlEventTouchUpInside];
        [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(hudDragCustom:)]];
        [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(hudDeleteCustom:)]];
        [_hudEditor addSubview:b];
        _hudPreviews[bid] = b;
    }

    // Bouton "+"
    UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    addBtn.frame = CGRectMake(size.width - 70, size.height - 70, 60, 60);
    addBtn.backgroundColor = [UIColor colorWithRed:0 green:0.7 blue:0.4 alpha:0.9];
    [addBtn setTitle:@"+" forState:UIControlStateNormal];
    [addBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    addBtn.titleLabel.font = [UIFont boldSystemFontOfSize:34];
    addBtn.layer.cornerRadius = 30;
    [addBtn addTarget:self action:@selector(hudAddCustom:) forControlEvents:UIControlEventTouchUpInside];
    [_hudEditor addSubview:addBtn];

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(size.width/2-180, 8, 360, 76)]; bar.backgroundColor = UIColor.darkGrayColor; [_hudEditor addSubview:bar];
    NSArray *titles = @[@"Save",@"Cancel",@"Reset"]; NSArray *actions = @[@"hudSave",@"hudCancel",@"hudReset"];
    for (NSInteger i=0;i<3;i++) { UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem]; b.frame=CGRectMake(i*120,0,120,32); [b setTitle:titles[i] forState:UIControlStateNormal]; [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; [b addTarget:self action:NSSelectorFromString(actions[i]) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:b]; }
    _hudSize=[[UISlider alloc] initWithFrame:CGRectMake(45,35,125,35)]; _hudSize.minimumValue=24; _hudSize.maximumValue=240; _hudSize.accessibilityLabel=@"Size";
    _hudOpacity=[[UISlider alloc] initWithFrame:CGRectMake(225,35,125,35)]; _hudOpacity.minimumValue=0.05; _hudOpacity.maximumValue=1; _hudOpacity.accessibilityLabel=@"Opacity";
    for (UISlider *slider in @[_hudSize,_hudOpacity]) { [bar addSubview:slider]; [slider addTarget:self action:@selector(hudAdjust:) forControlEvents:UIControlEventValueChanged]; slider.enabled=NO; }
    for (NSInteger i=0;i<2;i++) { UILabel *label=[[UILabel alloc] initWithFrame:CGRectMake(i*180+4,35,43,35)]; label.text=i?@"Alpha":@"Size"; label.font=[UIFont systemFontOfSize:11]; label.textColor=UIColor.whiteColor; [bar addSubview:label]; }
}

- (void)hudSelect:(UIButton *)b {
    _hudSelected=b.accessibilityIdentifier; _hudSize.enabled=YES; _hudOpacity.enabled=YES;
    _hudSize.value=b.bounds.size.width; _hudOpacity.value=[_hudDraft[_hudSelected][@"opacity"] floatValue];
    for (UIButton *preview in _hudPreviews.allValues) preview.layer.borderColor=(preview==b?UIColor.cyanColor:UIColor.whiteColor).CGColor;
}

- (void)hudSelectCustom:(UIButton *)b {
    _hudSelected = b.accessibilityIdentifier;
    _hudSize.enabled = YES; _hudOpacity.enabled = YES;
    _hudSize.value = b.bounds.size.width;
    CALayer *l = _customLayers[_hudSelected];
    _hudOpacity.value = l ? l.opacity : 1;
    for (UIButton *preview in _hudPreviews.allValues)
        preview.layer.borderColor = (preview==b ? UIColor.cyanColor : UIColor.whiteColor).CGColor;
}

- (void)hudRecord:(UIButton *)b {
    CGSize s=_hudEditor.bounds.size; NSMutableDictionary *e=_hudDraft[b.accessibilityIdentifier];
    e[@"x"]=@(b.center.x/s.width); e[@"y"]=@(b.center.y/s.height); e[@"w"]=@(b.bounds.size.width/s.width); e[@"h"]=@(b.bounds.size.height/s.height);
}

- (void)updateCustomButtonFrame:(UIButton *)b {
    NSString *bid = b.accessibilityIdentifier;
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    CGSize s = _hudEditor.bounds.size;
    for (NSMutableDictionary *e in arr) {
        if (![e[@"id"] isEqual:bid]) continue;
        e[@"x"] = @((b.center.x - b.bounds.size.width/2)/s.width);
        e[@"y"] = @((b.center.y - b.bounds.size.height/2)/s.height);
        e[@"w"] = @(b.bounds.size.width/s.width);
        e[@"h"] = @(b.bounds.size.height/s.height);
        break;
    }
    [self saveCustomButtonsRaw:arr];
    [self rebuildCustomLayers];
}

- (void)hudDrag:(UIPanGestureRecognizer *)g {
    UIButton *b=(UIButton *)g.view; [self hudSelect:b]; CGPoint d=[g translationInView:_hudEditor]; CGSize s=_hudEditor.bounds.size;
    b.center=CGPointMake(MAX(b.bounds.size.width/2,MIN(s.width-b.bounds.size.width/2,b.center.x+d.x)),MAX(b.bounds.size.height/2,MIN(s.height-b.bounds.size.height/2,b.center.y+d.y)));
    [g setTranslation:CGPointZero inView:_hudEditor]; [self hudRecord:b];
}

- (void)hudDragCustom:(UIPanGestureRecognizer *)g {
    UIButton *b = (UIButton *)g.view;
    [self hudSelectCustom:b];
    CGPoint d = [g translationInView:_hudEditor];
    CGSize s = _hudEditor.bounds.size;
    b.center = CGPointMake(
        MAX(b.bounds.size.width/2, MIN(s.width-b.bounds.size.width/2, b.center.x+d.x)),
        MAX(b.bounds.size.height/2, MIN(s.height-b.bounds.size.height/2, b.center.y+d.y)));
    [g setTranslation:CGPointZero inView:_hudEditor];
    [self updateCustomButtonFrame:b];
}

- (void)hudAdjust:(UISlider *)slider {
    UIButton *b=_hudPreviews[_hudSelected]; if (!b) return;
    BOOL isCustom = [self isCustomButtonID:_hudSelected];
    if (slider==_hudSize) {
        CGFloat ratio=b.bounds.size.height/MAX(1,b.bounds.size.width);
        b.bounds=CGRectMake(0,0,slider.value,slider.value*ratio);
        if (isCustom) [self updateCustomButtonFrame:b];
        else [self hudRecord:b];
    } else {
        if (isCustom) {
            CALayer *l = _customLayers[_hudSelected];
            l.opacity = slider.value;
        } else {
            _hudDraft[_hudSelected][@"opacity"]=@(slider.value);
            b.backgroundColor=[UIColor colorWithWhite:0.3 alpha:MAX(0.2,slider.value)];
        }
    }
}

- (void)hudAddCustom:(UIButton *)sender {
    CGSize s = _hudEditor.bounds.size;
    CGPoint center = CGPointMake(s.width/2, s.height/2);
    CGSize bsize = CGSizeMake(70, 70);
    NSString *bid = [self addCustomButtonAtPosition:
        CGPointMake((center.x - bsize.width/2)/s.width,
                    (center.y - bsize.height/2)/