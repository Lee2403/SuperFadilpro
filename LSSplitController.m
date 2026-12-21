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

@property (nonatomic, strong) LSSplitPassthroughWindow *pillWindow;
@property (nonatomic, strong) UIView *edgeDockView;
@property (nonatomic, strong) UIButton *edgePillButton;
@property (nonatomic, strong) UIButton *micButton;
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
            if (self.isSplitActive && [self.secondaryBundleID isEqualToString:bundleID]) {
                [self closeSplitMode];
            }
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

#pragma mark - Main Screen Window Setup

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
        [self buildEdgePillWindow];
        [[LSSpeedBubbleController sharedInstance] setupOnMainDisplay];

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

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleOrientationChange)
                                                     name:UIDeviceOrientationDidChangeNotification
                                                   object:nil];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleLowMemoryWarning)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
    });
}

- (void)buildEdgePillWindow {
    if (self.pillWindow) {
        return;
    }
    CGRect bounds = [UIScreen mainScreen].bounds;
    UIWindowScene *mainScene = [self mainBuiltInWindowScene];
    if (mainScene) {
        self.pillWindow = [[LSSplitPassthroughWindow alloc] initWithWindowScene:mainScene];
    } else {
        self.pillWindow = [[LSSplitPassthroughWindow alloc] initWithFrame:bounds];
    }
    self.pillWindow.frame = bounds;
    self.pillWindow.backgroundColor = [UIColor clearColor];
    self.pillWindow.windowLevel = UIWindowLevelStatusBar + 50;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    self.pillWindow.rootViewController = rootVC;

    // Compact right-edge dock holding Split button + Push-to-Talk Mic button.
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(bounds.size.width - 28.0, bounds.size.height * 0.40, 28.0, 92.0)];
    dock.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.68];
    dock.layer.cornerRadius = 14.0;
    dock.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;
    dock.alpha = 0.62;

    UIButton *splitBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    splitBtn.frame = CGRectMake(2.0, 6.0, 24.0, 38.0);
    [splitBtn setTitle:@"⊞" forState:UIControlStateNormal];
    [splitBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    splitBtn.titleLabel.font = [UIFont boldSystemFontOfSize:14.0];
    splitBtn.accessibilityLabel = @"LiteSplitCB Toggle";
    [splitBtn addTarget:self action:@selector(toggleSplitMode) forControlEvents:UIControlEventTouchUpInside];
    [dock addSubview:splitBtn];

    UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(5.0, 46.0, 18.0, 1.0)];
    sep.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    [dock addSubview:sep];

    UIButton *micBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    micBtn.frame = CGRectMake(2.0, 50.0, 24.0, 34.0);
    micBtn.layer.cornerRadius = 10.0;
    micBtn.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.86];
    [micBtn setTitle:@"🎙" forState:UIControlStateNormal];
    micBtn.titleLabel.font = [UIFont systemFontOfSize:12.0];
    micBtn.accessibilityLabel = @"LiteSplitCB Voice";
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
    self.edgeDockView.alpha = 0.95;
    [[LSVoiceCommandManager sharedInstance] toggleListening];
}

