#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "LSSettings.h"
#import "LSSplitController.h"

@interface SpringBoard : UIApplication
@end

@interface FBSceneManager : NSObject
@end

static NSString *LSBundleIDFromScene(id scene) {
    if (!scene) {
        return nil;
    }
    SEL clientProcessSel = NSSelectorFromString(@"clientProcess");
    if ([scene respondsToSelector:clientProcessSel]) {
        id process = ((id (*)(id, SEL))objc_msgSend)(scene, clientProcessSel);
        if (process && [process respondsToSelector:@selector(bundleIdentifier)]) {
            return ((id (*)(id, SEL))objc_msgSend)(process, @selector(bundleIdentifier));
        }
    }
    return nil;
}

static id LSDisplayIdentityFromSettings(id settings) {
    if (!settings) {
        return nil;
    }
    SEL displayIdentitySel = NSSelectorFromString(@"displayIdentity");
    if ([settings respondsToSelector:displayIdentitySel]) {
        return ((id (*)(id, SEL))objc_msgSend)(settings, displayIdentitySel);
    }
    return nil;
}

%group SpringBoardHooks

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [[LSSplitController sharedInstance] setupOnTargetDisplay];
}

%end

// Passive read-only observer so we never fight CarBridge scenes.
%hook FBSceneManager

- (void)scene:(id)scene didUpdateSettingsWithDiff:(id)diff oldSettings:(id)oldSettings transitionContext:(id)context {
    %orig;
    if (!scene) {
        return;
    }
    SEL settingsSel = NSSelectorFromString(@"settings");
    id settings = [scene respondsToSelector:settingsSel] ? ((id (*)(id, SEL))objc_msgSend)(scene, settingsSel) : nil;
    id displayIdentity = LSDisplayIdentityFromSettings(settings);
    if (!displayIdentity) {
        return;
    }
    BOOL isMainDisplay = LSIsMainBuiltInDisplayIdentity(displayIdentity);
    NSString *bundleID = LSBundleIDFromScene(scene);
    if (bundleID && !LSIsExcludedBundleID(bundleID)) {
        [[LSSplitController sharedInstance] markBundleID:bundleID onExternalDisplay:!isMainDisplay];
    }
}

%end

%end

%ctor {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if ([bundleID isEqualToString:@"com.apple.springboard"]) {
        %init(SpringBoardHooks);
    } else if ([bundleID isEqualToString:@"com.apple.CarPlayApp"]) {
        // Attach directly inside CarPlayApp when the CarPlay screen activates.
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            [[LSSplitController sharedInstance] setupOnTargetDisplay];
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UISceneDidActivateNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            [[LSSplitController sharedInstance] refreshDisplayBinding];
        }];
    }
}
