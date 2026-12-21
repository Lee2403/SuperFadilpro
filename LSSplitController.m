#import "LSSplitController.h"
#import "LSSettings.h"
#import "LSSpeedBubbleController.h"
#import "LSVoiceCommandManager.h"
#import <objc/runtime.h>
#import <objc/message.h>

@interface LSSplitPassthroughWindow : UIWindow
@end

@implementation LSSplitPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}
@end

@interface LSAppEntry : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@end

@implementation LSAppEntry
@end

@interface LSSplitController () <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, assign, readwrite, getter=isSplitActive) BOOL splitActive;
@property (nonatomic, copy, nullable, readwrite) NSString *secondaryBundleID;
@property (nonatomic, strong) NSMutableSet<NSString *> *externalBundleIDs;

@property (nonatomic, strong, nullable) LSSplitPassthroughWindow *pillWindow;
@property (nonatomic, weak, nullable) UIWindowScene *activeScene;
@property (nonatomic, strong, nullable) UIView *edgeDockView;
@property (nonatomic, strong, nullable) UIButton *edgePillButton;
@property (nonatomic, strong, nullable) UIButton *micButton;
@property (nonatomic, strong, nullable) UILabel *toastLabel;

@property (nonatomic, strong, nullable) LSSplitPassthroughWindow *splitWindow;
@property (nonatomic, strong, nullable) UIView *secondaryContainer;
@property (nonatomic, strong, nullable) UIView *dividerView;
@property (nonatomic, strong, nullable) UIViewController *secondarySceneVC;
@property (nonatomic, strong, nullable) id secondarySceneHandle;

@property (nonatomic, strong, nullable) UIView *pickerOverlay;
@property (nonatomic, strong, nullable) UITableView *pickerTableView;
@property (nonatomic, copy) NSArray<LSAppEntry *> *availableApps;

@property (nonatomic, assign) BOOL initialized;

@end

@implementation LSSplitController

+ (instancetype)sharedInstance {
    static LSSplitController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LSSplitController alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _splitRatio = kLSDefaultSplitRatio;
        _externalBundleIDs = [NSMutableSet set];
        _availableApps = @[];
    }
    return self;
}

#pragma mark - CarPlay / CarBridge Display Guard

- (void)markBundleID:(NSString *)bundleID onExternalDisplay:(BOOL)isExternal {
    if (!bundleID || bundleID.length == 0) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (isExternal) {
            [self.externalBundleIDs addObject:bundleID];
        } else {
            [self.externalBundleIDs removeObject:bundleID];
        }
    });
}

- (BOOL)isBundleIDOnExternalDisplay:(NSString *)bundleID {
    if (!bundleID || bundleID.length == 0) {
        return NO;
    }
    return [self.externalBundleIDs containsObject:bundleID];
}

#pragma mark - Target Scene Resolution (CarPlay First!)

- (UIWindowScene *)resolveTargetScene {
    if (LSIsCarPlayProcess()) {
        // Inside CarPlayApp: ONLY attach to the CarPlay display scene.
        return LSCarPlayExternalWindowScene() ?: LSPreferredCarPlayOrMainScene();
    }
    // Inside SpringBoard: prefer CarPlay display if connected, otherwise phone mainScreen.
    return LSPreferredCarPlayOrMainScene();
}

- (void)setupOnTargetDisplay {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.initialized) {
            self.initialized = YES;

            __weak typeof(self) weakSelf = self;
            [LSVoiceCommandManager sharedInstance].statusHandler = ^(NSString *statusMessage, BOOL isListening) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) {
                    return;
                }
                strongSelf.micButton.backgroundColor = isListening
                    ? [UIColor colorWithRed:0.92 green:0.20 blue:0.20 alpha:0.95]
                    : [UIColor colorWithWhite:0.15 alpha:0.86];
                if (statusMessage.length > 0) {
                    [strongSelf showToastMessage:statusMessage];
                }
            };

            NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
            [nc addObserver:self selector:@selector(handleOrientationChange) name:UIDeviceOrientationDidChangeNotification object:nil];
            [nc addObserver:self selector:@selector(handleLowMemoryWarning) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
            [nc addObserver:self selector:@selector(refreshDisplayBinding) name:UIScreenDidConnectNotification object:nil];
            [nc addObserver:self selector:@selector(refreshDisplayBinding) name:UIScreenDidDisconnectNotification object:nil];
            [nc addObserver:self selector:@selector(refreshDisplayBinding) name:UISceneDidActivateNotification object:nil];
        }
        [self refreshDisplayBinding];
    });
}

