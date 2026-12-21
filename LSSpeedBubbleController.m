#import "LSSpeedBubbleController.h"
#import "LSSettings.h"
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
@property (nonatomic, weak, nullable) UIWindowScene *activeScene;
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
        NSInteger savedLimit = [defaults integerForKey:@"SuperFadilpro_SpeedLimit"];
        _speedLimitKmh = (savedLimit >= 20 && savedLimit <= 180) ? savedLimit : 60;
        if ([defaults objectForKey:@"SuperFadilpro_SpeedSound"] == nil) {
            _soundAlertEnabled = YES;
        } else {
            _soundAlertEnabled = [defaults boolForKey:@"SuperFadilpro_SpeedSound"];
        }
        _visible = YES;
        _currentSpeedKmh = 0;
        _lastAlertTime = 0;
    }
    return self;
}

- (void)setupOnTargetDisplay {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindowScene *target = LSPreferredCarPlayOrMainScene();
        if (LSIsCarPlayProcess()) {
            target = LSCarPlayExternalWindowScene() ?: target;
        }
        [self rebindToTargetScene:target];
        self.initialized = YES;
        [self startLocationIfNeeded];
    });
}

- (void)rebindToTargetScene:(UIWindowScene *)scene {
    if (!scene) {
        if (self.bubbleWindow) {
            self.bubbleWindow.hidden = YES;
            self.bubbleWindow = nil;
            self.bubbleView = nil;
        }
        return;
    }
    if (self.bubbleWindow && self.activeScene == scene) {
        self.bubbleWindow.frame = LSBoundsForWindowScene(scene);
        self.bubbleWindow.hidden = !self.visible;
        [self clampBubbleInsideBounds];
        return;
    }

    // Rebuild window cleanly on the target UIWindowScene (CarPlay or main screen).
    if (self.bubbleWindow) {
        self.bubbleWindow.hidden = YES;
        self.bubbleWindow = nil;
        self.bubbleView = nil;
    }
    self.activeScene = scene;
    CGRect bounds = LSBoundsForWindowScene(scene);
    BOOL isCar = (scene.screen != [UIScreen mainScreen]);

    self.bubbleWindow = [[LSSpeedPassthroughWindow alloc] initWithWindowScene:scene];
    self.bubbleWindow.frame = bounds;
    self.bubbleWindow.backgroundColor = [UIColor clearColor];
    self.bubbleWindow.windowLevel = UIWindowLevelStatusBar + 45;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    self.bubbleWindow.rootViewController = rootVC;

    CGFloat size = isCar ? 70.0 : 62.0;
    CGFloat startX = isCar ? 18.0 : 14.0;
    CGFloat startY = isCar ? 18.0 : (bounds.size.height * 0.22);

    UIView *bubble = [[UIView alloc] initWithFrame:CGRectMake(startX, startY, size, size)];
    bubble.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.10 alpha:0.90];
    bubble.layer.cornerRadius = size * 0.5;
    bubble.layer.borderWidth = 3.0;
    bubble.layer.borderColor = [UIColor colorWithRed:0.18 green:0.80 blue:0.44 alpha:1.0].CGColor;
    bubble.clipsToBounds = NO;

    UILabel *speedLbl = [[UILabel alloc] initWithFrame:CGRectMake(0.0, size * 0.16, size, size * 0.45)];
    speedLbl.text = [NSString stringWithFormat:@"%ld", (long)self.currentSpeedKmh];
    speedLbl.textColor = [UIColor whiteColor];
    speedLbl.textAlignment = NSTextAlignmentCenter;
    speedLbl.font = [UIFont monospacedDigitSystemFontOfSize:(isCar ? 26.0 : 23.0) weight:UIFontWeightBold];
    [bubble addSubview:speedLbl];

    UILabel *unitLbl = [[UILabel alloc] initWithFrame:CGRectMake(0.0, size * 0.60, size, 14.0)];
    unitLbl.text = @"km/h";
    unitLbl.textColor = [UIColor colorWithWhite:0.86 alpha:1.0];
    unitLbl.textAlignment = NSTextAlignmentCenter;
    unitLbl.font = [UIFont systemFontOfSize:(isCar ? 10.5 : 9.5) weight:UIFontWeightSemibold];
    [bubble addSubview:unitLbl];

    // High-contrast road-sign limit badge (crisp black text on white circle, thick red ring).
    CGFloat badgeSize = isCar ? 30.0 : 28.0;
    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(size - badgeSize * 0.72, -5.0, badgeSize, badgeSize)];
    badge.backgroundColor = [UIColor whiteColor];
    badge.textColor = [UIColor blackColor];
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont systemFontOfSize:(isCar ? 11.5 : 10.5) weight:UIFontWeightHeavy];
    badge.layer.cornerRadius = badgeSize * 0.5;
    badge.layer.masksToBounds = YES;
    badge.layer.borderWidth = 3.0;
    badge.layer.borderColor = [UIColor colorWithRed:0.90 green:0.15 blue:0.15 alpha:1.0].CGColor;
    badge.text = [NSString stringWithFormat:@"%ld", (long)self.speedLimitKmh];
    badge.alpha = self.soundAlertEnabled ? 1.0 : 0.65;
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
    [self refreshSpeedAppearance];
}

