//
//  StreamFrameViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "StreamFrameViewController.h"
#import "MainFrameViewController.h"
#import "VideoDecoderRenderer.h"
#import "StreamManager.h"
#import "ControllerSupport.h"
#import "DataManager.h"

#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <Limelight.h>

#if TARGET_OS_TV
#import <AVFoundation/AVDisplayCriteria.h>
#import <AVKit/AVDisplayManager.h>
#import <AVKit/UIWindow.h>
#endif

@interface AVDisplayCriteria()
@property(readonly) int videoDynamicRange;
@property(readonly, nonatomic) float refreshRate;
- (id)initWithRefreshRate:(float)arg1 videoDynamicRange:(int)arg2;
@end

@interface StreamView (TouchDualMode)
- (BOOL)isMNKMode;
- (void)setMNKMode:(BOOL)enabled;
- (void)releaseTouchInputs;
- (void)beginHUDEditing;
- (NSArray<NSString *> *)mnkSlots;
- (NSArray<NSString *> *)mnkAvailableKeys;
- (NSString *)mnkBindingNameForSlot:(NSString *)slot;
- (NSArray<NSString *> *)mnkBindingKeysForSlot:(NSString *)slot;
- (BOOL)setMNKBindings:(NSArray<NSString *> *)keys forSlot:(NSString *)slot;
- (BOOL)addMNKButtonForKeys:(NSArray<NSString *> *)keys;
- (BOOL)setMNKBinding:(NSString *)key forSlot:(NSString *)slot;
- (void)resetMNKBindings;
- (BOOL)addMNKButtonForKey:(NSString *)key;
- (BOOL)removeMNKButton:(NSString *)slot;
@end

#if !TARGET_OS_TV
@interface TouchMNKBindingsController : UITableViewController
@property (nonatomic, weak) StreamView *streamView;
@property (nonatomic, copy) NSString *slot;
@property (nonatomic) BOOL choosingKey;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *selectedKeys;
@end

@implementation TouchMNKBindingsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=self.choosingKey ? (self.slot ? [NSString stringWithFormat:@"Bind %@",self.slot] : @"Add HUD button") : @"Key Bindings";
    if (self.choosingKey) {
        NSArray *existing=self.slot ? [self.streamView mnkBindingKeysForSlot:self.slot] : @[];
        self.selectedKeys=[NSMutableOrderedSet orderedSetWithArray:existing ?: @[]];
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(saveKeys)];
        [self refreshKeySelection];
    } else {
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeEditor)];
        self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addButton)];
    }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}
- (void)closeEditor { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)refreshKeySelection {
    self.navigationItem.rightBarButtonItem.enabled=self.selectedKeys.count>0;
    self.navigationItem.prompt=[NSString stringWithFormat:@"%lu selected — tap Save to apply",(unsigned long)self.selectedKeys.count];
}
- (void)saveKeys {
    if (!self.selectedKeys.count) return;
    NSArray *keys=[self.selectedKeys.array copy];
    BOOL ok=self.slot ? [self.streamView setMNKBindings:keys forSlot:self.slot] : [self.streamView addMNKButtonForKeys:keys];
    if (ok) [self.navigationController popViewControllerAnimated:YES];
    else [self showError:@"Could not save these keys. Check that MNK mode is active and that fewer than 8 extra buttons exist."];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.choosingKey ? 1 : 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.choosingKey) return [self.streamView mnkAvailableKeys].count;
    return section==0 ? [self.streamView mnkSlots].count : 2;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.choosingKey) return @"Select one or more keys, mouse buttons or wheel steps, then tap Save. Selected keys are held together until release; wheel steps fire once per press.";
    return section==1 ? @"Add up to 8 extra buttons. Swipe an extra button left to delete it. Use Edit HUD to move and resize buttons. Reset restores the default bindings and removes extras." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"MNKBinding"];
    if (!cell) cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"MNKBinding"];
    cell.accessoryType=UITableViewCellAccessoryNone;
    cell.detailTextLabel.text=nil;
    cell.detailTextLabel.numberOfLines=2;
    cell.detailTextLabel.lineBreakMode=NSLineBreakByTruncatingTail;
    if (@available(iOS 13.0, *)) cell.textLabel.textColor=UIColor.labelColor;
    else cell.textLabel.textColor=UIColor.blackColor;
    if (self.choosingKey) {
        NSString *key=[self.streamView mnkAvailableKeys][indexPath.row];
        cell.textLabel.text=key;
        if ([self.selectedKeys containsObject:key]) cell.accessoryType=UITableViewCellAccessoryCheckmark;
    } else if (indexPath.section==0) {
        NSString *slot=[self.streamView mnkSlots][indexPath.row];
        cell.textLabel.text=slot;
        cell.detailTextLabel.text=[self.streamView mnkBindingNameForSlot:slot];
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text=indexPath.row==0 ? @"+ Add HUD button" : @"Reset bindings";
        cell.textLabel.textColor=indexPath.row==0 ? self.view.tintColor : UIColor.systemRedColor;
    }
    return cell;
}
- (void)showError:(NSString *)message {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Key Bindings" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.choosingKey) {
        NSArray *keys=[self.streamView mnkAvailableKeys];
        if (indexPath.row>=keys.count) return;
        NSString *key=keys[indexPath.row];
        if ([self.selectedKeys containsObject:key]) [self.selectedKeys removeObject:key];
        else [self.selectedKeys addObject:key];
        [self refreshKeySelection];
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    if (indexPath.section==1 && indexPath.row==1) {
        UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Reset bindings?" message:@"Restore the 14 default bindings and remove all extra buttons." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){ [self.streamView resetMNKBindings]; [self.tableView reloadData]; }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (indexPath.section==1) { [self addButton]; return; }
    NSArray *slots=[self.streamView mnkSlots];
    if (indexPath.row>=slots.count) return;
    [self openKeyPickerForSlot:slots[indexPath.row]];
}
- (void)addButton {
    if ([self.streamView mnkSlots].count>=22) { [self showError:@"Maximum of 8 extra buttons. Delete one to add another."]; return; }
    [self openKeyPickerForSlot:nil];
}
- (void)openKeyPickerForSlot:(NSString *)slot {
    TouchMNKBindingsController *picker=[[TouchMNKBindingsController alloc] initWithStyle:UITableViewStyleGrouped];
    picker.streamView=self.streamView; picker.choosingKey=YES; picker.slot=slot;
    [self.navigationController pushViewController:picker animated:YES];
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.choosingKey || indexPath.section!=0) return NO;
    NSArray *slots=[self.streamView mnkSlots];
    return indexPath.row<slots.count && [slots[indexPath.row] hasPrefix:@"Extra "];
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style!=UITableViewCellEditingStyleDelete || ![self tableView:tableView canEditRowAtIndexPath:indexPath]) return;
    NSString *slot=[self.streamView mnkSlots][indexPath.row];
    if ([self.streamView removeMNKButton:slot]) [tableView reloadData];
}
@end
#endif

