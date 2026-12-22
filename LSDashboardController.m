#import "LSDashboardController.h"
#import "LSSettings.h"
#import "LSSpeedBubbleController.h"
#import "LSVoiceCommandManager.h"
#import <objc/runtime.h>
#import <objc/message.h>

@interface LSDashPassthroughWindow : UIWindow
@end

@implementation LSDashPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}
@end

@interface LSAppGridItem : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong, nullable) UIImage *iconImage;
@end

@implementation LSAppGridItem
@end

@interface LSAppGridCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@end

@implementation LSAppGridCell
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        CGFloat iconSize = 54.0;
        _iconView = [[UIImageView alloc] initWithFrame:CGRectMake((frame.size.width - iconSize) * 0.5, 4.0, iconSize, iconSize)];
        _iconView.layer.cornerRadius = 13.0;
        _iconView.layer.masksToBounds = YES;
        _iconView.backgroundColor = [UIColor colorWithRed:0.18 green:0.20 blue:0.24 alpha:1.0];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        [self.contentView addSubview:_iconView];

        _badgeLabel = [[UILabel alloc] initWithFrame:_iconView.bounds];
        _badgeLabel.textColor = [UIColor whiteColor];
        _badgeLabel.font = [UIFont boldSystemFontOfSize:20.0];
        _badgeLabel.textAlignment = NSTextAlignmentCenter;
        [_iconView addSubview:_badgeLabel];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(2.0, iconSize + 8.0, frame.size.width - 4.0, 28.0)];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 2;
        [self.contentView addSubview:_titleLabel];
    }
    return self;
}
@end

@interface LSPaneState : NSObject
@property (nonatomic, assign) LSPaneSlot slot;
@property (nonatomic, copy, nullable) NSString *bundleID;
@property (nonatomic, copy, nullable) NSString *appName;
@property (nonatomic, strong) UIView *containerView;
@property (nonatomic, strong) UIView *emptyPlaceholder;
@property (nonatomic, strong) UIView *contentHostView;
@property (nonatomic, strong) UIView *chipBar;
@property (nonatomic, strong) UIButton *chipTitleBtn;
@property (nonatomic, strong, nullable) UIViewController *sceneVC;
@property (nonatomic, strong, nullable) id sceneHandle;
@end

@implementation LSPaneState
@end

@interface LSDashboardController () <UICollectionViewDataSource, UICollectionViewDelegate>

@property (nonatomic, assign, readwrite, getter=isDashboardVisible) BOOL dashboardVisible;
@property (nonatomic, assign) NSInteger fullscreenSlot; // -1 = none (split), 0 = left, 1 = right
@property (nonatomic, strong) NSMutableSet<NSString *> *externalBundleIDs;

@property (nonatomic, weak, nullable) UIWindowScene *activeScene;
@property (nonatomic, strong, nullable) LSDashPassthroughWindow *dockWindow;
@property (nonatomic, strong, nullable) UIView *edgeDockView;
@property (nonatomic, strong, nullable) UIButton *micButton;
@property (nonatomic, strong, nullable) UILabel *toastLabel;

@property (nonatomic, strong, nullable) LSDashPassthroughWindow *dashWindow;
@property (nonatomic, strong, nullable) UIView *dashBackdrop;
@property (nonatomic, strong) LSPaneState *leftPane;
@property (nonatomic, strong) LSPaneState *rightPane;
@property (nonatomic, strong, nullable) UIView *dividerView;

@property (nonatomic, strong, nullable) UIView *gridOverlay;
@property (nonatomic, strong, nullable) UICollectionView *gridView;
@property (nonatomic, assign) LSPaneSlot pickingSlot;
@property (nonatomic, copy) NSArray<LSAppGridItem *> *gridApps;

@property (nonatomic, strong, nullable) NSTimer *autoStartTimer;
@property (nonatomic, strong, nullable) NSTimer *disconnectCloseTimer;
@property (nonatomic, assign) BOOL initialized;

@end

@implementation LSDashboardController

+ (instancetype)sharedInstance {
    static LSDashboardController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LSDashboardController alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        CGFloat savedRatio = [[NSUserDefaults standardUserDefaults] floatForKey:kLSSplitRatioKey];
        _splitRatio = (savedRatio >= kLSMinSplitRatio && savedRatio <= kLSMaxSplitRatio) ? savedRatio : kLSDefaultSplitRatio;
        _fullscreenSlot = -1;
        _externalBundleIDs = [NSMutableSet set];
        _gridApps = @[];
    }
    return self;
}

#pragma mark - Passive CarBridge Scene Tracking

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

#pragma mark - Scene Resolution & Lifecycle

