#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface LSSpeedBubbleController : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, assign, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, assign) NSInteger speedLimitKmh;
@property (nonatomic, assign) BOOL soundAlertEnabled;
@property (nonatomic, assign, readonly) NSInteger currentSpeedKmh;

/// Attach or re-attach the floating speed bubble onto the active display (CarPlay if connected, else main screen).
- (void)setupOnTargetDisplay;
- (void)rebindToTargetScene:(nullable UIWindowScene *)scene;

- (void)setVisible:(BOOL)visible;
- (void)toggleVisible;
- (void)updateSpeedLimit:(NSInteger)limitKmh;
- (void)setSoundAlertEnabled:(BOOL)enabled;
- (void)handleOrientationChange;
- (void)handleLowMemoryWarning;

@end

NS_ASSUME_NONNULL_END