- (void)refreshDisplayBinding {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindowScene *target = [self resolveTargetScene];
        if (!target) {
            return;
        }
        // In CarPlayApp, don't mount on phone screen if CarPlay screen isn't ready yet.
        if (LSIsCarPlayProcess() && target.screen == [UIScreen mainScreen]) {
            return;
        }

        if (self.activeScene != target || !self.pillWindow) {
            [self teardownPillWindow];
            self.activeScene = target;
            [self buildEdgePillWindowOnScene:target];
            if (self.isSplitActive) {
                [self closeSplitMode];
            }
        } else {
            self.pillWindow.frame = LSBoundsForWindowScene(target);
        }

        [[LSSpeedBubbleController sharedInstance] rebindToTargetScene:target];
        [[LSSpeedBubbleController sharedInstance] setupOnTargetDisplay];
    });
}

- (void)teardownPillWindow {
    if (self.pillWindow) {
        self.pillWindow.hidden = YES;
        self.pillWindow = nil;
        self.edgeDockView = nil;
        self.edgePillButton = nil;
        self.micButton = nil;
        self.toastLabel = nil;
    }
}

- (void)buildEdgePillWindowOnScene:(UIWindowScene *)scene {
    CGRect bounds = LSBoundsForWindowScene(scene);
    BOOL isCar = (scene.screen != [UIScreen mainScreen]);

    self.pillWindow = [[LSSplitPassthroughWindow alloc] initWithWindowScene:scene];
    self.pillWindow.frame = bounds;
    self.pillWindow.backgroundColor = [UIColor clearColor];
    self.pillWindow.windowLevel = UIWindowLevelStatusBar + 50;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    self.pillWindow.rootViewController = rootVC;

    CGFloat dockW = isCar ? 38.0 : 28.0;
    CGFloat dockH = isCar ? 108.0 : 92.0;
    CGFloat dockY = (bounds.size.height - dockH) * 0.5;

    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(bounds.size.width - dockW, dockY, dockW, dockH)];
    dock.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.78];
    dock.layer.cornerRadius = isCar ? 16.0 : 14.0;
    dock.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;
    dock.alpha = isCar ? 0.88 : 0.62;

    UIButton *splitBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    splitBtn.frame = CGRectMake(3.0, 6.0, dockW - 6.0, (dockH - 18.0) * 0.5);
    [splitBtn setTitle:@"⊞" forState:UIControlStateNormal];
    [splitBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    splitBtn.titleLabel.font = [UIFont boldSystemFontOfSize:(isCar ? 18.0 : 14.0)];
    splitBtn.accessibilityLabel = @"SuperFadilpro Split";
    [splitBtn addTarget:self action:@selector(toggleSplitMode) forControlEvents:UIControlEventTouchUpInside];
    [dock addSubview:splitBtn];

    UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(6.0, dockH * 0.5, dockW - 12.0, 1.0)];
    sep.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.28];
    [dock addSubview:sep];

    UIButton *micBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    micBtn.frame = CGRectMake(3.0, dockH * 0.5 + 4.0, dockW - 6.0, (dockH - 18.0) * 0.5);
    micBtn.layer.cornerRadius = 10.0;
    micBtn.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.86];
    [micBtn setTitle:@"🎙" forState:UIControlStateNormal];
    micBtn.titleLabel.font = [UIFont systemFontOfSize:(isCar ? 15.0 : 12.0)];
    micBtn.accessibilityLabel = @"SuperFadilpro Voice";
    [micBtn addTarget:self action:@selector(handleMicTap) forControlEvents:UIControlEventTouchUpInside];
    [dock addSubview:micBtn];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockPan:)];
    [dock addGestureRecognizer:pan];

    [rootVC.view addSubview:dock];
    self.edgeDockView = dock;
    self.edgePillButton = splitBtn;
    self.micButton = micBtn;
    self.pillWindow.hidden = NO;
}

- (void)handleMicTap {
    self.edgeDockView.alpha = 0.96;
    [[LSVoiceCommandManager sharedInstance] toggleListening];
}