- (UIWindowScene *)resolveTargetScene {
    if (LSIsCarPlayProcess()) {
        return LSCarPlayExternalWindowScene() ?: LSPreferredCarPlayOrMainScene();
    }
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
                    : [UIColor colorWithWhite:0.15 alpha:0.88];
                if (statusMessage.length > 0) {
                    [strongSelf showToastMessage:statusMessage];
                }
            };

            NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
            [nc addObserver:self selector:@selector(handleOrientationChange) name:UIDeviceOrientationDidChangeNotification object:nil];
            [nc addObserver:self selector:@selector(handleLowMemoryWarning) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
            [nc addObserver:self selector:@selector(refreshDisplayBinding) name:UIScreenDidConnectNotification object:nil];
            [nc addObserver:self selector:@selector(handleScreenDisconnect) name:UIScreenDidDisconnectNotification object:nil];
            [nc addObserver:self selector:@selector(refreshDisplayBinding) name:UISceneDidActivateNotification object:nil];
        }
        [self refreshDisplayBinding];
    });
}

- (void)handleScreenDisconnect {
    // 10s grace delay like DuoDash so brief wireless CarPlay drops don't wipe panes.
    [self.disconnectCloseTimer invalidate];
    self.disconnectCloseTimer = [NSTimer scheduledTimerWithTimeInterval:10.0
                                                                 target:self
                                                               selector:@selector(closeOnDisconnectConfirmed)
                                                               userInfo:nil
                                                                repeats:NO];
}

- (void)closeOnDisconnectConfirmed {
    if (!LSCarPlayExternalWindowScene() && self.isDashboardVisible) {
        [self hideDashboard];
        [self releasePaneScene:self.leftPane];
        [self releasePaneScene:self.rightPane];
    }
    [self refreshDisplayBinding];
}

- (void)refreshDisplayBinding {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.disconnectCloseTimer invalidate];
        self.disconnectCloseTimer = nil;

        UIWindowScene *target = [self resolveTargetScene];
        if (!target) {
            return;
        }
        if (LSIsCarPlayProcess() && target.screen == [UIScreen mainScreen]) {
            return;
        }

        BOOL isCar = (target.screen != [UIScreen mainScreen]);
        if (self.activeScene != target || !self.dockWindow) {
            [self teardownDockWindow];
            self.activeScene = target;
            [self buildDockWindowOnScene:target];

            if (isCar) {
                // Auto-start DuoDash-lite dashboard 2.5s after CarPlay connects.
                [self.autoStartTimer invalidate];
                self.autoStartTimer = [NSTimer scheduledTimerWithTimeInterval:2.5
                                                                       target:self
                                                                     selector:@selector(autoStartIfCarPlay)
                                                                     userInfo:nil
                                                                      repeats:NO];
            }
        } else {
            self.dockWindow.frame = LSBoundsForWindowScene(target);
        }

        [[LSSpeedBubbleController sharedInstance] rebindToTargetScene:target];
        [[LSSpeedBubbleController sharedInstance] setupOnTargetDisplay];
    });
}

- (void)autoStartIfCarPlay {
    if (self.activeScene && self.activeScene.screen != [UIScreen mainScreen] && !self.isDashboardVisible) {
        [self showDashboard];
    }
}

#pragma mark - Compact Edge Dock (⊞ + 🎙)

- (void)teardownDockWindow {
    if (self.dockWindow) {
        self.dockWindow.hidden = YES;
        self.dockWindow = nil;
        self.edgeDockView = nil;
        self.micButton = nil;
        self.toastLabel = nil;
    }
}

- (void)buildDockWindowOnScene:(UIWindowScene *)scene {
    CGRect bounds = LSBoundsForWindowScene(scene);
    BOOL isCar = (scene.screen != [UIScreen mainScreen]);

    self.dockWindow = [[LSDashPassthroughWindow alloc] initWithWindowScene:scene];
    self.dockWindow.frame = bounds;
    self.dockWindow.backgroundColor = [UIColor clearColor];
    self.dockWindow.windowLevel = UIWindowLevelStatusBar + 55;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    self.dockWindow.rootViewController = rootVC;

    CGFloat dockW = isCar ? 40.0 : 30.0;
    CGFloat dockH = isCar ? 108.0 : 92.0;
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(bounds.size.width - dockW, (bounds.size.height - dockH) * 0.5, dockW, dockH)];
    dock.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.84];
    dock.layer.cornerRadius = 15.0;
    dock.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner;

    UIButton *dashBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    dashBtn.frame = CGRectMake(3.0, 6.0, dockW - 6.0, (dockH - 18.0) * 0.5);
    [dashBtn setTitle:@"⊞" forState:UIControlStateNormal];
    [dashBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    dashBtn.titleLabel.font = [UIFont boldSystemFontOfSize:(isCar ? 19.0 : 15.0)];
    [dashBtn addTarget:self action:@selector(toggleDashboard) forControlEvents:UIControlEventTouchUpInside];
    [dock addSubview:dashBtn];

    UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(6.0, dockH * 0.5, dockW - 12.0, 1.0)];
    sep.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    [dock addSubview:sep];

    UIButton *micBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    micBtn.frame = CGRectMake(3.0, dockH * 0.5 + 4.0, dockW - 6.0, (dockH - 18.0) * 0.5);
    micBtn.layer.cornerRadius = 10.0;
    micBtn.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.88];
    [micBtn setTitle:@"🎙" forState:UIControlStateNormal];
    micBtn.titleLabel.font = [UIFont systemFontOfSize:(isCar ? 15.0 : 12.0)];
    [micBtn addTarget:self action:@selector(handleMicTap) forControlEvents:UIControlEventTouchUpInside];
    [dock addSubview:micBtn];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockPan:)];
    [dock addGestureRecognizer:pan];

    [rootVC.view addSubview:dock];
    self.edgeDockView = dock;
    self.micButton = micBtn;
    self.dockWindow.hidden = NO;
}

