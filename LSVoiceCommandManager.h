#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^LSVoiceStatusBlock)(NSString *statusMessage, BOOL isListening);

@interface LSVoiceCommandManager : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, assign, readonly, getter=isListening) BOOL listening;
@property (nonatomic, copy, nullable) LSVoiceStatusBlock statusHandler;

/// Push-to-talk toggle: starts Vietnamese (vi-VN) voice recognition for up to 5s.
/// Stops and releases AVAudioEngine immediately afterwards to save RAM and preserve CarPlay audio.
- (void)toggleListening;
- (void)stopListening;

@end

NS_ASSUME_NONNULL_END
