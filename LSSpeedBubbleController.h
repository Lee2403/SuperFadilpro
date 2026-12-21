#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface LSSpeedBubbleController : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, assign, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, assign) NSInteger speedLimitKmh;
@property (nonatomic, assign) BOOL soundAlertEnabled;
@property (nonatomic, assign, readonly) NSInteger currentSpeedKmh;

/// Attach the floating speed bubble window strictly on the main built-in display.
- (void)setupOnMainDisplay;

/// Show or hide the speed bubble (stops GPS updates when hidden to save battery).
- (void)setVisible:(BOOL)visible;
- (void)toggleVisible;

/// Update the speed alert limit in km/h (clamped 20..180).
- (void)updateSpeedLimit:(NSInteger)limitKmh;

/// Update mute/sound warning toggle.
- (void)setSoundAlertEnabled:(BOOL)enabled;

/// Re-layout bubble on device rotation.
- (void)handleOrientationChange;

/// Temporarily reduce GPS accuracy / release animations under low RAM.
- (void)handleLowMemoryWarning;

@end

NS_ASSUME_NONNULL_END
