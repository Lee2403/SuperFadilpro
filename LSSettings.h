#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

static NSString * const kLSPrefsDomain = @"com.litesplit.cb";
static const CGFloat kLSDividerThickness = 18.0;
static const CGFloat kLSMinSplitRatio = 0.28;
static const CGFloat kLSMaxSplitRatio = 0.72;
static const CGFloat kLSDefaultSplitRatio = 0.50;

static inline BOOL LSIsExcludedBundleID(NSString *bundleID) {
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

static inline BOOL LSIsMainBuiltInDisplayIdentity(id displayIdentity) {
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
