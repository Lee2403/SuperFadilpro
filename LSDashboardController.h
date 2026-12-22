#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, LSPaneSlot) {
    LSPaneSlotLeft = 0,
    LSPaneSlotRight = 1
};

@interface LSDashboardController : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, readonly, getter=isDashboardVisible) BOOL dashboardVisible;
@property (nonatomic, assign) CGFloat splitRatio;

/// Setup lifecycle observers and auto-bind to CarPlay when connected.
- (void)setupOnTargetDisplay;
- (void)refreshDisplayBinding;

/// Show / hide the 2-pane DuoDash-lite dashboard.
- (void)showDashboard;
- (void)hideDashboard;
- (void)toggleDashboard;

/// Open the in-car app grid picker for a given pane slot.
- (void)showAppGridForSlot:(LSPaneSlot)slot;

/// Assign an app bundleID to Left or Right pane (closes previous scene to save RAM).
- (void)openAppWithBundleID:(NSString *)bundleID inSlot:(LSPaneSlot)slot;

/// Close a single pane cleanly (frees scene memory on iPhone 6s).
- (void)closePaneForSlot:(LSPaneSlot)slot;

/// Swap Left <-> Right pane contents instantly.
- (void)swapPanes;

/// Toggle fullscreen for Left or Right pane (or restore 2-pane split).
- (void)toggleFullscreenForSlot:(LSPaneSlot)slot;

/// Cycle split ratios (50/50 -> 60/40 -> 40/60).
- (void)cycleSplitRatio;

/// Lightweight toast banner for voice & action feedback.
- (void)showToastMessage:(NSString *)message;

/// Passive CarBridge scene tracking.
- (void)markBundleID:(NSString *)bundleID onExternalDisplay:(BOOL)isExternal;
- (BOOL)isBundleIDOnExternalDisplay:(NSString *)bundleID;

/// Gracefully release secondary pane under memory pressure.
- (void)handleLowMemoryWarning;

@end

NS_ASSUME_NONNULL_END