- (void)handleMicTap {
    [[LSVoiceCommandManager sharedInstance] toggleListening];
}

- (void)handleDockPan:(UIPanGestureRecognizer *)pan {
    if (!self.edgeDockView || !self.dockWindow) {
        return;
    }
    CGRect bounds = self.dockWindow.bounds;
    CGPoint t = [pan translationInView:self.dockWindow];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGFloat halfH = self.edgeDockView.bounds.size.height * 0.5;
        CGFloat halfW = self.edgeDockView.bounds.size.width * 0.5;
        CGFloat ny = MAX(halfH + 14.0, MIN(bounds.size.height - halfH - 14.0, self.edgeDockView.center.y + t.y));
        self.edgeDockView.center = CGPointMake(bounds.size.width - halfW, ny);
        [pan setTranslation:CGPointZero inView:self.dockWindow];
    }
}

- (void)showToastMessage:(NSString *)message {
    if (!self.dockWindow || message.length == 0) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        CGRect bounds = self.dockWindow.bounds;
        if (!self.toastLabel) {
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectZero];
            lbl.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.94];
            lbl.textColor = [UIColor whiteColor];
            lbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.layer.cornerRadius = 14.0;
            lbl.layer.masksToBounds = YES;
            [self.dockWindow.rootViewController.view addSubview:lbl];
            self.toastLabel = lbl;
        }
        self.toastLabel.text = message;
        CGFloat maxW = bounds.size.width - 90.0;
        CGSize fit = [self.toastLabel sizeThatFits:CGSizeMake(maxW, 34.0)];
        CGFloat w = MIN(maxW, fit.width + 28.0);
        self.toastLabel.frame = CGRectMake((bounds.size.width - w) * 0.5, 14.0, w, 30.0);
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

#pragma mark - 2-Pane DuoDash-Lite Dashboard

- (void)toggleDashboard {
    if (self.isDashboardVisible) {
        [self hideDashboard];
    } else {
        [self showDashboard];
    }
}

- (void)showDashboard {
    UIWindowScene *target = self.activeScene ?: [self resolveTargetScene];
    if (!target) {
        return;
    }
    if (!self.dashWindow || self.dashWindow.windowScene != target) {
        [self buildDashboardWindowOnScene:target];
    }
    self.dashboardVisible = YES;
    self.dashWindow.hidden = NO;
    [self layoutDashboard];
}

- (void)hideDashboard {
    [self dismissAppGrid];
    self.dashboardVisible = NO;
    self.fullscreenSlot = -1;
    if (self.dashWindow) {
        self.dashWindow.hidden = YES;
    }
}

- (void)buildDashboardWindowOnScene:(UIWindowScene *)scene {
    if (self.dashWindow) {
        self.dashWindow.hidden = YES;
        self.dashWindow = nil;
    }
    CGRect bounds = LSBoundsForWindowScene(scene);
    self.dashWindow = [[LSDashPassthroughWindow alloc] initWithWindowScene:scene];
    self.dashWindow.frame = bounds;
    self.dashWindow.backgroundColor = [UIColor clearColor];
    self.dashWindow.windowLevel = UIWindowLevelNormal + 20;

    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.backgroundColor = [UIColor clearColor];
    self.dashWindow.rootViewController = rootVC;

    UIView *bg = [[UIView alloc] initWithFrame:bounds];
    bg.backgroundColor = [UIColor colorWithRed:0.05 green:0.05 blue:0.07 alpha:0.96];
    bg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [rootVC.view addSubview:bg];
    self.dashBackdrop = bg;

    self.leftPane = [self createPaneStateForSlot:LSPaneSlotLeft];
    self.rightPane = [self createPaneStateForSlot:LSPaneSlotRight];
    [bg addSubview:self.leftPane.containerView];
    [bg addSubview:self.rightPane.containerView];

    UIView *divider = [[UIView alloc] initWithFrame:CGRectZero];
    divider.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.12 alpha:1.0];
    UIView *grip = [[UIView alloc] initWithFrame:CGRectZero];
    grip.tag = 2001;
    grip.backgroundColor = [UIColor colorWithWhite:0.68 alpha:0.90];
    grip.layer.cornerRadius = 2.0;
    [divider addSubview:grip];

    UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDividerPan:)];
    [divider addGestureRecognizer:drag];

    UITapGestureRecognizer *dtap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cycleSplitRatio)];
    dtap.numberOfTapsRequired = 2;
    [divider addGestureRecognizer:dtap];

    [bg addSubview:divider];
    self.dividerView = divider;
}