@implementation StreamFrameViewController {
    ControllerSupport *_controllerSupport;
    StreamManager *_streamMan;
    TemporarySettings *_settings;
    NSTimer *_inactivityTimer;
    NSTimer *_statsUpdateTimer;
    UITapGestureRecognizer *_menuTapGestureRecognizer;
    UITapGestureRecognizer *_menuDoubleTapGestureRecognizer;
    UITapGestureRecognizer *_playPauseTapGestureRecognizer;
    UITextView *_overlayView;
    UILabel *_stageLabel;
    UILabel *_tipLabel;
    UIActivityIndicatorView *_spinner;
    StreamView *_streamView;
    UIScrollView *_scrollView;
    BOOL _userIsInteracting;
    CGSize _keyboardSize;
    
#if !TARGET_OS_TV
    UIScreenEdgePanGestureRecognizer *_exitSwipeRecognizer;
#endif
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    
#if !TARGET_OS_TV
    [[self revealViewController] setPrimaryViewController:self];
#endif
}

#if TARGET_OS_TV
- (void)controllerPauseButtonPressed:(id)sender { }
- (void)controllerPauseButtonDoublePressed:(id)sender {
    Log(LOG_I, @"Menu double-pressed -- backing out of stream");
    [self returnToMainFrame];
}
- (void)controllerPlayPauseButtonPressed:(id)sender {
    Log(LOG_I, @"Play/Pause button pressed -- backing out of stream");
    [self returnToMainFrame];
}
#endif


- (void)viewDidLoad
{
    [super viewDidLoad];
    
    [self.navigationController setNavigationBarHidden:YES animated:YES];
    
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    
    _settings = [[[DataManager alloc] init] getSettings];
    
    _stageLabel = [[UILabel alloc] init];
    [_stageLabel setUserInteractionEnabled:NO];
    [_stageLabel setText:[NSString stringWithFormat:@"Starting %@...", self.streamConfig.appName]];
    [_stageLabel sizeToFit];
    _stageLabel.textAlignment = NSTextAlignmentCenter;
    _stageLabel.textColor = [UIColor whiteColor];
    _stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2);
    
    _spinner = [[UIActivityIndicatorView alloc] init];
    [_spinner setUserInteractionEnabled:NO];
#if TARGET_OS_TV
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhiteLarge];
#else
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhite];
#endif
    [_spinner sizeToFit];
    [_spinner startAnimating];
    _spinner.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2 - _stageLabel.frame.size.height - _spinner.frame.size.height);
    
    _controllerSupport = [[ControllerSupport alloc] initWithConfig:self.streamConfig delegate:self];
    _inactivityTimer = nil;
    
    _streamView = [[StreamView alloc] initWithFrame:self.view.frame];
    [_streamView setupStreamView:_controllerSupport interactionDelegate:self config:self.streamConfig];
    
#if TARGET_OS_TV
    if (!_menuTapGestureRecognizer || !_menuDoubleTapGestureRecognizer || !_playPauseTapGestureRecognizer) {
        _menuTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonPressed:)];
        _menuTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];

        _playPauseTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPlayPauseButtonPressed:)];
        _playPauseTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypePlayPause)];
        
        _menuDoubleTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonDoublePressed:)];
        _menuDoubleTapGestureRecognizer.numberOfTapsRequired = 2;
        [_menuTapGestureRecognizer requireGestureRecognizerToFail:_menuDoubleTapGestureRecognizer];
        _menuDoubleTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];
    }
    
    [self.view addGestureRecognizer:_menuTapGestureRecognizer];
    [self.view addGestureRecognizer:_menuDoubleTapGestureRecognizer];
    [self.view addGestureRecognizer:_playPauseTapGestureRecognizer];

