#import "LSVoiceCommandManager.h"
#import "LSSplitController.h"
#import "LSSpeedBubbleController.h"
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

@interface LSVoiceCommandManager ()

@property (nonatomic, assign, readwrite, getter=isListening) BOOL listening;
@property (nonatomic, strong, nullable) SFSpeechRecognizer *speechRecognizer;
@property (nonatomic, strong, nullable) SFSpeechAudioBufferRecognitionRequest *recognitionRequest;
@property (nonatomic, strong, nullable) SFSpeechRecognitionTask *recognitionTask;
@property (nonatomic, strong, nullable) AVAudioEngine *audioEngine;
@property (nonatomic, strong, nullable) NSTimer *timeoutTimer;
@property (nonatomic, assign) BOOL handledCurrentUtterance;

@end

@implementation LSVoiceCommandManager

+ (instancetype)sharedInstance {
    static LSVoiceCommandManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LSVoiceCommandManager alloc] init];
    });
    return instance;
}

- (void)emitStatus:(NSString *)message listening:(BOOL)listening {
    self.listening = listening;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.statusHandler) {
            self.statusHandler(message, listening);
        }
    });
}

- (void)toggleListening {
    if (self.isListening) {
        [self stopListening];
    } else {
        [self requestPermissionsAndStart];
    }
}

- (void)requestPermissionsAndStart {
    if (![SFSpeechRecognizer class]) {
        [self emitStatus:@"Thiết bị không hỗ trợ Speech" listening:NO];
        return;
    }

        SFSpeechRecognizerAuthorizationStatus status = [SFSpeechRecognizer authorizationStatus];
    if (status == SFSpeechRecognizerAuthorizationStatusAuthorized) {
        [self beginRecordingSession];
        return;
    }

    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus newStatus) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (newStatus == SFSpeechRecognizerAuthorizationStatusAuthorized) {
                [self beginRecordingSession];
            } else {
                [self emitStatus:@"Chưa cấp quyền nhận diện giọng nói" listening:NO];
            }
        });
    }];

                [self beginRecordingSession];
            } else {
                [self emitStatus:@"Chưa cấp quyền nhận diện giọng nói" listening:NO];
            }
        });
    }];
}

- (void)beginRecordingSession {
    [self stopListening];
    self.handledCurrentUtterance = NO;

    NSLocale *viLocale = [NSLocale localeWithLocaleIdentifier:@"vi-VN"];
    self.speechRecognizer = [[SFSpeechRecognizer alloc] initWithLocale:viLocale];
    if (!self.speechRecognizer || !self.speechRecognizer.isAvailable) {
        self.speechRecognizer = [[SFSpeechRecognizer alloc] init];
    }
    if (!self.speechRecognizer || !self.speechRecognizer.isAvailable) {
        [self emitStatus:@"Nhận diện giọng nói tạm thời không sẵn sàng" listening:NO];
        return;
    }

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *err = nil;
    // MixWithOthers keeps CarPlay music / navigation voice uninterrupted.
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
             withOptions:AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetooth
                   error:&err];
    [session setActive:YES error:&err];

    self.audioEngine = [[AVAudioEngine alloc] init];
    AVAudioInputNode *inputNode = self.audioEngine.inputNode;
    if (!inputNode) {
        [self emitStatus:@"Không truy cập được micro" listening:NO];
        [self stopListening];
        return;
    }

    self.recognitionRequest = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    self.recognitionRequest.shouldReportPartialResults = YES;

    __weak typeof(self) weakSelf = self;
    self.recognitionTask = [self.speechRecognizer recognitionTaskWithRequest:self.recognitionRequest
                                                               resultHandler:^(SFSpeechRecognitionResult * _Nullable result, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (result && result.bestTranscription.formattedString.length > 0 && !strongSelf.handledCurrentUtterance) {
            NSString *spoken = result.bestTranscription.formattedString;
            BOOL matched = [strongSelf parseAndExecuteCommand:spoken isFinal:result.isFinal];
            if (matched || result.isFinal) {
                strongSelf.handledCurrentUtterance = YES;
                [strongSelf stopListening];
                return;
            }
        }
        if (error) {
            [strongSelf stopListening];
        }
    }];

    AVAudioFormat *format = [inputNode outputFormatForBus:0];
    [inputNode installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        [weakSelf.recognitionRequest appendAudioPCMBuffer:buffer];
    }];

    [self.audioEngine prepare];
    if (![self.audioEngine startAndReturnError:&err]) {
        [self emitStatus:@"Lỗi khởi động micro" listening:NO];
        [self stopListening];
        return;
    }

    AudioServicesPlaySystemSound(1113); // Short start-listening chirp.
    [self emitStatus:@"Đang nghe lệnh..." listening:YES];

    // Hard 5.5s timeout so iPhone 6s never keeps the mic open unnecessarily.
    self.timeoutTimer = [NSTimer scheduledTimerWithTimeInterval:5.5
                                                         target:self
                                                       selector:@selector(handleTimeout)
                                                       userInfo:nil
                                                        repeats:NO];
}

- (void)handleTimeout {
    [self stopListening];
}