- (void)showToastMessage:(NSString *)message {
    if (!self.pillWindow || message.length == 0) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        CGRect bounds = self.pillWindow.bounds;
        if (!self.toastLabel) {
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
            lbl.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.92];
            lbl.textColor = [UIColor whiteColor];
            lbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.layer.cornerRadius = 14.0;
            lbl.layer.masksToBounds = YES;
            [self.pillWindow.rootViewController.view addSubview:lbl];
            self.toastLabel = lbl;
        }
        self.toastLabel.text = message;
        CGFloat maxW = bounds.size.width - 80.0;
        CGSize fit = [self.toastLabel sizeThatFits:CGSizeMake(maxW, 34.0)];
        CGFloat w = MIN(maxW, fit.width + 28.0);
        self.toastLabel.frame = CGRectMake((bounds.size.width - w) * 0.5, 18.0, w, 32.0);
        self.toastLabel.alpha = 1.0;

        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideToast) object:nil];
        [self performSelector:@selector(hideToast) withObject:nil afterDelay:2.4];
    });
}

- (void)hideToast {
    [UIView animateWithDuration:0.25 animations:^{
        self.toastLabel.alpha = 0.0;
    }];
}

- (void)handleDockPan:(UIPanGestureRecognizer *)pan {
    if (!self.edgeDockView || !self.pillWindow) {
        return;
    }
    CGRect bounds = self.pillWindow.bounds;
    CGPoint translation = [pan translationInView:self.pillWindow];
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.edgeDockView.alpha = 0.96;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat halfH = self.edgeDockView.bounds.size.height * 0.5;
        CGFloat halfW = self.edgeDockView.bounds.size.width * 0.5;
        CGFloat newY = MAX(halfH + 16.0, MIN(bounds.size.height - halfH - 16.0, self.edgeDockView.center.y + translation.y));
        self.edgeDockView.center = CGPointMake(bounds.size.width - halfW, newY);
        [pan setTranslation:CGPointZero inView:self.pillWindow];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        BOOL isCar = (self.activeScene && self.activeScene.screen != [UIScreen mainScreen]);
        [UIView animateWithDuration:0.25 animations:^{
            self.edgeDockView.alpha = isCar ? 0.88 : 0.62;
        }];
    }
}

#pragma mark - Split Mode Controls

- (void)toggleSplitMode {
    if (self.isSplitActive || self.pickerOverlay) {
        [self closeSplitMode];
    } else {
        [self showAppPicker];
    }
}

- (void)ensureSplitWindow {
    UIWindowScene *target = self.activeScene ?: [self resolveTargetScene];
    if (self.splitWindow && self.splitWindow.windowScene == target) {
        self.splitWindow.frame = LSBoundsForWindowScene(target);
        self.splitWindow.hidden = NO;
        return;
    }
    if (self.splitWindow) {
        self.splitWindow.hidden = YES;
        self.splitWindow = nil;
    }
    CGRect bounds = LSBoundsForWindowScene(target);
    if (target) {
        self.splitWindow = [[LSSplitPassthroughWindow alloc] initWithWindowScene:target];
    } else {
        self.splitWindow = [[LSSplitPassthroughWindow alloc] initWithFrame:bounds];
    }
    self.splitWindow.frame = bounds;
    self.splitWindow.backgroundColor = [UIColor clearColor];
    self.splitWindow.windowLevel = UIWindowLevelNormal + 10;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    self.splitWindow.rootViewController = rootVC;
    self.splitWindow.hidden = NO;
}