#else
    _exitSwipeRecognizer = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped)];
    _exitSwipeRecognizer.edges = UIRectEdgeLeft;
    _exitSwipeRecognizer.delaysTouchesBegan = NO;
    _exitSwipeRecognizer.delaysTouchesEnded = NO;
    
    [self.view addGestureRecognizer:_exitSwipeRecognizer];
#endif
    
    _tipLabel = [[UILabel alloc] init];
    [_tipLabel setUserInteractionEnabled:NO];
    
#if TARGET_OS_TV
    [_tipLabel setText:@"Tip: Tap the Play/Pause button on the Apple TV Remote to disconnect from your PC"];
#else
    [_tipLabel setText:@"Tip: Swipe from the left edge to open the streaming menu"];
#endif
    
    [_tipLabel sizeToFit];
    _tipLabel.textColor = [UIColor whiteColor];
    _tipLabel.textAlignment = NSTextAlignmentCenter;
    _tipLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height * 0.9);
    
    _streamMan = [[StreamManager alloc] initWithConfig:self.streamConfig
                                            renderView:_streamView
                                   connectionCallbacks:self];
    NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
    [opQueue addOperation:_streamMan];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidBecomeActive:)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidEnterBackground:)
                                                 name: UIApplicationDidEnterBackgroundNotification
                                               object: nil];

#if 0
    // FIXME: This doesn't work reliably on iPad for some reason. Showing and hiding the keyboard
    // several times in a row will not correctly restore the state of the UIScrollView.
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillShow:)
                                                 name: UIKeyboardWillShowNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillHide:)
                                                 name: UIKeyboardWillHideNotification
                                               object: nil];
#endif
    
    // Only enable scroll and zoom in absolute touch mode
    if (_settings.absoluteTouchMode) {
        _scrollView = [[UIScrollView alloc] initWithFrame:self.view.frame];
#if !TARGET_OS_TV
        [_scrollView.panGestureRecognizer setMinimumNumberOfTouches:2];
#endif
        [_scrollView setShowsHorizontalScrollIndicator:NO];
        [_scrollView setShowsVerticalScrollIndicator:NO];
        [_scrollView setDelegate:self];
        [_scrollView setMaximumZoomScale:10.0f];
        
        // Add StreamView inside a UIScrollView for absolute mode
        [_scrollView addSubview:_streamView];
        [self.view addSubview:_scrollView];
    }
    else {
        // Add StreamView directly in relative mode
        [self.view addSubview:_streamView];
    }
    
    [self.view addSubview:_stageLabel];
    [self.view addSubview:_spinner];
    [self.view addSubview:_tipLabel];
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return _streamView;
}

- (void)willMoveToParentViewController:(UIViewController *)parent {
    // Only cleanup when we're being destroyed
    if (parent == nil) {
        [_streamView releaseTouchInputs];
        [_controllerSupport cleanup];
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        [_streamMan stopStream];
        if (_inactivityTimer != nil) {
            [_inactivityTimer invalidate];
            _inactivityTimer = nil;
        }
        [[NSNotificationCenter defaultCenter] removeObserver:self];
    }
}

#if 0
- (void)keyboardWillShow:(NSNotification *)notification {
    _keyboardSize = [[[notification userInfo] objectForKey:UIKeyboardFrameBeginUserInfoKey] CGRectValue].size;

    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height -= self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}

-(void)keyboardWillHide:(NSNotification *)notification {
    // NOTE: UIKeyboardFrameEndUserInfoKey returns a different keyboard size
    // than UIKeyboardFrameBeginUserInfoKey, so it's unsuitable for use here
    // to undo the changes made by keyboardWillShow.
    
    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height += self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}
#endif

- (void)updateStatsOverlay {
    NSString* overlayText = [self->_streamMan getStatsOverlayText];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateOverlayText:overlayText];
    });
}

- (void)updateOverlayText:(NSString*)text {
    if (_overlayView == nil) {
        _overlayView = [[UITextView alloc] init];
#if !TARGET_OS_TV
        [_overlayView setEditable:NO];
#endif
        [_overlayView setUserInteractionEnabled:NO];
        [_overlayView setSelectable:NO];
        [_overlayView setScrollEnabled:NO];
        
        // HACK: If not using stats overlay, center the text
        if (_statsUpdateTimer == nil) {
            [_overlayView setTextAlignment:NSTextAlignmentCenter];
        }
        
        [_overlayView setTextColor:[UIColor lightGrayColor]];
        [_overlayView setBackgroundColor:[UIColor blackColor]];
#if TARGET_OS_TV
        [_overlayView setFont:[UIFont systemFontOfSize:24]];
#else
        [_overlayView setFont:[UIFont systemFontOfSize:12]];
#endif
        [_overlayView setAlpha:0.5];
        [self.view addSubview:_overlayView];
    }
    
    if (text != nil) {
        // We set our bounds to the maximum width in order to work around a bug where
        // sizeToFit interacts badly with the UITextView's line breaks, causing the
        // width to get smaller and smaller each time as more line breaks are inserted.
        [_overlayView setBounds:CGRectMake(self.view.frame.origin.x,
                                           _overlayView.frame.origin.y,
                                           self.view.frame.size.width,
                                           _overlayView.frame.size.height)];
        [_overlayView setText:text];
        [_overlayView sizeToFit];
        [_overlayView setCenter:CGPointMake(self.view.frame.size.width / 2, _overlayView.frame.size.height / 2)];
        [_overlayView setHidden:NO];
    }
    else {
        [_overlayView setHidden:YES];
    }
}