- (LSPaneState *)createPaneStateForSlot:(LSPaneSlot)slot {
    LSPaneState *pane = [[LSPaneState alloc] init];
    pane.slot = slot;

    UIView *container = [[UIView alloc] initWithFrame:CGRectZero];
    container.backgroundColor = [UIColor colorWithRed:0.09 green:0.09 blue:0.11 alpha:1.0];
    container.layer.cornerRadius = 12.0;
    container.clipsToBounds = YES;
    container.layer.borderWidth = 1.0;
    container.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;
    pane.containerView = container;

    UIView *host = [[UIView alloc] initWithFrame:container.bounds];
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [container addSubview:host];
    pane.contentHostView = host;

    // Empty pane prompt (DuoDash style: tap anywhere to open app grid).
    UIView *empty = [[UIView alloc] initWithFrame:container.bounds];
    empty.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    addBtn.tag = 3000 + slot;
    addBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                              UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    addBtn.frame = CGRectMake(-90.0, -44.0, 180.0, 88.0);
    [addBtn setTitle:(slot == LSPaneSlotLeft ? @"＋\nChọn ứng dụng trái" : @"＋\nChọn ứng dụng phải") forState:UIControlStateNormal];
    addBtn.titleLabel.numberOfLines = 2;
    addBtn.titleLabel.textAlignment = NSTextAlignmentCenter;
    addBtn.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    [addBtn setTitleColor:[UIColor colorWithWhite:0.86 alpha:1.0] forState:UIControlStateNormal];
    addBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
    addBtn.layer.cornerRadius = 16.0;
    [addBtn addTarget:self action:@selector(handleEmptyPaneTap:) forControlEvents:UIControlEventTouchUpInside];
    [empty addSubview:addBtn];
    [container addSubview:empty];
    pane.emptyPlaceholder = empty;

    // Floating DuoDash pane chip bar (App Name / Swap / Fullscreen / Close).
    UIView *chip = [[UIView alloc] initWithFrame:CGRectMake(0.0, 8.0, 210.0, 30.0)];
    chip.backgroundColor = [UIColor colorWithRed:0.12 green:0.12 blue:0.14 alpha:0.90];
    chip.layer.cornerRadius = 15.0;
    chip.layer.borderWidth = 0.8;
    chip.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;

    UIButton *titleBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    titleBtn.frame = CGRectMake(8.0, 0.0, 108.0, 30.0);
    titleBtn.tag = 3100 + slot;
    [titleBtn setTitle:(slot == LSPaneSlotLeft ? @"Trái ▾" : @"Phải ▾") forState:UIControlStateNormal];
    [titleBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    titleBtn.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    titleBtn.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [titleBtn addTarget:self action:@selector(handleChipSwitchTap:) forControlEvents:UIControlEventTouchUpInside];
    [chip addSubview:titleBtn];
    pane.chipTitleBtn = titleBtn;

    UIButton *swapBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    swapBtn.frame = CGRectMake(118.0, 0.0, 28.0, 30.0);
    [swapBtn setTitle:@"⇄" forState:UIControlStateNormal];
    [swapBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    swapBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [swapBtn addTarget:self action:@selector(swapPanes) forControlEvents:UIControlEventTouchUpInside];
    [chip addSubview:swapBtn];

    UIButton *fullBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    fullBtn.frame = CGRectMake(148.0, 0.0, 28.0, 30.0);
    fullBtn.tag = 3200 + slot;
    [fullBtn setTitle:@"⤢" forState:UIControlStateNormal];
    [fullBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    fullBtn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [fullBtn addTarget:self action:@selector(handleChipFullscreenTap:) forControlEvents:UIControlEventTouchUpInside];
    [chip addSubview:fullBtn];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    closeBtn.frame = CGRectMake(178.0, 0.0, 28.0, 30.0);
    closeBtn.tag = 3300 + slot;
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor colorWithRed:1.0 green:0.42 blue:0.40 alpha:1.0] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    [closeBtn addTarget:self action:@selector(handleChipCloseTap:) forControlEvents:UIControlEventTouchUpInside];
    [chip addSubview:closeBtn];

    [container addSubview:chip];
    pane.chipBar = chip;
    return pane;
}

- (void)layoutDashboard {
    if (!self.dashWindow || !self.leftPane || !self.rightPane) {
        return;
    }
    CGRect bounds = self.dashWindow.bounds;
    BOOL isLandscape = bounds.size.width > bounds.size.height;
    CGFloat pad = 6.0;
    CGFloat t = kLSDividerThickness;
    CGFloat ratio = MAX(kLSMinSplitRatio, MIN(kLSMaxSplitRatio, self.splitRatio));

    UIView *grip = [self.dividerView viewWithTag:2001];

    if (self.fullscreenSlot == LSPaneSlotLeft) {
        self.leftPane.containerView.frame = CGRectInset(bounds, pad, pad);
        self.leftPane.containerView.hidden = NO;
        self.rightPane.containerView.hidden = YES;
        self.dividerView.hidden = YES;
    } else if (self.fullscreenSlot == LSPaneSlotRight) {
        self.rightPane.containerView.frame = CGRectInset(bounds, pad, pad);
        self.rightPane.containerView.hidden = NO;
        self.leftPane.containerView.hidden = YES;
        self.dividerView.hidden = YES;
    } else {
        self.leftPane.containerView.hidden = NO;
        self.rightPane.containerView.hidden = NO;
        self.dividerView.hidden = NO;

        if (isLandscape) {
            CGFloat splitX = floor(bounds.size.width * ratio);
            self.leftPane.containerView.frame = CGRectMake(pad, pad, splitX - pad - t * 0.5, bounds.size.height - pad * 2.0);
            self.dividerView.frame = CGRectMake(splitX - t * 0.5, 0.0, t, bounds.size.height);
            self.rightPane.containerView.frame = CGRectMake(splitX + t * 0.5, pad, bounds.size.width - splitX - t * 0.5 - pad, bounds.size.height - pad * 2.0);
            grip.frame = CGRectMake((t - 4.0) * 0.5, (bounds.size.height - 46.0) * 0.5, 4.0, 46.0);
        } else {
            CGFloat splitY = floor(bounds.size.height * ratio);
            self.leftPane.containerView.frame = CGRectMake(pad, pad, bounds.size.width - pad * 2.0, splitY - pad - t * 0.5);
            self.dividerView.frame = CGRectMake(0.0, splitY - t * 0.5, bounds.size.width, t);
            self.rightPane.containerView.frame = CGRectMake(pad, splitY + t * 0.5, bounds.size.width - pad * 2.0, bounds.size.height - splitY - t * 0.5 - pad);
            grip.frame = CGRectMake((bounds.size.width - 46.0) * 0.5, (t - 4.0) * 0.5, 46.0, 4.0);
        }
    }

    for (LSPaneState *p in @[ self.leftPane, self.rightPane ]) {
        CGFloat pw = p.containerView.bounds.size.width;
        CGFloat chipW = MIN(210.0, MAX(150.0, pw - 16.0));
        p.chipBar.frame = CGRectMake((pw - chipW) * 0.5, 8.0, chipW, 30.0);
        UIButton *addBtn = [p.emptyPlaceholder viewWithTag:3000 + p.slot];
        addBtn.center = CGPointMake(p.emptyPlaceholder.bounds.size.width * 0.5, p.emptyPlaceholder.bounds.size.height * 0.5);
        if (p.sceneVC) {
            p.sceneVC.view.frame = p.contentHostView.bounds;
        }
    }
}

#pragma mark - Pane Actions

- (LSPaneState *)paneForSlot:(LSPaneSlot)slot {
    return (slot == LSPaneSlotLeft) ? self.leftPane : self.rightPane;
}

- (void)handleEmptyPaneTap:(UIButton *)btn {
    [self showAppGridForSlot:(LSPaneSlot)(btn.tag - 3000)];
}

- (void)handleChipSwitchTap:(UIButton *)btn {
    [self showAppGridForSlot:(LSPaneSlot)(btn.tag - 3100)];
}

- (void)handleChipFullscreenTap:(UIButton *)btn {
    [self toggleFullscreenForSlot:(LSPaneSlot)(btn.tag - 3200)];
}

- (void)handleChipCloseTap:(UIButton *)btn {
    LSPaneSlot slot = (LSPaneSlot)(btn.tag - 3300);
    [self closePaneForSlot:slot];
    if (!self.leftPane.bundleID && !self.rightPane.bundleID) {
        [self hideDashboard];
    }
}

- (void)closePaneForSlot:(LSPaneSlot)slot {
    LSPaneState *pane = [self paneForSlot:slot];
    [self releasePaneScene:pane];
    pane.bundleID = nil;
    pane.appName = nil;
    pane.emptyPlaceholder.hidden = NO;
    [pane.chipTitleBtn setTitle:(slot == LSPaneSlotLeft ? @"Trái ▾" : @"Phải ▾") forState:UIControlStateNormal];
    if (self.fullscreenSlot == slot) {
        self.fullscreenSlot = -1;
        [self layoutDashboard];
    }
}

- (void)releasePaneScene:(LSPaneState *)pane {
    if (!pane) {
        return;
    }
    if (pane.sceneVC) {
        [pane.sceneVC.view removeFromSuperview];
        if ([pane.sceneVC respondsToSelector:NSSelectorFromString(@"invalidate")]) {
            ((void (*)(id, SEL))objc_msgSend)(pane.sceneVC, NSSelectorFromString(@"invalidate"));
        }
        pane.sceneVC = nil;
    }
    pane.sceneHandle = nil;
    for (UIView *sub in pane.contentHostView.subviews) {
        [sub removeFromSuperview];
    }
}

- (void)swapPanes {
    if (!self.leftPane || !self.rightPane) {
        return;
    }
    NSString *leftBID = self.leftPane.bundleID;
    NSString *rightBID = self.rightPane.bundleID;
    [self releasePaneScene:self.leftPane];
    [self releasePaneScene:self.rightPane];
    if (rightBID) {
        [self openAppWithBundleID:rightBID inSlot:LSPaneSlotLeft];
    } else {
        [self closePaneForSlot:LSPaneSlotLeft];
    }
    if (leftBID) {
        [self openAppWithBundleID:leftBID inSlot:LSPaneSlotRight];
    } else {
        [self closePaneForSlot:LSPaneSlotRight];
    }
    [self showToastMessage:@"Đã hoán đổi Trái ⇄ Phải"];
}

- (void)toggleFullscreenForSlot:(LSPaneSlot)slot {
    if (self.fullscreenSlot == slot) {
        self.fullscreenSlot = -1;
    } else {
        self.fullscreenSlot = slot;
    }
    [UIView animateWithDuration:0.18 animations:^{
        [self layoutDashboard];
    }];
}

- (void)cycleSplitRatio {
    if (fabs(self.splitRatio - 0.50) < 0.04) {
        self.splitRatio = 0.60;
    } else if (fabs(self.splitRatio - 0.60) < 0.04) {
        self.splitRatio = 0.40;
    } else {
        self.splitRatio = 0.50;
    }
    [[NSUserDefaults standardUserDefaults] setFloat:(float)self.splitRatio forKey:kLSSplitRatioKey];
    [UIView animateWithDuration:0.18 animations:^{
        [self layoutDashboard];
    }];
}

- (void)handleDividerPan:(UIPanGestureRecognizer *)pan {
    if (!self.dashWindow) {
        return;
    }
    CGRect bounds = self.dashWindow.bounds;
    BOOL isLandscape = bounds.size.width > bounds.size.height;
    CGPoint loc = [pan locationInView:self.dashWindow];
    if (pan.state == UIGestureRecognizerStateChanged || pan.state == UIGestureRecognizerStateEnded) {
        CGFloat newRatio = isLandscape ? (loc.x / bounds.size.width) : (loc.y / bounds.size.height);
        self.splitRatio = MAX(kLSMinSplitRatio, MIN(kLSMaxSplitRatio, newRatio));
        [self layoutDashboard];
        if (pan.state == UIGestureRecognizerStateEnded) {
            [[NSUserDefaults standardUserDefaults] setFloat:(float)self.splitRatio forKey:kLSSplitRatioKey];
        }
    }
}

#pragma mark - Open App in Pane (Scene Hosting + Fallback Launch)

- (void)openAppWithBundleID:(NSString *)bundleID inSlot:(LSPaneSlot)slot {
    if (!bundleID || LSIsExcludedBundleID(bundleID)) {
        return;
    }
    if (!self.isDashboardVisible) {
        [self showDashboard];
    }
    [self dismissAppGrid];

    LSPaneState *pane = [self paneForSlot:slot];
    LSPaneState *other = [self paneForSlot:(slot == LSPaneSlotLeft ? LSPaneSlotRight : LSPaneSlotLeft)];
    if ([other.bundleID isEqualToString:bundleID]) {
        [self showToastMessage:@"App này đang mở ở khung kia"];
        return;
    }

    // Close previous app scene in this pane to keep RAM low on iPhone 6s.
    [self releasePaneScene:pane];
    pane.bundleID = bundleID;
    pane.emptyPlaceholder.hidden = YES;

    NSString *displayName = [self displayNameForBundleID:bundleID];
    pane.appName = displayName;
    [pane.chipTitleBtn setTitle:[NSString stringWithFormat:@"%@ ▾", displayName] forState:UIControlStateNormal];

    BOOL hosted = [self mountLiveSceneForBundleID:bundleID inPane:pane];
    if (!hosted) {
        UILabel *info = [[UILabel alloc] initWithFrame:CGRectInset(pane.contentHostView.bounds, 18.0, 48.0)];
        info.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        info.textColor = [UIColor colorWithWhite:0.80 alpha:1.0];
        info.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        info.textAlignment = NSTextAlignmentCenter;
        info.numberOfLines = 0;
        info.text = [NSString stringWithFormat:@"%@\n(%@)\n\nChạm chip phía trên để đổi app hoặc mở trực tiếp.", displayName, bundleID];
        [pane.contentHostView addSubview:info];
    }
    [self layoutDashboard];
}

- (NSString *)displayNameForBundleID:(NSString *)bundleID {
    for (LSAppGridItem *item in self.gridApps) {
        if ([item.bundleID isEqualToString:bundleID]) {
            return item.displayName;
        }
    }
    return [bundleID componentsSeparatedByString:@"."].lastObject ?: bundleID;
}

- (BOOL)mountLiveSceneForBundleID:(NSString *)bundleID inPane:(LSPaneState *)pane {
    Class appControllerCls = NSClassFromString(@"SBApplicationController");
    Class sceneManagerCls = NSClassFromString(@"SBSceneManagerCoordinator");
    if (!appControllerCls || !sceneManagerCls) {
        // Inside CarPlayApp: trigger launch safely via LSApplicationWorkspace.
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
    id mainSceneManager = (coordinator && [coordinator respondsToSelector:mainMgrSel]) ? msgSendObj(coordinator, mainMgrSel) : nil;
    Class entityCls = NSClassFromString(@"SBDeviceApplicationSceneEntity");

    if (mainSceneManager && entityCls) {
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
                    sceneVC.view.frame = pane.contentHostView.bounds;
                    sceneVC.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                    [pane.contentHostView addSubview:sceneVC.view];
                    pane.sceneVC = sceneVC;
                    pane.sceneHandle = handle;
                    return YES;
                }
            }
        }
    }
    return NO;
}