- (void)stopListening {
    [self.timeoutTimer invalidate];
    self.timeoutTimer = nil;

    if (self.audioEngine) {
        if (self.audioEngine.isRunning) {
            [self.audioEngine stop];
        }
        [self.audioEngine.inputNode removeTapOnBus:0];
        self.audioEngine = nil;
    }
    if (self.recognitionRequest) {
        [self.recognitionRequest endAudio];
        self.recognitionRequest = nil;
    }
    if (self.recognitionTask) {
        [self.recognitionTask cancel];
        self.recognitionTask = nil;
    }
    self.speechRecognizer = nil;

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *err = nil;
    [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&err];

    if (self.isListening) {
        [self emitStatus:@"" listening:NO];
    }
}

#pragma mark - Lightweight Vietnamese Command Parser

- (BOOL)parseAndExecuteCommand:(NSString *)rawText isFinal:(BOOL)isFinal {
    NSString *text = [[rawText lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length == 0) {
        return NO;
    }

    LSSplitController *split = [LSSplitController sharedInstance];
    LSSpeedBubbleController *speed = [LSSpeedBubbleController sharedInstance];

    // 1. Close split screen
    if ([text containsString:@"đóng chia đôi"] || [text containsString:@"tắt chia đôi"] ||
        [text containsString:@"thoát chia đôi"] || [text containsString:@"toàn màn hình"]) {
        [split closeSplitMode];
        [self emitStatus:@"Đã đóng chia đôi" listening:NO];
        return YES;
    }

    // 2. Speed limit adjustment (e.g. "giới hạn 80", "tốc độ 60", "cảnh báo 50")
    if ([text containsString:@"giới hạn"] || [text containsString:@"tốc độ"] || [text containsString:@"cảnh báo"]) {
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"(\\d{2,3})" options:0 error:nil];
        NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
        if (match) {
            NSInteger val = [[text substringWithRange:[match rangeAtIndex:1]] integerValue];
            if (val >= 20 && val <= 180) {
                [speed updateSpeedLimit:val];
                [self emitStatus:[NSString stringWithFormat:@"Giới hạn: %ld km/h", (long)val] listening:NO];
                return YES;
            }
        }
    }

    // 3. Mute / Unmute speed alert
    if ([text containsString:@"tắt tiếng"] || [text containsString:@"tắt âm"] || [text containsString:@"tắt cảnh báo"]) {
        [speed setSoundAlertEnabled:NO];
        [self emitStatus:@"Đã tắt âm cảnh báo" listening:NO];
        return YES;
    }
    if ([text containsString:@"bật tiếng"] || [text containsString:@"bật âm"] || [text containsString:@"bật cảnh báo"]) {
        [speed setSoundAlertEnabled:YES];
        [self emitStatus:@"Đã bật âm cảnh báo" listening:NO];
        return YES;
    }

    // 4. Show / Hide speed bubble
    if ([text containsString:@"ẩn tốc độ"] || [text containsString:@"tắt bong bóng"]) {
        [speed setVisible:NO];
        [self emitStatus:@"Đã ẩn bong bóng tốc độ" listening:NO];
        return YES;
    }
    if ([text containsString:@"hiện tốc độ"] || [text containsString:@"mở bong bóng"] || [text containsString:@"bật tốc độ"]) {
        [speed setVisible:YES];
        [self emitStatus:@"Đã hiện bong bóng tốc độ" listening:NO];
        return YES;
    }

    // 5. Split ratio quick switches
    if ([text containsString:@"50 50"] || [text containsString:@"năm mươi"]) {
        split.splitRatio = 0.50;
        [self emitStatus:@"Tỉ lệ 50 / 50" listening:NO];
        return YES;
    }
    if ([text containsString:@"đổi tỉ lệ"] || [text containsString:@"chia lại"]) {
        [split cycleSplitRatio];
        [self emitStatus:@"Đã đổi tỉ lệ chia" listening:NO];
        return YES;
    }

    // 6. Open a specific app in split view ("mở youtube", "chia đôi bản đồ", ...)
    if ([text containsString:@"mở "] || [text containsString:@"chia đôi "]) {
        NSDictionary<NSString *, NSString *> *shortcuts = @{
            @"bản đồ": @"com.apple.Maps",
            @"google maps": @"com.google.Maps",
            @"youtube": @"com.google.ios.youtube",
            @"spotify": @"com.spotify.client",
            @"zing": @"vn.com.vng.zingmp3",
            @"waze": @"com.waze.iphone",
            @"vietmap": @"vn.vietmap.s2",
            @"navitel": @"com.navitel.ios",
            @"safari": @"com.apple.mobilesafari",
            @"nhạc": @"com.apple.Music",
            @"ghi chú": @"com.apple.mobilenotes",
            @"tin nhắn": @"com.apple.MobileSMS"
        };
        for (NSString *keyword in shortcuts) {
            if ([text containsString:keyword]) {
                NSString *bundleID = shortcuts[keyword];
                [split openSecondaryAppWithBundleID:bundleID];
                [self emitStatus:[NSString stringWithFormat:@"Đang mở %@", keyword] listening:NO];
                return YES;
            }
        }
        if (isFinal) {
            [split showAppPicker];
            [self emitStatus:@"Chọn app chia đôi" listening:NO];
            return YES;
        }
    }

    // 7. Generic open split picker
    if (isFinal && ([text containsString:@"chia đôi"] || [text containsString:@"bật chia"])) {
        [split showAppPicker];
        [self emitStatus:@"Mở chọn app" listening:NO];
        return YES;
    }

    return NO;
}

@end