- (void) returnToMainFrame {
    [_controllerSupport setTouchPatternAvailable:NO];
    [_streamView releaseTouchInputs];
    // Reset display mode back to default
    [self updatePreferredDisplayMode:NO];
    
    [_statsUpdateTimer invalidate];
    _statsUpdateTimer = nil;
    
    [self.navigationController popToRootViewControllerAnimated:YES];
}

// This will fire if the user opens control center or gets a low battery message
- (void)applicationWillResignActive:(NSNotification *)notification {
    [_controllerSupport setTouchPatternAvailable:NO];
    [_streamView releaseTouchInputs];
    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
    }
    
#if !TARGET_OS_TV
    // Terminate the stream if the app is inactive for 60 seconds
    Log(LOG_I, @"Starting inactivity termination timer");
    _inactivityTimer = [NSTimer scheduledTimerWithTimeInterval:60
                                                      target:self
                                                    selector:@selector(inactiveTimerExpired:)
                                                    userInfo:nil
                                                     repeats:NO];
#endif
}

- (void)inactiveTimerExpired:(NSTimer*)timer {
    Log(LOG_I, @"Terminating stream after inactivity");

    [self returnToMainFrame];
    
    _inactivityTimer = nil;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (self.view.window && self.navigationController.topViewController==self) {
        [_controllerSupport setTouchPatternAvailable:![_streamView isMNKMode] &&
            [_streamView getCurrentOscState]==OnScreenControlsLevelFull];
    }
    // Stop the background timer, since we're foregrounded again
    if (_inactivityTimer != nil) {
        Log(LOG_I, @"Stopping inactivity timer after becoming active again");
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
}

// This fires when the home button is pressed
- (void)applicationDidEnterBackground:(UIApplication *)application {
    Log(LOG_I, @"Terminating stream immediately for backgrounding");

    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
    
    [self returnToMainFrame];
}

#if !TARGET_OS_TV
- (void)showMovementSettings {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Movement Settings"
        message:@"Left stick saturation (30–100%) and dead zone (0–20%). Linear response."
        preferredStyle:UIAlertControllerStyleAlert];
    NSArray *keys = @[@"TouchMoveSaturation", @"TouchMoveDeadZone"];
    NSArray *defaults = @[@55, @5];
    NSArray *names = @[@"Saturation (%)", @"Dead zone (%)"];
    for (NSUInteger i = 0; i < keys.count; i++) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
            f.keyboardType = UIKeyboardTypeNumberPad;
            f.placeholder = names[i];
            f.text = [([d objectForKey:keys[i]] ?: defaults[i]) stringValue];
        }];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        for (NSString *key in keys) [d removeObjectForKey:key];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        for (NSUInteger i = 0; i < keys.count; i++) {
            NSString *value = a.textFields[i].text;
            if (value.length == 0 || [value rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) continue;
            double minimum = i == 0 ? 30 : 0;
            double maximum = i == 0 ? 100 : 20;
            [d setDouble:fmax(minimum, fmin(maximum, value.doubleValue)) forKey:keys[i]];
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)showTouchMovementPatternSettings {
    if ([_streamView isMNKMode] || [_streamView getCurrentOscState]!=OnScreenControlsLevelFull) return;
    ControllerSupport *support=_controllerSupport;
    BOOL enabled=support.touchLeftPatternEnabled;
    NSInteger strength=support.touchMovementStrength;
    NSInteger interval=support.touchMovementIntervalMs;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Déplacement continu"
        message:[NSString stringWithFormat:@"État : %@\nVitesse : %ld %%\nIntervalle : %ld ms\n\nAlterne gauche et droite sans pause, même sans LT ou RT. Tes déplacements manuels restent prioritaires. À utiliser uniquement dans un jeu qui autorise ces entrées.",enabled?@"Activé":@"Désactivé",(long)strength,(long)interval]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:enabled?@"Désactiver":@"Activer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [support configureTouchMovementEnabled:!enabled strength:strength intervalMs:interval];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Intervalle (100–3000 ms)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIAlertController *b=[UIAlertController alertControllerWithTitle:@"Intervalle de déplacement"
                message:@"Durée de chaque déplacement à gauche ou à droite avant le changement de direction. 1000 ms = 1 seconde."
                preferredStyle:UIAlertControllerStyleAlert];
            [b addTextFieldWithConfigurationHandler:^(UITextField *field){ field.keyboardType=UIKeyboardTypeNumberPad; field.text=[NSString stringWithFormat:@"%ld",(long)interval]; }];
            [b addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
            __weak UIAlertController *weakAlert=b;
            [b addAction:[UIAlertAction actionWithTitle:@"Enregistrer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *save){
                NSScanner *scanner=[NSScanner scannerWithString:weakAlert.textFields.firstObject.text ?: @""]; NSInteger n=0;
                if ([scanner scanInteger:&n] && scanner.isAtEnd) [support configureTouchMovementEnabled:enabled strength:strength intervalMs:n];
            }]];
            [self presentViewController:b animated:YES completion:nil];
        });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Vitesse (1–100 %)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIAlertController *b=[UIAlertController alertControllerWithTitle:@"Vitesse de déplacement"
                message:@"Inclinaison du joystick gauche virtuel. Le résultat réel dépend de la zone morte et de la courbe de déplacement du jeu."
                preferredStyle:UIAlertControllerStyleAlert];
            [b addTextFieldWithConfigurationHandler:^(UITextField *field){ field.keyboardType=UIKeyboardTypeNumberPad; field.text=[NSString stringWithFormat:@"%ld",(long)strength]; }];
            [b addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
            __weak UIAlertController *weakAlert=b;
            [b addAction:[UIAlertAction actionWithTitle:@"Enregistrer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *save){
                NSScanner *scanner=[NSScanner scannerWithString:weakAlert.textFields.firstObject.text ?: @""]; NSInteger n=0;
                if ([scanner scanInteger:&n] && scanner.isAtEnd) [support configureTouchMovementEnabled:enabled strength:n intervalMs:interval];
            }]];
            [self presentViewController:b animated:YES completion:nil];
        });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Fermer" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)showTouchPatternSettings {
    if ([_streamView isMNKMode] || [_streamView getCurrentOscState]!=OnScreenControlsLevelFull) return;
    ControllerSupport *support=_controllerSupport;
    NSArray *names=@[@"Désactivé",@"Cercle",@"Losange",@"Va-et-vient"];
    NSInteger right=support.touchRightPattern;
    BOOL left=support.touchLeftPatternEnabled;
    NSInteger strength=support.touchPatternStrength;
    NSString *message=[NSString stringWithFormat:@"Entrées automatiques expérimentales. À utiliser uniquement dans un jeu qui les autorise. Stick gauche actif même sans LT ou RT. Stick droit actif avec LT ou RT seulement. Désactivées à chaque nouvelle session. Le déplacement manuel reste prioritaire.\n\nStick droit : %@\nDéplacement continu : %@\nIntensité stick droit : %ld %%",names[right],left?@"Activé":@"Désactivé",(long)strength];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Assistances tactiles (exp.)" message:message preferredStyle:UIAlertControllerStyleAlert];
    for (NSInteger i=0;i<names.count;i++) {
        NSString *title=[NSString stringWithFormat:@"Droit : %@%@",names[i],right==i?@" ✓":@""];
        [a addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [support configureTouchPatternsRight:i left:left strength:strength];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:left?@"Déplacement continu (ACTIF)":@"Déplacement continu (OFF)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showTouchMovementPatternSettings]; });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Intensité stick droit (1–20 %)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIAlertController *b=[UIAlertController alertControllerWithTitle:@"Intensité" message:@"Pourcentage de l'amplitude du stick droit uniquement. La vitesse de déplacement gauche se règle séparément." preferredStyle:UIAlertControllerStyleAlert];
            [b addTextFieldWithConfigurationHandler:^(UITextField *field){ field.keyboardType=UIKeyboardTypeNumberPad; field.text=[NSString stringWithFormat:@"%ld",(long)strength]; }];
            [b addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
            __weak UIAlertController *weakAlert=b;
            [b addAction:[UIAlertAction actionWithTitle:@"Enregistrer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *save){
                NSString *raw=weakAlert.textFields.firstObject.text ?: @"";
                NSScanner *scanner=[NSScanner scannerWithString:raw]; NSInteger n=0;
                if ([scanner scanInteger:&n] && scanner.isAtEnd) [support configureTouchPatternsRight:right left:left strength:n];
            }]];
            [self presentViewController:b animated:YES completion:nil];
        });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Tout désactiver" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        [support configureTouchPatternsRight:0 left:NO strength:strength];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Fermer" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)showTouchAimSettings {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Touch Aim" message:@"Select a mode or adjust sensitivity (0–100)." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Relative Touch Aim" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [d setBool:NO forKey:@"TouchAimFloating"]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Floating Stick" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [d setBool:YES forKey:@"TouchAimFloating"]; }]];
    NSArray *names = @[@"Horizontal", @"Vertical", @"ADS Horizontal", @"ADS Vertical", @"ADS Smoothing", @"Smoothing", @"Acceleration"];
    NSArray *keys = @[@"TouchAimH", @"TouchAimV", @"TouchAimADSH", @"TouchAimADSV", @"TouchAimADSSmooth", @"TouchAimSmooth", @"TouchAimAccel"];
    double oldADS = [d objectForKey:@"TouchAimADS"] ? [d doubleForKey:@"TouchAimADS"] : 30;
    double oldH = [d objectForKey:@"TouchAimH"] ? [d doubleForKey:@"TouchAimH"] : 60;
    double oldV = [d objectForKey:@"TouchAimV"] ? [d doubleForKey:@"TouchAimV"] : 40;
    NSNumber *oldSmooth = [d objectForKey:@"TouchAimSmooth"] ?: @15;
    NSArray *defaults = @[@60,@40,@(oldH*oldADS/100),@(oldV*oldADS/100),oldSmooth,@15,@10];
    for (NSUInteger i=0;i<keys.count;i++) {
        [a addAction:[UIAlertAction actionWithTitle:names[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIAlertController *b = [UIAlertController alertControllerWithTitle:names[i] message:@"Enter a value from 0 to 100" preferredStyle:UIAlertControllerStyleAlert];
                [b addTextFieldWithConfigurationHandler:^(UITextField *f){ f.keyboardType=UIKeyboardTypeNumberPad; f.text=[([d objectForKey:keys[i]] ?: defaults[i]) stringValue]; }];
                [b addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
                [b addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *save){ [d setDouble:fmax(0,fmin(100,b.textFields.firstObject.text.doubleValue)) forKey:keys[i]]; }]];
                [self presentViewController:b animated:YES completion:nil];
            });
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ for (NSString *key in keys) [d removeObjectForKey:key]; [d removeObjectForKey:@"TouchAimADS"]; [d setBool:NO forKey:@"TouchAimFloating"]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
#endif

#if !TARGET_OS_TV
- (void)showMNKBindingsPage:(NSUInteger)page {
    if (![_streamView isMNKMode] || !self.view.window) return;
    if (self.presentedViewController) {
        if ([self.presentedViewController isKindOfClass:UIAlertController.class] && page<8) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.15*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKBindingsPage:page+1]; });
        }
        return;
    }
    [_streamView releaseTouchInputs];
    TouchMNKBindingsController *editor=[[TouchMNKBindingsController alloc] initWithStyle:UITableViewStyleGrouped];
    editor.streamView=_streamView;
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle=UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)showMNKMovementSettings {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSString *key=@"MoonlightMNKMoveDeadZone";
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"MNK Movement Settings"
        message:@"Joystick dead zone: 0–80% of its radius. Default: 30%. Increase it if small finger movements trigger ZQSD/WASD. Diagonal filtering is always enabled."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.keyboardType=UIKeyboardTypeNumberPad;
        field.placeholder=@"Dead zone (%)";
        field.text=[([d objectForKey:key] ?: @30) stringValue];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [self->_streamView releaseTouchInputs];
        [d removeObjectForKey:key];
    }]];
    __weak UIAlertController *weakAlert=a;
    UIAlertAction *save=[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *value=weakAlert.textFields.firstObject.text;
        if (!value.length) return;
        NSScanner *scanner=[NSScanner scannerWithString:value];
        NSInteger percent=0;
        if ([scanner scanInteger:&percent] && scanner.isAtEnd && percent>=0 && percent<=80) {
            [self->_streamView releaseTouchInputs];
            [d setInteger:percent forKey:key];
        }
    }];
    [a addAction:save];
    // Keep Save disabled until a valid value is entered.
    UITextField *field=a.textFields.firstObject;
    [field addTarget:self action:@selector(validateMNKDeadZoneField:) forControlEvents:UIControlEventEditingChanged];
    [self presentViewController:a animated:YES completion:^{ [self validateMNKDeadZoneField:field]; }];
}
- (void)validateMNKDeadZoneField:(UITextField *)field {
    UIAlertController *a=(UIAlertController *)self.presentedViewController;
    if (![a isKindOfClass:UIAlertController.class] || a.textFields.firstObject!=field) return;
    NSScanner *scanner=[NSScanner scannerWithString:field.text ?: @""];
    NSInteger percent=0;
    a.actions.lastObject.enabled=[scanner scanInteger:&percent] && scanner.isAtEnd && percent>=0 && percent<=80;
}
- (void)showMNKSensitivity {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Mouse Sensitivity" message:@"Relative mouse movement multiplier (0.1–10). Default: 2.0 per axis." preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *key in @[@"MoonlightMNKH",@"MoonlightMNKV"]) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *field){ field.keyboardType=UIKeyboardTypeDecimalPad; field.placeholder=[key hasSuffix:@"H"]?@"Horizontal":@"Vertical"; field.text=[NSString stringWithFormat:@"%.2f",[d objectForKey:key]?[d doubleForKey:key]:2.0]; }];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [d removeObjectForKey:@"MoonlightMNKH"]; [d removeObjectForKey:@"MoonlightMNKV"]; }]];
    __weak UIAlertController *weakAlert=a;
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSArray *keys=@[@"MoonlightMNKH",@"MoonlightMNKV"];
        for (NSUInteger i=0;i<keys.count;i++) {
            NSString *text=[weakAlert.textFields[i].text stringByReplacingOccurrencesOfString:@"," withString:@"."];
            NSScanner *scanner=[NSScanner scannerWithString:text]; double value=0;
            if ([scanner scanDouble:&value] && scanner.isAtEnd && value>=0.1 && value<=10) [d setDouble:value forKey:keys[i]];
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
#endif

- (void)edgeSwiped {
#if !TARGET_OS_TV
    if (_exitSwipeRecognizer.state != UIGestureRecognizerStateEnded || self.presentedViewController != nil) {
        return;
    }
    [_streamView releaseTouchInputs];
    BOOL mnk=[_streamView isMNKMode];
    BOOL full=[_streamView getCurrentOscState] == OnScreenControlsLevelFull;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Moonlight Touch"
        message:[NSString stringWithFormat:@"Input: %@. Streaming continues while this menu is open.%@",mnk?@"Mouse & Keyboard":@"Controller",full?@"":@" Select Full on-screen controls in Moonlight settings to enable MNK."]
        preferredStyle:UIAlertControllerStyleAlert];
    [menu addAction:[UIAlertAction actionWithTitle:@"Resume Game" style:UIAlertActionStyleCancel handler:nil]];
    if (full) {
        [menu addAction:[UIAlertAction actionWithTitle:(mnk?@"Switch to Controller":@"Switch to Mouse & Keyboard") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [self->_streamView setMNKMode:!mnk];
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Edit HUD" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self->_streamView beginHUDEditing];
        }]];
    }
    if (mnk) {
        [menu addAction:[UIAlertAction actionWithTitle:@"Key Bindings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKBindingsPage:0]; });
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Mouse Sensitivity" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKSensitivity]; });
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"MNK Movement Settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKMovementSettings]; });
        }]];
        BOOL azerty=[NSUserDefaults.standardUserDefaults boolForKey:@"MoonlightMNKAzerty"];
        [menu addAction:[UIAlertAction actionWithTitle:(azerty?@"Movement: ZQSD (switch to WASD)":@"Movement: WASD (switch to ZQSD)") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [NSUserDefaults.standardUserDefaults setBool:!azerty forKey:@"MoonlightMNKAzerty"];
        }]];
    } else {
    if (full) {
        BOOL active=_controllerSupport.touchRightPattern || _controllerSupport.touchLeftPatternEnabled;
        [menu addAction:[UIAlertAction actionWithTitle:active?@"Assistances tactiles (ACTIVES)":@"Assistances tactiles (exp.)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showTouchPatternSettings]; });
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Touch Aim Settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self showTouchAimSettings]; });
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Movement Settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self showMovementSettings]; });
    }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Disconnect" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self returnToMainFrame];
    }]];
    [self presentViewController:menu animated:YES completion:nil];