- (void)showAppPicker {
    [self reloadAvailableApps];
    [self ensureSplitWindow];

    if (self.pickerOverlay) {
        [self.pickerOverlay removeFromSuperview];
    }

    CGRect bounds = self.splitWindow.bounds;
    UIView *overlay = [[UIView alloc] initWithFrame:bounds];
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.48];

    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissPickerOnly)];
    dismissTap.cancelsTouchesInView = NO;
    UIView *backdrop = [[UIView alloc] initWithFrame:bounds];
    [backdrop addGestureRecognizer:dismissTap];
    [overlay addSubview:backdrop];

    CGFloat cardW = MIN(bounds.size.width - 40.0, 360.0);
    CGFloat cardH = MIN(bounds.size.height - 32.0, 400.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((bounds.size.width - cardW) * 0.5,
                                                            (bounds.size.height - cardH) * 0.5,
                                                            cardW,
                                                            cardH)];
    card.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.12 alpha:0.98];
    card.layer.cornerRadius = 16.0;
    card.clipsToBounds = YES;

    BOOL isCar = (self.activeScene && self.activeScene.screen != [UIScreen mainScreen]);
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 10.0, cardW - 112.0, 30.0)];
    title.text = isCar ? @"SuperFadilpro • CarPlay" : @"Chọn app chia đôi";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:16.0];
    [card addSubview:title];

    UIButton *speedToggleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    speedToggleBtn.frame = CGRectMake(cardW - 92.0, 7.0, 46.0, 36.0);
    [speedToggleBtn setTitle:@"km/h" forState:UIControlStateNormal];
    [speedToggleBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
    speedToggleBtn.titleLabel.font = [UIFont boldSystemFontOfSize:12.5];
    [speedToggleBtn addTarget:self action:@selector(toggleSpeedBubbleFromPicker) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:speedToggleBtn];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(cardW - 44.0, 7.0, 36.0, 36.0);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    [closeBtn addTarget:self action:@selector(closeSplitMode) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:closeBtn];

    UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0.0, 46.0, cardW, cardH - 46.0) style:UITableViewStylePlain];
    table.backgroundColor = [UIColor clearColor];
    table.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = 46.0;
    [card addSubview:table];

    [overlay addSubview:card];
    [self.splitWindow.rootViewController.view addSubview:overlay];

    self.pickerOverlay = overlay;
    self.pickerTableView = table;
    [table reloadData];
}

- (void)toggleSpeedBubbleFromPicker {
    [[LSSpeedBubbleController sharedInstance] toggleVisible];
    BOOL visible = [LSSpeedBubbleController sharedInstance].isVisible;
    [self showToastMessage:visible ? @"Đã hiện bong bóng tốc độ" : @"Đã ẩn bong bóng tốc độ"];
}

- (void)dismissPickerOnly {
    [self.pickerOverlay removeFromSuperview];
    self.pickerOverlay = nil;
    self.pickerTableView = nil;
    if (!self.isSplitActive) {
        self.splitWindow.hidden = YES;
        self.splitWindow = nil;
    }
}

#pragma mark - App Discovery (SpringBoard + CarPlay Quick Presets)

- (void)reloadAvailableApps {
    NSMutableArray<LSAppEntry *> *entries = [NSMutableArray array];
    Class appControllerCls = NSClassFromString(@"SBApplicationController");
    if (appControllerCls && [appControllerCls respondsToSelector:@selector(sharedInstance)]) {
        id (*msgSendObj)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        id controller = msgSendObj(appControllerCls, @selector(sharedInstance));
        SEL allAppsSel = NSSelectorFromString(@"allApplications");
        if (controller && [controller respondsToSelector:allAppsSel]) {
            NSArray *apps = msgSendObj(controller, allAppsSel);
            for (id app in apps) {
                NSString *bundleID = nil;
                NSString *name = nil;
                if ([app respondsToSelector:@selector(bundleIdentifier)]) {
                    bundleID = msgSendObj(app, @selector(bundleIdentifier));
                }
                if ([app respondsToSelector:@selector(displayName)]) {
                    name = msgSendObj(app, @selector(displayName));
                }
                if (LSIsExcludedBundleID(bundleID) || !name || name.length == 0) {
                    continue;
                }
                if ([app respondsToSelector:@selector(isSystemApplication)]) {
                    BOOL (*msgSendBool)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
                    BOOL isSys = msgSendBool(app, NSSelectorFromString(@"isSystemApplication"));
                    if (isSys && ![bundleID isEqualToString:@"com.apple.mobilesafari"] &&
                        ![bundleID isEqualToString:@"com.apple.Maps"] &&
                        ![bundleID isEqualToString:@"com.apple.MobileSMS"] &&
                        ![bundleID isEqualToString:@"com.apple.mobilenotes"] &&
                        ![bundleID isEqualToString:@"com.apple.Music"]) {
                        continue;
                    }
                }
                LSAppEntry *entry = [[LSAppEntry alloc] init];
                entry.bundleID = bundleID;
                entry.displayName = name;
                [entries addObject:entry];
            }
        }
    }

    // Inside CarPlayApp, SBApplicationController is unavailable; expose fast presets directly.
    if (entries.count == 0) {
        NSArray<NSArray<NSString *> *> *presets = @[
            @[ @"AI Maps", @"vn.aimap.ios" ],
            @[ @"GOFA", @"com.lumi.GOFA" ],
            @[ @"Google Maps", @"com.google.Maps" ],
            @[ @"Bản đồ (Apple)", @"com.apple.Maps" ],
            @[ @"YouTube", @"com.google.ios.youtube" ],
            @[ @"Spotify", @"com.spotify.client" ],
            @[ @"Zing MP3", @"vn.com.vng.zingmp3" ],
            @[ @"SoundCloud", @"com.soundcloud.TouchApp" ],
            @[ @"Nhạc", @"com.apple.Music" ],
            @[ @"Waze", @"com.waze.iphone" ]
        ];
        for (NSArray<NSString *> *pair in presets) {
            LSAppEntry *e = [[LSAppEntry alloc] init];
            e.displayName = pair[0];
            e.bundleID = pair[1];
            [entries addObject:e];
        }
    } else {
        [entries sortUsingComparator:^NSComparisonResult(LSAppEntry *a, LSAppEntry *b) {
            return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
        }];
    }
    self.availableApps = entries;
}

