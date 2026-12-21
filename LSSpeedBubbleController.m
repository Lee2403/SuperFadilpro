#import "LSSpeedBubbleController.h"
#import <CoreLocation/CoreLocation.h>
#import <AudioToolbox/AudioToolbox.h>

@interface LSSpeedPassthroughWindow : UIWindow
@end

@implementation LSSpeedPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}
@end

@interface LSSpeedBubbleController () <CLLocationManagerDelegate>

@property (nonatomic, assign, readwrite, getter=isVisible) BOOL visible;
@property (nonatomic, assign, readwrite) NSInteger currentSpeedKmh;
@property (nonatomic, strong, nullable) LSSpeedPassthroughWindow *bubbleWindow;
@property (nonatomic, strong, nullable) UIView *bubbleView;
@property (nonatomic, strong, nullable) UILabel *speedLabel;
@property (nonatomic, strong, nullable) UILabel *unitLabel;
@property (nonatomic, strong, nullable) UILabel *limitBadge;
@property (nonatomic, strong, nullable) CLLocationManager *locationManager;
@property (nonatomic, assign) NSTimeInterval lastAlertTime;
@property (nonatomic, assign) BOOL initialized;

@end

@implementation LSSpeedBubbleController

+ (instancetype)sharedInstance {
    static LSSpeedBubbleController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LSSpeedBubbleController alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSInteger savedLimit = [defaults integerForKey:@"LiteSplitCB_SpeedLimit"];
        _speedLimitKmh = (savedLimit >= 20 && savedLimit <= 180) ? savedLimit : 60;
        if ([defaults objectForKey:@"LiteSplitCB_SpeedSound"] == nil) {
            _soundAlertEnabled = YES;
        } else {
            _soundAlertEnabled = [defaults boolForKey:@"LiteSplitCB_SpeedSound"];
        }
        _visible = YES;
        _currentSpeedKmh = 0;
        _lastAlertTime = 0;
    }
    return self;
}

- (UIWindowScene *)mainBuiltInWindowScene {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.screen == [UIScreen mainScreen]) {
                return ws;
            }
        }
    }
    return nil;
}

- (void)setupOnMainDisplay {
    if (self.initialized) {
        return;
    }
    self.initialized = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self buildBubbleWindow];
        [self startLocationIfNeeded];
    });
}

- (void)buildBubbleWindow {
    if (self.bubbleWindow) {
        return;
    }
    CGRect bounds = [UIScreen mainScreen].bounds;
    UIWindowScene *mainScene = [self mainBuiltInWindowScene];
    if (mainScene) {
        self.bubbleWindow = [[LSSpeedPassthroughWindow alloc] initWithWindowScene:mainScene];
    } else {
        self.bubbleWindow = [[LSSpeedPassthroughWindow alloc] initWithFrame:bounds];
    }
    self.bubbleWindow.frame = bounds;
    self.bubbleWindow.backgroundColor = [UIColor clearColor];
    self.bubbleWindow.windowLevel = UIWindowLevelStatusBar + 45;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    self.bubbleWindow.rootViewController = rootVC;

    CGFloat size = 62.0;
    UIView *bubble = [[UIView alloc] initWithFrame:CGRectMake(14.0, bounds.size.height * 0.22, size, size)];
    bubble.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.12 alpha:0.86];
    bubble.layer.cornerRadius = size * 0.5;
    bubble.layer.borderWidth = 2.5;
    bubble.layer.borderColor = [UIColor colorWithRed:0.18 green:0.80 blue:0.44 alpha:1.0].CGColor;
    bubble.clipsToBounds = NO;

    UILabel *speedLbl = [[UILabel alloc] initWithFrame:CGRectMake(0.0, 11.0, size, 28.0)];
    speedLbl.text = @"0";
    speedLbl.textColor = [UIColor whiteColor];
    speedLbl.textAlignment = NSTextAlignmentCenter;
    speedLbl.font = [UIFont monospacedDigitSystemFontOfSize:23.0 weight:UIFontWeightBold];
    [bubble addSubview:speedLbl];

    UILabel *unitLbl = [[UILabel alloc] initWithFrame:CGRectMake(0.0, 38.0, size, 14.0)];
    unitLbl.text = @"km/h";
    unitLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    unitLbl.textAlignment = NSTextAlignmentCenter;
    unitLbl.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold];
    [bubble addSubview:unitLbl];

    // Mini red-ring limit badge (e.g. 60)
    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(size - 22.0, -4.0, 26.0, 26.0)];
    badge.backgroundColor = [UIColor whiteColor];
    badge.textColor = [UIColor blackColor];
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont boldSystemFontOfSize:10.5];
    badge.layer.cornerRadius = 13.0;
    badge.layer.masksToBounds = YES;
    badge.layer.borderWidth = 2.5;
    badge.layer.borderColor = [UIColor colorWithRed:0.92 green:0.20 blue:0.20 alpha:1.0].CGColor;
    badge.text = [NSString stringWithFormat:@"%ld", (long)self.speedLimitKmh];
    [bubble addSubview:badge];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleBubblePan:)];
    [bubble addGestureRecognizer:pan];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cycleSpeedLimit)];
    [bubble addGestureRecognizer:tap];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.55;
    [bubble addGestureRecognizer:longPress];

    [rootVC.view addSubview:bubble];
    self.bubbleView = bubble;
    self.speedLabel = speedLbl;
    self.unitLabel = unitLbl;
    self.limitBadge = badge;
    self.bubbleWindow.hidden = !self.visible;
}

