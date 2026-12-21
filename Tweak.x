#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "LSSettings.h"
#import "LSSplitController.h"

@interface SpringBoard : UIApplication
@end

@interface FBScene : NSObject
@property (nonatomic, readonly, copy) NSString *identifier;
@property (nonatomic, readonly) id settings;
@property (nonatomic, readonly) id clientProcess;
@end

@interface FBSceneManager : NSObject
@end

// Extract bundle identifier safely from an FBScene without assuming private struct layout.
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

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [[LSSplitController sharedInstance] setupOnMainDisplay];
}

%end

// Pure read-only observer for FBScene updates so LiteSplitCB NEVER modifies CarPlay / CarBridge scenes.
%hook FBSceneManager

- (void)scene:(id)scene didUpdateSettingsWithDiff:(id)diff oldSettings:(id)oldSettings transitionContext:(id)context {
    %orig;

    if (!scene) {
        return;
    }
    id settings = nil;
    SEL settingsSel = NSSelectorFromString(@"settings");
    if ([scene respondsToSelector:settingsSel]) {
        settings = ((id (*)(id, SEL))objc_msgSend)(scene, settingsSel);
    }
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

%ctor {
    // Only run inside SpringBoard; never touch CarPlay / DashBoard / individual apps.
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (![bundleID isEqualToString:@"com.apple.springboard"]) {
        return;
    }
    %init;
}