#pragma mark - Secondary App Scene Hosting

- (void)openSecondaryAppWithBundleID:(NSString *)bundleID {
    if (!bundleID || LSIsExcludedBundleID(bundleID)) {
        [self dismissPickerOnly];
        return;
    }

    [self dismissPickerOnly];
    [self ensureSplitWindow];
    [self teardownSecondaryScene];

    self.secondaryBundleID = bundleID;
    self.splitActive = YES;

    UIView *container = [[UIView alloc] initWithFrame:CGRectZero];
    container.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.09 alpha:1.0];
    container.clipsToBounds = YES;
    container.layer.cornerRadius = 10.0;
    [self.splitWindow.rootViewController.view addSubview:container];
    self.secondaryContainer = container;

    UIView *divider = [[UIView alloc] initWithFrame:CGRectZero];
    divider.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:0.96];
    divider.userInteractionEnabled = YES;

    UIView *grip = [[UIView alloc] initWithFrame:CGRectZero];
    grip.backgroundColor = [UIColor colorWithWhite:0.78 alpha:0.90];
    grip.layer.cornerRadius = 2.0;
    grip.tag = 1001;
    grip.userInteractionEnabled = NO;
    [divider addSubview:grip];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.tag = 1002;
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:11.0];
    closeBtn.backgroundColor = [UIColor colorWithWhite:0.28 alpha:1.0];
    closeBtn.layer.cornerRadius = 8.0;
    [closeBtn addTarget:self action:@selector(closeSplitMode) forControlEvents:UIControlEventTouchUpInside];
    [divider addSubview:closeBtn];

    UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDividerPan:)];
    [divider addGestureRecognizer:drag];

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cycleSplitRatio)];
    doubleTap.numberOfTapsRequired = 2;
    [divider addGestureRecognizer:doubleTap];

    [self.splitWindow.rootViewController.view addSubview:divider];
    self.dividerView = divider;

    BOOL hosted = [self mountLiveSceneForBundleID:bundleID inContainer:container];
    if (!hosted) {
        UILabel *fallback = [[UILabel alloc] initWithFrame:CGRectInset(container.bounds, 16, 16)];
        fallback.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        fallback.textColor = [UIColor lightGrayColor];
        fallback.numberOfLines = 0;
        fallback.textAlignment = NSTextAlignmentCenter;
        fallback.font = [UIFont systemFontOfSize:13.0];
        fallback.text = [NSString stringWithFormat:@"Đang mở qua CarBridge / SpringBoard:\n%@\n(Dùng Portal hoặc chia đôi trên điện thoại nếu app chặn scene phụ)", bundleID];
        [container addSubview:fallback];
    }

    [self layoutSplitViews];
}