#pragma mark - In-Car App Grid Picker (DuoDash Style)

- (void)showAppGridForSlot:(LSPaneSlot)slot {
    self.pickingSlot = slot;
    [self reloadGridApps];
    if (!self.isDashboardVisible) {
        [self showDashboard];
    }
    [self dismissAppGrid];

    CGRect bounds = self.dashWindow.bounds;
    UIView *overlay = [[UIView alloc] initWithFrame:bounds];
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];

    CGFloat cardW = MIN(bounds.size.width - 28.0, 560.0);
    CGFloat cardH = MIN(bounds.size.height - 28.0, 360.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((bounds.size.width - cardW) * 0.5, (bounds.size.height - cardH) * 0.5, cardW, cardH)];
    card.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.12 alpha:0.98];
    card.layer.cornerRadius = 18.0;
    card.clipsToBounds = YES;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(18.0, 10.0, cardW - 120.0, 30.0)];
    title.text = (slot == LSPaneSlotLeft) ? @"Chọn app cho khung TRÁI" : @"Chọn app cho khung PHẢI";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:16.0];
    [card addSubview:title];

    UIButton *speedBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    speedBtn.frame = CGRectMake(cardW - 96.0, 8.0, 48.0, 34.0);
    [speedBtn setTitle:@"km/h" forState:UIControlStateNormal];
    [speedBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
    speedBtn.titleLabel.font = [UIFont boldSystemFontOfSize:12.5];
    [speedBtn addTarget:self action:@selector(toggleSpeedFromGrid) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:speedBtn];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(cardW - 44.0, 8.0, 36.0, 34.0);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    [closeBtn addTarget:self action:@selector(dismissAppGrid) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:closeBtn];

    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.itemSize = CGSizeMake(86.0, 92.0);
    layout.minimumInteritemSpacing = 8.0;
    layout.minimumLineSpacing = 12.0;
    layout.sectionInset = UIEdgeInsetsMake(12.0, 14.0, 14.0, 14.0);

    UICollectionView *grid = [[UICollectionView alloc] initWithFrame:CGRectMake(0.0, 48.0, cardW, cardH - 48.0) collectionViewLayout:layout];
    grid.backgroundColor = [UIColor clearColor];
    grid.dataSource = self;
    grid.delegate = self;
    [grid registerClass:[LSAppGridCell class] forCellWithReuseIdentifier:@"LSAppGridCell"];
    [card addSubview:grid];

    [overlay addSubview:card];
    [self.dashWindow.rootViewController.view addSubview:overlay];
    self.gridOverlay = overlay;
    self.gridView = grid;
}

