#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface LSSplitController : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, readonly, getter=isSplitActive) BOOL splitActive;
@property (nonatomic, copy, nullable, readonly) NSString *secondaryBundleID;
@property (nonatomic, assign) CGFloat splitRatio;

/// Attach or re-attach overlay dock, speed bubble, and split host to CarPlay (when connected) or main screen.
- (void)setupOnTargetDisplay;
- (void)refreshDisplayBinding;

- (void)toggleSplitMode;
- (void)showAppPicker;
- (void)cycleSplitRatio;
- (void)openSecondaryAppWithBundleID:(NSString *)bundleID;
- (void)closeSplitMode;
- (void)showToastMessage:(NSString *)message;

- (void)markBundleID:(NSString *)bundleID onExternalDisplay:(BOOL)isExternal;
- (BOOL)isBundleIDOnExternalDisplay:(NSString *)bundleID;
- (void)handleLowMemoryWarning;

@end

NS_ASSUME_NONNULL_END