- (void)startLocationIfNeeded {
    if (!self.visible) {
        return;
    }
    if (!self.locationManager) {
        self.locationManager = [[CLLocationManager alloc] init];
        self.locationManager.delegate = self;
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
            if (!self.bubbleWindow) {
                [self setupOnTargetDisplay];
            } else {
                self.bubbleWindow.hidden = NO;
                [self startLocationIfNeeded];
            }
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
    [[NSUserDefaults standardUserDefaults] setInteger:clamped forKey:@"SuperFadilpro_SpeedLimit"];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.limitBadge.text = [NSString stringWithFormat:@"%ld", (long)clamped];
        [self refreshSpeedAppearance];
    });
}

- (void)setSoundAlertEnabled:(BOOL)enabled {
    _soundAlertEnabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"SuperFadilpro_SpeedSound"];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.limitBadge.alpha = enabled ? 1.0 : 0.65;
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
    AudioServicesPlaySystemSound(1519);
}

- (void)handleBubblePan:(UIPanGestureRecognizer *)pan {
    if (!self.bubbleView || !self.bubbleWindow) {
        return;
    }
    CGRect bounds = self.bubbleWindow.bounds;
    CGPoint t = [pan translationInView:self.bubbleWindow];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat half = self.bubbleView.bounds.size.width * 0.5;
        CGFloat nx = MIN(MAX(half + 6.0, self.bubbleView.center.x + t.x), bounds.size.width - half - 6.0);
        CGFloat ny = MIN(MAX(half + 12.0, self.bubbleView.center.y + t.y), bounds.size.height - half - 12.0);
        self.bubbleView.center = CGPointMake(nx, ny);
        [pan setTranslation:CGPointZero inView:self.bubbleWindow];
    }
}

- (void)clampBubbleInsideBounds {
    if (!self.bubbleView || !self.bubbleWindow) {
        return;
    }
    CGRect bounds = self.bubbleWindow.bounds;
    CGFloat half = self.bubbleView.bounds.size.width * 0.5;
    CGFloat nx = MIN(MAX(half + 6.0, self.bubbleView.center.x), bounds.size.width - half - 6.0);
    CGFloat ny = MIN(MAX(half + 12.0, self.bubbleView.center.y), bounds.size.height - half - 12.0);
    self.bubbleView.center = CGPointMake(nx, ny);
}

- (void)handleOrientationChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.bubbleWindow && self.activeScene) {
            self.bubbleWindow.frame = LSBoundsForWindowScene(self.activeScene);
        }
        [self clampBubbleInsideBounds];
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
        kmh = 0;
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
        self.bubbleView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0].CGColor;
        self.bubbleView.backgroundColor = [UIColor colorWithRed:0.48 green:0.06 blue:0.06 alpha:0.94];
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.soundAlertEnabled && (now - self.lastAlertTime) >= 4.0) {
            self.lastAlertTime = now;
            AudioServicesPlaySystemSound(1053);
        }
    } else if (kmh >= limit - 5 && kmh > 0) {
        self.bubbleView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.75 blue:0.12 alpha:1.0].CGColor;
        self.bubbleView.backgroundColor = [UIColor colorWithRed:0.26 green:0.19 blue:0.04 alpha:0.92];
    } else {
        self.bubbleView.layer.borderColor = [UIColor colorWithRed:0.18 green:0.80 blue:0.44 alpha:1.0].CGColor;
        self.bubbleView.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.10 alpha:0.90];
    }
}

@end