- (void)toggleSpeedFromGrid {
    [[LSSpeedBubbleController sharedInstance] toggleVisible];
    BOOL v = [LSSpeedBubbleController sharedInstance].isVisible;
    [self showToastMessage:v ? @"Đã hiện bong bóng tốc độ" : @"Đã ẩn bong bóng tốc độ"];
}

- (void)dismissAppGrid {
    [self.gridOverlay removeFromSuperview];
    self.gridOverlay = nil;
    self.gridView = nil;
}

- (UIImage * _Nullable)iconForBundleID:(NSString *)bundleID {
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:sel]) {
        typedef UIImage *(*IconFunc)(id, SEL, NSString *, int, CGFloat);
        IconFunc fn = (IconFunc)objc_msgSend;
        return fn([UIImage class], sel, bundleID, 2, [UIScreen mainScreen].scale);
    }
    return nil;
}

- (void)reloadGridApps {
    NSMutableArray<LSAppGridItem *> *items = [NSMutableArray array];
    Class appControllerCls = NSClassFromString(@"SBApplicationController");
    if (appControllerCls && [appControllerCls respondsToSelector:@selector(sharedInstance)]) {
        id (*msgSendObj)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        id controller = msgSendObj(appControllerCls, @selector(sharedInstance));
        SEL allAppsSel = NSSelectorFromString(@"allApplications");
        if (controller && [controller respondsToSelector:allAppsSel]) {
            NSArray *apps = msgSendObj(controller, allAppsSel);
            for (id app in apps) {
                NSString *bundleID = [app respondsToSelector:@selector(bundleIdentifier)] ? msgSendObj(app, @selector(bundleIdentifier)) : nil;
                NSString *name = [app respondsToSelector:@selector(displayName)] ? msgSendObj(app, @selector(displayName)) : nil;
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
                LSAppGridItem *item = [[LSAppGridItem alloc] init];
                item.bundleID = bundleID;
                item.displayName = name;
                item.iconImage = [self iconForBundleID:bundleID];
                [items addObject:item];
            }
        }
    }

    if (items.count == 0) {
        NSArray<NSArray<NSString *> *> *presets = @[
            @[ @"AI Maps", @"vn.aimap.ios" ],
            @[ @"GOFA", @"com.lumi.GOFA" ],
            @[ @"Google Maps", @"com.google.Maps" ],
            @[ @"Bản đồ", @"com.apple.Maps" ],
            @[ @"YouTube", @"com.google.ios.youtube" ],
            @[ @"Spotify", @"com.spotify.client" ],
            @[ @"Zing MP3", @"vn.com.vng.zingmp3" ],
            @[ @"SoundCloud", @"com.soundcloud.TouchApp" ],
            @[ @"Nhạc", @"com.apple.Music" ],
            @[ @"Waze", @"com.waze.iphone" ],
            @[ @"Safari", @"com.apple.mobilesafari" ],
            @[ @"Ghi chú", @"com.apple.mobilenotes" ]
        ];
        for (NSArray<NSString *> *pair in presets) {
            LSAppGridItem *item = [[LSAppGridItem alloc] init];
            item.displayName = pair[0];
            item.bundleID = pair[1];
            item.iconImage = [self iconForBundleID:pair[1]];
            [items addObject:item];
        }
    } else {
        [items sortUsingComparator:^NSComparisonResult(LSAppGridItem *a, LSAppGridItem *b) {
            return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
        }];
    }
    self.gridApps = items;
}