- (BOOL)mountLiveSceneForBundleID:(NSString *)bundleID inContainer:(UIView *)container {
    Class appControllerCls = NSClassFromString(@"SBApplicationController");
    Class sceneManagerCls = NSClassFromString(@"SBSceneManagerCoordinator");
    if (!appControllerCls || !sceneManagerCls) {
        // Inside CarPlayApp: trigger launch via LSApplicationWorkspace safely.
        Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
        if (wsCls && [wsCls respondsToSelector:@selector(defaultWorkspace)]) {
            id ws = ((id (*)(id, SEL))objc_msgSend)(wsCls, @selector(defaultWorkspace));
            SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
            if (ws && [ws respondsToSelector:openSel]) {
                ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, openSel, bundleID);
            }
        }
        return NO;
    }

    id (*msgSendObj)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id (*msgSendObj1)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;

    id appController = msgSendObj(appControllerCls, @selector(sharedInstance));
    SEL appForBundleSel = NSSelectorFromString(@"applicationWithBundleIdentifier:");
    if (!appController || ![appController respondsToSelector:appForBundleSel]) {
        return NO;
    }
    id sbApp = msgSendObj1(appController, appForBundleSel, bundleID);
    if (!sbApp) {
        return NO;
    }

    id coordinator = msgSendObj(sceneManagerCls, @selector(sharedInstance));
    SEL mainMgrSel = NSSelectorFromString(@"mainDisplaySceneManager");
    if (!coordinator || ![coordinator respondsToSelector:mainMgrSel]) {
        return NO;
    }
    id mainSceneManager = msgSendObj(coordinator, mainMgrSel);
    if (!mainSceneManager) {
        return NO;
    }

    SEL fetchOrCreateSel = NSSelectorFromString(@"fetchOrCreateApplicationSceneHandleForRequest:");
    Class entityCls = NSClassFromString(@"SBDeviceApplicationSceneEntity");
    if (entityCls && [mainSceneManager respondsToSelector:fetchOrCreateSel]) {
        id sceneEntity = ((id (*)(id, SEL, id))objc_msgSend)([entityCls alloc], NSSelectorFromString(@"initWithApplication:"), sbApp);
        if (sceneEntity && [sceneEntity respondsToSelector:NSSelectorFromString(@"sceneHandle")]) {
            id handle = msgSendObj(sceneEntity, NSSelectorFromString(@"sceneHandle"));
            Class vcCls = NSClassFromString(@"SBDeviceApplicationSceneViewController");
            if (handle && vcCls) {
                UIViewController *sceneVC = ((id (*)(id, SEL, id))objc_msgSend)([vcCls alloc], NSSelectorFromString(@"initWithSceneHandle:"), handle);
                if (sceneVC) {
                    if ([sceneVC respondsToSelector:NSSelectorFromString(@"setDisplayMode:animationFactory:completion:")]) {
                        ((void (*)(id, SEL, NSInteger, id, id))objc_msgSend)(
                            sceneVC,
                            NSSelectorFromString(@"setDisplayMode:animationFactory:completion:"),
                            4, nil, nil
                        );
                    }
                    sceneVC.view.frame = container.bounds;
                    sceneVC.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                    [container addSubview:sceneVC.view];
                    self.secondarySceneVC = sceneVC;
                    self.secondarySceneHandle = handle;
                    return YES;
                }
            }
        }
    }

    Class appVCCls = NSClassFromString(@"SBAppViewController");
    if (appVCCls) {
        SEL initSel = NSSelectorFromString(@"initWithIdentifier:andApplicationSceneEntity:");
        if ([appVCCls instancesRespondToSelector:initSel] && entityCls) {
            id entity = ((id (*)(id, SEL, id))objc_msgSend)([entityCls alloc], NSSelectorFromString(@"initWithApplication:"), sbApp);
            UIViewController *appVC = ((id (*)(id, SEL, id, id))objc_msgSend)([appVCCls alloc], initSel, @"com.lee2403.superfadilpro.secondary", entity);
            if (appVC) {
                if ([appVC respondsToSelector:NSSelectorFromString(@"setRequestedMode:")]) {
                    ((void (*)(id, SEL, NSInteger))objc_msgSend)(appVC, NSSelectorFromString(@"setRequestedMode:"), 2);
                }
                appVC.view.frame = container.bounds;
                appVC.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [container addSubview:appVC.view];
                self.secondarySceneVC = appVC;
                return YES;
            }
        }
    }

    return NO;
}

- (void)teardownSecondaryScene {
    if (self.secondarySceneVC) {
        [self.secondarySceneVC.view removeFromSuperview];
        if ([self.secondarySceneVC respondsToSelector:NSSelectorFromString(@"invalidate")]) {
            ((void (*)(id, SEL))objc_msgSend)(self.secondarySceneVC, NSSelectorFromString(@"invalidate"));
        }
        self.secondarySceneVC = nil;
    }
    self.secondarySceneHandle = nil;
    [self.secondaryContainer removeFromSuperview];
    self.secondaryContainer = nil;
    [self.dividerView removeFromSuperview];
    self.dividerView = nil;
}