- (void)showToastMessage:(NSString *)message {
    if (!self.pillWindow || message.length == 0) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        CGRect bounds = [UIScreen mainScreen].bounds;
        if (!self.toastLabel) {
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
            lbl.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.90];
            lbl.textColor = [UIColor whiteColor];
            lbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.layer.cornerRadius = 14.0;
            lbl.layer.masksToBounds = YES;
            [self.pillWindow.rootViewController.view addSubview:lbl];
            self.toastLabel = lbl;
        }
        self.toastLabel.text = message;
        CGFloat maxW = bounds.size.width - 64.0;
        CGSize fit = [self.toastLabel sizeThatFits:CGSizeMake(maxW, 34.0)];
        CGFloat w = MIN(maxW, fit.width + 26.0);
        self.toastLabel.frame = CGRectMake((bounds.size.width - w) * 0.5, 42.0, w, 30.0);
        self.toastLabel.alpha = 1.0;

        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideToast) object:nil];
        [self performSelector:@selector(hideToast) withObject:nil afterDelay:2.2];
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
    CGRect bounds = [UIScreen mainScreen].bounds;
    CGPoint translation = [pan translationInView:self.pillWindow];
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.edgeDockView.alpha = 0.92;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat newY = self.edgeDockView.center.y + translation.y;
        CGFloat minY = 96.0;
        CGFloat maxY = bounds.size.height - 96.0;
        newY = MAX(minY, MIN(maxY, newY));
        self.edgeDockView.center = CGPointMake(bounds.size.width - 14.0, newY);
        [pan setTranslation:CGPointZero inView:self.pillWindow];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [UIView animateWithDuration:0.25 animations:^{
            self.edgeDockView.alpha = 0.62;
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
    if (self.splitWindow) {
        return;
    }
    CGRect bounds = [UIScreen mainScreen].bounds;
    UIWindowScene *mainScene = [self mainBuiltInWindowScene];
    if (mainScene) {
        self.splitWindow = [[LSSplitPassthroughWindow alloc] initWithWindowScene:mainScene];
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

    CGRect bounds = [UIScreen mainScreen].bounds;
    UIView *overlay = [[UIView alloc] initWithFrame:bounds];
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];

    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissPickerOnly)];
    dismissTap.cancelsTouchesInView = NO;
    UIView *backdrop = [[UIView alloc] initWithFrame:bounds];
    [backdrop addGestureRecognizer:dismissTap];
    [overlay addSubview:backdrop];

    CGFloat cardW = MIN(bounds.size.width - 36.0, 320.0);
    CGFloat cardH = MIN(bounds.size.height * 0.62, 420.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((bounds.size.width - cardW) * 0.5,
                                                            (bounds.size.height - cardH) * 0.5,
                                                            cardW,
                                                            cardH)];
    card.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1.0];
    card.layer.cornerRadius = 16.0;
    card.clipsToBounds = YES;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 12.0, cardW - 108.0, 28.0)];
    title.text = @"Chọn app chia đôi";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:16.0];
    [card addSubview:title];

    UIButton *speedToggleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    speedToggleBtn.frame = CGRectMake(cardW - 88.0, 8.0, 44.0, 36.0);
    [speedToggleBtn setTitle:@"km/h" forState:UIControlStateNormal];
    [speedToggleBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
    speedToggleBtn.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    [speedToggleBtn addTarget:self action:@selector(toggleSpeedBubbleFromPicker) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:speedToggleBtn];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(cardW - 44.0, 8.0, 36.0, 36.0);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    [closeBtn addTarget:self action:@selector(closeSplitMode) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:closeBtn];

    UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0.0, 48.0, cardW, cardH - 48.0) style:UITableViewStylePlain];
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

#pragma mark - App Discovery (SpringBoard)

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
                if (LSIsExcludedBundleID(bundleID)) {
                    continue;
                }
                if ([self isBundleIDOnExternalDisplay:bundleID]) {
                    continue;
                }
                if (!name || name.length == 0) {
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
    [entries sortUsingComparator:^NSComparisonResult(LSAppEntry *a, LSAppEntry *b) {
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];
    self.availableApps = entries;
}

#pragma mark - Secondary App Scene Hosting (Main Display Only)

- (void)openSecondaryAppWithBundleID:(NSString *)bundleID {
    if (!bundleID || LSIsExcludedBundleID(bundleID)) {
        [self dismissPickerOnly];
        return;
    }
    if ([self isBundleIDOnExternalDisplay:bundleID]) {
        [self dismissPickerOnly];
        [self showToastMessage:@"App đang chạy trên CarBridge"];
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
    grip.backgroundColor = [UIColor colorWithWhite:0.75 alpha:0.85];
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
        fallback.text = [NSString stringWithFormat:@"Không thể gắn scene trực tiếp cho\n%@\n(Mở ứng dụng một lần rồi thử lại)", bundleID];
        [container addSubview:fallback];
    }

    [self layoutSplitViews];
}

- (BOOL)mountLiveSceneForBundleID:(NSString *)bundleID inContainer:(UIView *)container {
    Class appControllerCls = NSClassFromString(@"SBApplicationController");
    Class sceneManagerCls = NSClassFromString(@"SBSceneManagerCoordinator");
    if (!appControllerCls || !sceneManagerCls) {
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
            UIViewController *appVC = ((id (*)(id, SEL, id, id))objc_msgSend)([appVCCls alloc], initSel, @"com.litesplit.cb.secondary", entity);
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
        CGRect bounds = [UIScreen mainScreen].bounds;
        if (self.pillWindow) {
            self.pillWindow.frame = bounds;
            if (self.edgeDockView) {
                CGFloat clampedY = MIN(MAX(96.0, self.edgeDockView.center.y), bounds.size.height - 96.0);
                self.edgeDockView.center = CGPointMake(bounds.size.width - 14.0, clampedY);
            }
        }
        if (self.splitWindow) {
            self.splitWindow.frame = bounds;
        }
        if (self.isSplitActive) {
            [self layoutSplitViews];
        }
        [[LSSpeedBubbleController sharedInstance] handleOrientationChange];
    });
}

- (void)layoutSplitViews {
    if (!self.secondaryContainer || !self.dividerView) {
        return;
    }
    CGRect bounds = [UIScreen mainScreen].bounds;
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
    CGRect bounds = [UIScreen mainScreen].bounds;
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