#pragma mark - UICollectionViewDataSource / Delegate

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return self.gridApps.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    LSAppGridCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"LSAppGridCell" forIndexPath:indexPath];
    LSAppGridItem *item = self.gridApps[indexPath.item];
    cell.titleLabel.text = item.displayName;
    if (item.iconImage) {
        cell.iconView.image = item.iconImage;
        cell.badgeLabel.text = @"";
    } else {
        cell.iconView.image = nil;
        cell.badgeLabel.text = [[item.displayName substringToIndex:1] uppercaseString];
    }
    // DuoDash rule: dim the app already open in the opposite pane.
    LSPaneState *other = [self paneForSlot:(self.pickingSlot == LSPaneSlotLeft ? LSPaneSlotRight : LSPaneSlotLeft)];
    BOOL inOther = [other.bundleID isEqualToString:item.bundleID];
    cell.contentView.alpha = inOther ? 0.35 : 1.0;
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    LSAppGridItem *item = self.gridApps[indexPath.item];
    [self openAppWithBundleID:item.bundleID inSlot:self.pickingSlot];
}

#pragma mark - Orientation & Low RAM

- (void)handleOrientationChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshDisplayBinding];
        if (self.isDashboardVisible) {
            [self layoutDashboard];
        }
        [[LSSpeedBubbleController sharedInstance] handleOrientationChange];
    });
}

- (void)handleLowMemoryWarning {
    [[LSSpeedBubbleController sharedInstance] handleLowMemoryWarning];
    if (self.rightPane.bundleID) {
        [self closePaneForSlot:LSPaneSlotRight];
        [self showToastMessage:@"Tự đóng khung phải để giữ RAM"];
    }
}

@end