- (void)startLocationIfNeeded {
    if (!self.visible) {
        return;
    }
    if (!self.locationManager) {
        self.locationManager = [[CLLocationManager alloc] init];
        self.locationManager.delegate = self;
        // Lightweight balance for iPhone 6s A9 + CarPlay navigation.
        self.locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation;
        self.locationManager.distanceFilter = 2.0;
        self.locationManager.pausesLocationUpdatesAutomatically = NO;
    }
    if ([self.locationManager respondsToSelector:@selector(requestWhenInUseAuthorization)]) {
        [self.locationManager requestWhenInUseAuthorization];
    }
    [self.locationManager startUpdatingLocation];
}

- (void)stopLocation {
    [self.locationManager stopUpdatingLocation];
}

- (void)setVisible:(BOOL)visible {
    _visible = visible;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (visible) {
            [self buildBubbleWindow];
            self.bubbleWindow.hidden = NO;
            [self startLocationIfNeeded];
        } else {
            self.bubbleWindow.hidden = YES;
            [self stopLocation];
        }
    });
}

- (void)toggleVisible {
    [self setVisible:!self.visible];
}

- (void)updateSpeedLimit:(NSInteger)limitKmh {
    NSInteger clamped = MAX(20, MIN(180, limitKmh));
    self.speedLimitKmh = clamped;
    [[NSUserDefaults standardUserDefaults] setInteger:clamped forKey:@"LiteSplitCB_SpeedLimit"];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.limitBadge.text = [NSString stringWithFormat:@"%ld", (long)clamped];
        [self refreshSpeedAppearance];
    });
}

- (void)setSoundAlertEnabled:(BOOL)enabled {
    _soundAlertEnabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"LiteSplitCB_SpeedSound"];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.limitBadge.alpha = enabled ? 1.0 : 0.55;
    });
}

- (void)cycleSpeedLimit {
    static const NSInteger presets[] = { 50, 60, 80, 90, 100, 120 };
    static const NSUInteger count = sizeof(presets) / sizeof(presets[0]);
    NSInteger next = presets[0];
    for (NSUInteger i = 0; i < count; i++) {
        if (self.speedLimitKmh < presets[i]) {
            next = presets[i];
            break;
        }
    }
    [self updateSpeedLimit:next];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) {
        return;
    }
    [self setSoundAlertEnabled:!self.soundAlertEnabled];
    // Subtle haptic feedback when toggling mute.
    AudioServicesPlaySystemSound(1519);
}

- (void)handleBubblePan:(UIPanGestureRecognizer *)pan {
    if (!self.bubbleView || !self.bubbleWindow) {
        return;
    }
    CGRect bounds = [UIScreen mainScreen].bounds;
    CGPoint t = [pan translationInView:self.bubbleWindow];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat half = self.bubbleView.bounds.size.width * 0.5;
        CGFloat nx = MIN(MAX(half + 6.0, self.bubbleView.center.x + t.x), bounds.size.width - half - 6.0);
        CGFloat ny = MIN(MAX(half + 32.0, self.bubbleView.center.y + t.y), bounds.size.height - half - 24.0);
        self.bubbleView.center = CGPointMake(nx, ny);
        [pan setTranslation:CGPointZero inView:self.bubbleWindow];
    }
}

- (void)handleOrientationChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        CGRect bounds = [UIScreen mainScreen].bounds;
        if (self.bubbleWindow) {
            self.bubbleWindow.frame = bounds;
        }
        if (self.bubbleView) {
            CGFloat half = self.bubbleView.bounds.size.width * 0.5;
            CGFloat nx = MIN(MAX(half + 6.0, self.bubbleView.center.x), bounds.size.width - half - 6.0);
            CGFloat ny = MIN(MAX(half + 32.0, self.bubbleView.center.y), bounds.size.height - half - 24.0);
            self.bubbleView.center = CGPointMake(nx, ny);
        }
    });
}

- (void)handleLowMemoryWarning {
    if (self.locationManager) {
        self.locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters;
    }
}

#pragma mark - CLLocationManagerDelegate

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    CLLocation *loc = locations.lastObject;
    if (!loc || loc.speed < 0) {
        return;
    }
    NSInteger kmh = (NSInteger)llround(loc.speed * 3.6);
    if (kmh < 2) {
        kmh = 0; // Suppress GPS jitter while parked.
    }
    self.currentSpeedKmh = kmh;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.speedLabel.text = [NSString stringWithFormat:@"%ld", (long)kmh];
        [self refreshSpeedAppearance];
    });
}

- (void)refreshSpeedAppearance {
    if (!self.bubbleView) {
        return;
    }
    NSInteger kmh = self.currentSpeedKmh;
    NSInteger limit = self.speedLimitKmh;

    if (kmh > limit) {
        // Over limit: red border + red-tinted background + optional beep (cooldown 4s).
        self.bubbleView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0].CGColor;
        self.bubbleView.backgroundColor = [UIColor colorWithRed:0.45 green:0.06 blue:0.06 alpha:0.92];
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.soundAlertEnabled && (now - self.lastAlertTime) >= 4.0) {
            self.lastAlertTime = now;
            AudioServicesPlaySystemSound(1053); // Crisp short warning tone.
        }
    } else if (kmh >= limit - 5 && kmh > 0) {
        // Approaching limit: amber warning.
        self.bubbleView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.75 blue:0.12 alpha:1.0].CGColor;
        self.bubbleView.backgroundColor = [UIColor colorWithRed:0.24 green:0.18 blue:0.04 alpha:0.88];
    } else {
        // Safe speed: emerald green.
        self.bubbleView.layer.borderColor = [UIColor colorWithRed:0.18 green:0.80 blue:0.44 alpha:1.0].CGColor;
        self.bubbleView.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.12 alpha:0.86];
    }
}

@end
