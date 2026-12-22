#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

static NSString * _Nonnull const kLSPrefsDomain = @"com.lee2403.superfadilpro";
static NSString * _Nonnull const kLSLeftBundleKey = @"SuperFadilpro_LeftBundleID";
static NSString * _Nonnull const kLSRightBundleKey = @"SuperFadilpro_RightBundleID";
static NSString * _Nonnull const kLSSplitRatioKey = @"SuperFadilpro_SplitRatio";

static const CGFloat kLSDividerThickness = 14.0;
static const CGFloat kLSMinSplitRatio = 0.30;
static const CGFloat kLSMaxSplitRatio = 0.70;
static const CGFloat kLSDefaultSplitRatio = 0.50;

static inline BOOL LSIsCarPlayProcess(void) {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    return [bid isEqualToString:@"com.apple.CarPlayApp"];
}

static inline UIWindowScene * _Nullable LSCarPlayExternalWindowScene(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.screen != [UIScreen mainScreen]) {
                return ws;
            }
        }
    }
    return nil;
}

static inline UIWindowScene * _Nullable LSPreferredCarPlayOrMainScene(void) {
    UIWindowScene *mainScene = nil;
    UIWindowScene *carScene = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.screen != [UIScreen mainScreen]) {
            carScene = ws;
        } else {
            mainScene = ws;
        }
    }
    return carScene ?: mainScene;
}

static inline CGRect LSBoundsForWindowScene(UIWindowScene * _Nullable ws) {
    if (ws && ws.screen) {
        return ws.screen.bounds;
    }
    return [UIScreen mainScreen].bounds;
}

static inline BOOL LSIsExcludedBundleID(NSString * _Nullable bundleID) {
    if (!bundleID || bundleID.length == 0) {
        return YES;
    }
    static NSSet<NSString *> *excluded = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        excluded = [NSSet setWithArray:@[
            @"com.apple.springboard",
            @"com.apple.CarPlayApp",
            @"com.apple.CarPlayTemplateUIHost",
            @"com.apple.CarPlayWallpaper",
            @"com.apple.DashBoard",
            @"com.apple.CarPlaySplashScreen",
            @"com.apple.purplebuddy",
            @"com.apple.loginwindow",
            @"com.apple.InCallService"
        ]];
    });
    if ([excluded containsObject:bundleID]) {
        return YES;
    }
    if ([bundleID hasPrefix:@"com.apple.CarPlay"]) {
        return YES;
    }
    if ([bundleID containsString:@"carbridge"] || [bundleID containsString:@"CarBridge"]) {
        return YES;
    }
    return NO;
}

static inline BOOL LSIsMainBuiltInDisplayIdentity(id _Nullable displayIdentity) {
    if (!displayIdentity) {
        return NO;
    }
    SEL isMainSel = NSSelectorFromString(@"isMainDisplay");
    if ([displayIdentity respondsToSelector:isMainSel]) {
        BOOL (*msgSendBool)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
        if (!msgSendBool(displayIdentity, isMainSel)) {
            return NO;
        }
    }
    SEL isCarSel = NSSelectorFromString(@"isCarDisplay");
    if ([displayIdentity respondsToSelector:isCarSel]) {
        BOOL (*msgSendBool)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
        if (msgSendBool(displayIdentity, isCarSel)) {
            return NO;
        }
    }
    SEL isExtSel = NSSelectorFromString(@"isExternal");
    if ([displayIdentity respondsToSelector:isExtSel]) {
        BOOL (*msgSendBool)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
        if (msgSendBool(displayIdentity, isExtSel)) {
            return NO;
        }
    }
    return YES;
}
