#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^LSVoiceStatusBlock)(NSString *statusMessage, BOOL isListening);

@interface LSVoiceCommandManager : NSObject

+ (instancetype)sharedInstance;

@property (nonatomic, assign, readonly, getter=isListening) BOOL listening;
@property (nonatomic, copy, nullable) LSVoiceStatusBlock statusHandler;

- (void)toggleListening;
- (void)stopListening;

@end

NS_ASSUME_NONNULL_END