#else
    [self returnToMainFrame];
#endif
}

- (void) connectionStarted {
    Log(LOG_I, @"Connection started");
    dispatch_async(dispatch_get_main_queue(), ^{
        // Leave the spinner spinning until it's obscured by
        // the first frame of video.
        self->_stageLabel.hidden = YES;
        self->_tipLabel.hidden = YES;
        
        [self->_streamView showOnScreenControls];
        
        [self->_controllerSupport connectionEstablished];
        
        if (self->_settings.statsOverlay) {
            self->_statsUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0f
                                                                       target:self
                                                                     selector:@selector(updateStatsOverlay)
                                                                     userInfo:nil
                                                                      repeats:YES];
        }
    });
}

- (void)connectionTerminated:(int)errorCode {
    Log(LOG_I, @"Connection terminated: %d", errorCode);
    dispatch_async(dispatch_get_main_queue(), ^{ [self->_controllerSupport setTouchPatternAvailable:NO]; [self->_streamView releaseTouchInputs]; });
    
    unsigned int portFlags = LiGetPortFlagsFromTerminationErrorCode(errorCode);
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portFlags);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* title;
        NSString* message;
        
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            title = @"Connection Error";
            message = @"Your device's network connection is blocking Moonlight. Streaming may not work while connected to this network.";
        }
        else {
            switch (errorCode) {
                case ML_ERROR_GRACEFUL_TERMINATION:
                    [self returnToMainFrame];
                    return;
                    
                case ML_ERROR_NO_VIDEO_TRAFFIC:
                    title = @"Connection Error";
                    message = @"No video received from host.";
                    if (portFlags != 0) {
                        char failingPorts[256];
                        LiStringifyPortFlags(portFlags, "\n", failingPorts, sizeof(failingPorts));
                        message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nCheck your firewall and port forwarding rules for port(s):\n%s", failingPorts]];
                    }
                    break;
                    
                case ML_ERROR_NO_VIDEO_FRAME:
                    title = @"Connection Error";
                    message = @"Your network connection isn't performing well. Reduce your video bitrate setting or try a faster connection.";
                    break;
                    
                case ML_ERROR_UNEXPECTED_EARLY_TERMINATION:
                case ML_ERROR_PROTECTED_CONTENT:
                    title = @"Connection Error";
                    message = @"Something went wrong on your host PC when starting the stream.\n\nMake sure you don't have any DRM-protected content open on your host PC. You can also try restarting your host PC.\n\nIf the issue persists, try reinstalling your GPU drivers and GeForce Experience.";
                    break;
                    
                case ML_ERROR_FRAME_CONVERSION:
                    title = @"Connection Error";
                    message = @"The host PC reported a fatal video encoding error.\n\nTry disabling HDR mode, changing the streaming resolution, or changing your host PC's display resolution.";
                    break;
                    
                default:
                {
                    NSString* errorString;
                    if (abs(errorCode) > 1000) {
                        // We'll assume large errors are hex values
                        errorString = [NSString stringWithFormat:@"%08X", (uint32_t)errorCode];
                    }
                    else {
                        // Smaller values will just be printed as decimal (probably errno.h values)
                        errorString = [NSString stringWithFormat:@"%d", errorCode];
                    }
                    
                    title = @"Connection Terminated";
                    message = [NSString stringWithFormat: @"The connection was terminated\n\nError code: %@", errorString];
                    break;
                }
            }
        }
        
        UIAlertController* conTermAlert = [UIAlertController alertControllerWithTitle:title
                                                                              message:message
                                                                       preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:conTermAlert];
        [conTermAlert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:conTermAlert animated:YES completion:nil];
    });

    [_streamMan stopStream];
}

