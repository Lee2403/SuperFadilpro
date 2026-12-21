#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface LSSplitController : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, readonly, getter=isSplitActive) BOOL splitActive;
@property (nonatomic, copy, nullable, readonly) NSString *secondaryBundleID;
@property (nonatomic, assign) CGFloat splitRatio;

/// Call once SpringBoard finishes launching on the main screen.
- (void)setupOnMainDisplay;

/// Toggle the lightweight split-screen overlay / app picker.
- (void)toggleSplitMode;

/// Open the app picker sheet directly.
- (void)showAppPicker;

/// Cycle split ratios (50/50 -> 35/65 -> 65/35).
- (void)cycleSplitRatio;

/// Open a secondary app in the split pane (skipped if running on CarPlay/CarBridge).
- (void)openSecondaryAppWithBundleID:(NSString *)bundleID;

/// Cleanly close the secondary split pane and restore full-screen primary app.
- (void)closeSplitMode;

/// Show a lightweight auto-dismissing status toast (used for voice command feedback).
- (void)showToastMessage:(NSString *)message;

/// Notify controller that a bundleID is currently owned by an external/CarPlay display.
- (void)markBundleID:(NSString *)bundleID onExternalDisplay:(BOOL)isExternal;

/// Returns YES if the bundleID is currently active on CarPlay / CarBridge.
- (BOOL)isBundleIDOnExternalDisplay:(NSString *)bundleID;

/// Release secondary pane gracefully when iOS fires a low-memory warning (important on iPhone 6s 2GB RAM).
- (void)handleLowMemoryWarning;

@end

NS_ASSUME_NONNULL_END