- (void)closeSplitMode {
    self.splitActive = NO;
    self.secondaryBundleID = nil;
    [self dismissPickerOnly];
    [self teardownSecondaryScene];
    if (self.splitWindow) {
        self.splitWindow.hidden = YES;
        self.splitWindow = nil;
    }
}

- (void)handleLowMemoryWarning {
    [[LSSpeedBubbleController sharedInstance] handleLowMemoryWarning];
    if (self.isSplitActive) {
        [self closeSplitMode];
        [self showToastMessage:@"Tự đóng chia đôi để giữ RAM"];
    }
}

#pragma mark - Layout & Gestures

- (void)handleOrientationChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshDisplayBinding];
        if (self.isSplitActive) {
            [self layoutSplitViews];
        }
        [[LSSpeedBubbleController sharedInstance] handleOrientationChange];
    });
}

- (void)layoutSplitViews {
    if (!self.secondaryContainer || !self.dividerView || !self.splitWindow) {
        return;
    }
    CGRect bounds = self.splitWindow.bounds;
    BOOL isLandscape = bounds.size.width > bounds.size.height;
    CGFloat ratio = MAX(kLSMinSplitRatio, MIN(kLSMaxSplitRatio, self.splitRatio));
    CGFloat t = kLSDividerThickness;

    UIView *grip = [self.dividerView viewWithTag:1001];
    UIButton *closeBtn = (UIButton *)[self.dividerView viewWithTag:1002];

    if (isLandscape) {
        CGFloat splitX = floor(bounds.size.width * ratio);
        self.dividerView.frame = CGRectMake(splitX - t * 0.5, 0.0, t, bounds.size.height);
        self.secondaryContainer.frame = CGRectMake(splitX + t * 0.5, 0.0, bounds.size.width - splitX - t * 0.5, bounds.size.height);
        grip.frame = CGRectMake((t - 4.0) * 0.5, (bounds.size.height - 44.0) * 0.5, 4.0, 44.0);
        closeBtn.frame = CGRectMake((t - 16.0) * 0.5, 16.0, 16.0, 16.0);
    } else {
        CGFloat splitY = floor(bounds.size.height * ratio);
        self.dividerView.frame = CGRectMake(0.0, splitY - t * 0.5, bounds.size.width, t);
        self.secondaryContainer.frame = CGRectMake(0.0, splitY + t * 0.5, bounds.size.width, bounds.size.height - splitY - t * 0.5);
        grip.frame = CGRectMake((bounds.size.width - 44.0) * 0.5, (t - 4.0) * 0.5, 44.0, 4.0);
        closeBtn.frame = CGRectMake(bounds.size.width - 28.0, (t - 16.0) * 0.5, 16.0, 16.0);
    }

    if (self.secondarySceneVC) {
        self.secondarySceneVC.view.frame = self.secondaryContainer.bounds;
    }
}

- (void)handleDividerPan:(UIPanGestureRecognizer *)pan {
    if (!self.splitWindow) {
        return;
    }
    CGRect bounds = self.splitWindow.bounds;
    BOOL isLandscape = bounds.size.width > bounds.size.height;
    CGPoint loc = [pan locationInView:self.splitWindow];

    if (pan.state == UIGestureRecognizerStateChanged || pan.state == UIGestureRecognizerStateEnded) {
        CGFloat newRatio = isLandscape ? (loc.x / bounds.size.width) : (loc.y / bounds.size.height);
        self.splitRatio = MAX(kLSMinSplitRatio, MIN(kLSMaxSplitRatio, newRatio));
        [self layoutSplitViews];
    }
}

- (void)cycleSplitRatio {
    if (fabs(self.splitRatio - 0.50) < 0.05) {
        self.splitRatio = 0.35;
    } else if (fabs(self.splitRatio - 0.35) < 0.05) {
        self.splitRatio = 0.65;
    } else {
        self.splitRatio = 0.50;
    }
    [UIView animateWithDuration:0.18 animations:^{
        [self layoutSplitViews];
    }];
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.availableApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"LSAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
        cell.backgroundColor = [UIColor clearColor];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];
        UIView *selected = [[UIView alloc] init];
        selected.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        cell.selectedBackgroundView = selected;
    }
    LSAppEntry *entry = self.availableApps[indexPath.row];
    cell.textLabel.text = entry.displayName;
    cell.detailTextLabel.text = entry.bundleID;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    LSAppEntry *entry = self.availableApps[indexPath.row];
    [self openSecondaryAppWithBundleID:entry.bundleID];
}

@end