- (void) stageStarting:(const char*)stageName {
    Log(LOG_I, @"Starting %s", stageName);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString* lowerCase = [NSString stringWithFormat:@"%s in progress...", stageName];
        NSString* titleCase = [[[lowerCase substringToIndex:1] uppercaseString] stringByAppendingString:[lowerCase substringFromIndex:1]];
        [self->_stageLabel setText:titleCase];
        [self->_stageLabel sizeToFit];
        self->_stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self->_stageLabel.center.y);
    });
}

- (void) stageComplete:(const char*)stageName {
}

- (void) stageFailed:(const char*)stageName withError:(int)errorCode portTestFlags:(int)portTestFlags {
    Log(LOG_I, @"Stage %s failed: %d", stageName, errorCode);
    
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portTestFlags);

    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* message = [NSString stringWithFormat:@"%s failed with error %d", stageName, errorCode];
        if (portTestFlags != 0) {
            char failingPorts[256];
            LiStringifyPortFlags(portTestFlags, "\n", failingPorts, sizeof(failingPorts));
            message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nCheck your firewall and port forwarding rules for port(s):\n%s", failingPorts]];
        }
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            message = [message stringByAppendingString:@"\n\nYour device's network connection is blocking Moonlight. Streaming may not work while connected to this network."];
        }
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Connection Failed"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    
    [_streamMan stopStream];
}

- (void) launchFailed:(NSString*)message {
    Log(LOG_I, @"Launch failed: %@", message);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Connection Error"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

- (void)rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor {
    Log(LOG_I, @"Rumble on gamepad %d: %04x %04x", controllerNumber, lowFreqMotor, highFreqMotor);
    
    [_controllerSupport rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
}

- (void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger {
    Log(LOG_I, @"Trigger rumble on gamepad %d: %04x %04x", controllerNumber, leftTrigger, rightTrigger);
    
    [_controllerSupport rumbleTriggers:controllerNumber leftTrigger:leftTrigger rightTrigger:rightTrigger];
}

- (void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz {
    Log(LOG_I, @"Set motion state on gamepad %d: %02x %u Hz", controllerNumber, motionType, reportRateHz);
    
    [_controllerSupport setMotionEventState:controllerNumber motionType:motionType reportRateHz:reportRateHz];
}

- (void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b {
    Log(LOG_I, @"Set controller LED on gamepad %d: l%02x%02x%02x", controllerNumber, r, g, b);
    
    [_controllerSupport setControllerLed:controllerNumber r:r g:g b:b];
}

- (void)connectionStatusUpdate:(int)status {
    Log(LOG_W, @"Connection status update: %d", status);

    // The stats overlay takes precedence over these warnings
    if (_statsUpdateTimer != nil) {
        return;
    }
    
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (status) {
            case CONN_STATUS_OKAY:
                [self updateOverlayText:nil];
                break;
                
            case CONN_STATUS_POOR:
                if (self->_streamConfig.bitRate > 5000) {
                    [self updateOverlayText:@"Slow connection to PC\nReduce your bitrate"];
                }
                else {
                    [self updateOverlayText:@"Poor connection to PC"];
                }
                break;
        }
    });
}

- (void) updatePreferredDisplayMode:(BOOL)streamActive {
#if TARGET_OS_TV
    if (@available(tvOS 11.2, *)) {
        UIWindow* window = [[[UIApplication sharedApplication] delegate] window];
        AVDisplayManager* displayManager = [window avDisplayManager];
        
        // This logic comes from Kodi and MrMC
        if (streamActive) {
            int dynamicRange;
            
            if (LiGetCurrentHostDisplayHdrMode()) {
                dynamicRange = 2; // HDR10
            }
            else {
                dynamicRange = 0; // SDR
            }
            
            AVDisplayCriteria* displayCriteria = [[AVDisplayCriteria alloc] initWithRefreshRate:[_settings.framerate floatValue]
                                                                              videoDynamicRange:dynamicRange];
            displayManager.preferredDisplayCriteria = displayCriteria;
        }
        else {
            // Switch back to the default display mode
            displayManager.preferredDisplayCriteria = nil;
        }
    }
#endif
}

- (void) setHdrMode:(bool)enabled {
    Log(LOG_I, @"HDR is now: %s", enabled ? "active" : "inactive");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updatePreferredDisplayMode:YES];
    });
}

- (void) videoContentShown {
    [_spinner stopAnimating];
    [self.view setBackgroundColor:[UIColor blackColor]];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    // Dispose of any resources that can be recreated.
}

- (void)gamepadPresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)mousePresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
#endif
}

- (void) streamExitRequested {
    Log(LOG_I, @"Gamepad combo requested stream exit");
    
    [self returnToMainFrame];
}

- (void)userInteractionBegan {
    // Disable hiding home bar when user is interacting.
    // iOS will force it to be shown anyway, but it will
    // also discard our edges deferring system gestures unless
    // we willingly give up home bar hiding preference.
    _userIsInteracting = YES;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)userInteractionEnded {
    // Enable home bar hiding again if conditions allow
    _userIsInteracting = NO;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

#if !TARGET_OS_TV
// Require a confirmation when streaming to activate a system gesture
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return UIRectEdgeAll;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    if ([_controllerSupport getConnectedGamepadCount] > 0 &&
        [_streamView getCurrentOscState] == OnScreenControlsLevelOff &&
        _userIsInteracting == NO) {
        // Autohide the home bar when a gamepad is connected
        // and the on-screen controls are disabled. We can't
        // do this all the time because any touch on the display
        // will cause the home indicator to reappear, and our
        // preferredScreenEdgesDeferringSystemGestures will also
        // be suppressed (leading to possible errant exits of the
        // stream).
        return YES;
    }
    
    return NO;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (BOOL)prefersPointerLocked {
    // Pointer lock breaks the UIKit mouse APIs, which is a problem because
    // GCMouse is horribly broken on iOS 14.0 for certain mice. Only lock
    // the cursor if there is a GCMouse present.
    return [GCMouse mice].count > 0;
}
#endif

@end
