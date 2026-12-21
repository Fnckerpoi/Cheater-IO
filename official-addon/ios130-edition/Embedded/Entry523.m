#import <UIKit/UIKit.h>
#import "TurboAssistant-Swift.h"
#import "Lens523.h"
#import <objc/runtime.h>

// Keep stock delivery intact. The host checks consent, app state and protected data.
static void (*OriginalASR)(id, SEL, id, BOOL, id);
static __weak TIOHost523 *VoiceHost;
static NSUInteger VoiceGeneration;

static void TIOEntryLog(NSString *message) {
    NSLog(@"[TIOEntry523] %@", message);
}

static void FinalASR(id observer, SEL cmd, id text, BOOL final, id sid) {
    NSUInteger generation = 0;
    if (final && [text isKindOfClass:NSString.class] && [sid isKindOfClass:NSString.class]) {
        @synchronized (TIOHost523.class) { if (VoiceHost) generation = VoiceGeneration; }
    }
    NSString *phrase = generation ? [text copy] : nil;
    NSString *session = generation ? [sid copy] : nil;
    OriginalASR(observer, cmd, text, final, sid);
    if (!phrase.length || !session.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation == VoiceGeneration && VoiceHost.voiceEnabled)
            [VoiceHost finalVoice:phrase session:session];
    });
}

static BOOL SetVoiceHost(TIOHost523 *host) {
    @synchronized (TIOHost523.class) {
        if (host && !OriginalASR) {
            Class cls = NSClassFromString(@"rayneo_venus_sdk_plugin.AiResultListenerBridge");
            SEL selector = NSSelectorFromString(@"onAsrResult:isFinish:sessionId:");
            Method method = class_getInstanceMethod(cls, selector);
            if (!method || method_getNumberOfArguments(method) != 5 ||
                method == class_getInstanceMethod(class_getSuperclass(cls), selector)) return NO;
            char type[32];
            method_getReturnType(method, type, sizeof type);
            if (type[0] != 'v') return NO;
            for (unsigned i = 2; i < 5; ++i) {
                method_getArgumentType(method, i, type, sizeof type);
                if (i == 3 ? (type[0] != 'B' && type[0] != 'c') : type[0] != '@') return NO;
            }
            OriginalASR = (void *)method_getImplementation(method);
            method_setImplementation(method, (IMP)FinalASR);
        }
        VoiceGeneration++;
        VoiceHost = host;
        return YES;
    }
}

// Both supported hosts use Flutter. Keep their existing roots and delegates.
@interface TIOEntry523 : NSObject
@property TIOHost523 *host;
@property UIButton *button;
@property NSUUID *binding;
@end

@implementation TIOEntry523
- (void)install {
    TIOEntryLog(@"install begin");
#if defined(CHEATER_OTA586)
    // Bind the receiver before bridge installation can deliver the first configuration.
    [TIOHost523 prepareDashboardProbe];
    TIOEntryLog(@"dashboard probe prepared");
#endif
    // Bridge hooks before any Dart traffic so the OTA gate sees every call.
    TIOLens523InstallBridgeHooks();
    TIOEntryLog([NSString stringWithFormat:@"bridge hooks installed appState=%ld protected=%d",
        (long)UIApplication.sharedApplication.applicationState,
        UIApplication.sharedApplication.isProtectedDataAvailable]);
    self.host = [TIOHost523 connect];
    TIOEntryLog(self.host ? @"Host523.connect returned host" : @"Host523.connect returned nil");
    if (!self.host) return;
    self.host.voiceDidEnd = ^{ SetVoiceHost(nil); };
    NSNotificationCenter *events = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[UIApplicationDidBecomeActiveNotification, UIWindowDidBecomeKeyNotification, UISceneDidActivateNotification]) {
        [events addObserver:self selector:@selector(attach:) name:name object:nil];
    }
    [events addObserver:self selector:@selector(suspend:) name:UIApplicationWillResignActiveNotification object:nil];
    [self attach:nil];
}

- (void)suspend:(NSNotification *)notification {
    // Host523 independently ends foreground-only voice sessions on resigning active.
    [TIOLens523.shared stop];
    if (self.binding) [self.host unbindCaptions:self.binding];
    self.binding = nil;
}

- (void)attach:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
            TIOEntryLog([NSString stringWithFormat:@"attach skipped appState=%ld",
                (long)UIApplication.sharedApplication.applicationState]);
            return;
        }
        NSUInteger sceneCount = 0;
        NSUInteger activeSceneCount = 0;
        NSUInteger windowCount = 0;
        NSUInteger rejectedWindowCount = 0;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            sceneCount++;
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) {
                continue;
            }
            activeSceneCount++;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                windowCount++;
                if (!window.isKeyWindow || window.windowLevel != UIWindowLevelNormal || !window.rootViewController) {
                    rejectedWindowCount++;
                    continue;
                }
                UIView *root = window.rootViewController.view;
                if (self.button.superview == root) {
                    [root bringSubviewToFront:self.button];
                    TIOEntryLog(@"attach found existing button");
                    return;
                }
                [self.button removeFromSuperview];
                UIButtonConfiguration *style = UIButtonConfiguration.filledButtonConfiguration;
                style.image = [UIImage systemImageNamed:@"eyeglasses"];
                style.title = @"Turbo"; style.imagePadding = 6; style.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
                UIButton *button = [UIButton buttonWithConfiguration:style primaryAction:nil];
                button.accessibilityLabel = @"Turbo IO 工作台与镜片";
                button.translatesAutoresizingMaskIntoConstraints = NO;
                button.showsMenuAsPrimaryAction = YES;
                __weak typeof(self) weak = self;
                button.menu = [UIMenu menuWithChildren:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
                    done([weak actions] ?: @[]);
                }]]];
                self.button = button;
                [root addSubview:button];
                [NSLayoutConstraint activateConstraints:@[
                    [button.trailingAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.trailingAnchor constant:-12],
                    [button.bottomAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.bottomAnchor constant:-86],
                    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44]
                ]];
                TIOEntryLog([NSString stringWithFormat:@"attach succeeded scenes=%lu activeScenes=%lu windows=%lu rejected=%lu",
                    (unsigned long)sceneCount, (unsigned long)activeSceneCount,
                    (unsigned long)windowCount, (unsigned long)rejectedWindowCount]);
                return;
            }
        }
        TIOEntryLog([NSString stringWithFormat:@"attach found no eligible window scenes=%lu activeScenes=%lu windows=%lu rejected=%lu",
            (unsigned long)sceneCount, (unsigned long)activeSceneCount,
            (unsigned long)windowCount, (unsigned long)rejectedWindowCount]);
    });
}

- (void)notice:(NSString *)message {
    UIViewController *root = self.button.window.rootViewController;
    if (!root || root.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Turbo IO" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [root presentViewController:alert animated:YES completion:nil];
}

- (NSArray<UIMenuElement *> *)actions {
    TIOLens523 *lens = TIOLens523.shared;
    if (VoiceHost && !self.host.voiceEnabled) SetVoiceHost(nil);
    NSMutableArray *items = [NSMutableArray arrayWithObject:[self.host menuActionFrom:self.button.window.rootViewController]];
    [items addObject:[UIAction actionWithTitle:VoiceHost ? @"关闭本次眼镜语音指令" : @"开启本次眼镜语音指令…" image:nil identifier:nil handler:^(UIAction *action) {
        if (VoiceHost) { [self.host endVoice]; return; }
        UIViewController *root = self.button.window.rootViewController;
        if (!root || root.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"开启本次眼镜语音指令"
            message:self.host.voiceConsent
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"开启" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            if (!SetVoiceHost(self.host)) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self notice:@"语音接口不匹配，请使用 Turbo IO 内的键盘听写。" ]; });
            } else { [self.host startVoice]; }
        }]];
        [root presentViewController:alert animated:YES completion:nil];
    }]];
    UIAction *status = [UIAction actionWithTitle:lens.status image:nil identifier:nil handler:^(UIAction *action) {}];
    status.attributes = UIMenuElementAttributesDisabled;
    [items addObject:status];
    [items addObject:[UIAction actionWithTitle:@"读取官方字幕预览配置" image:nil identifier:nil handler:^(UIAction *action) {
        [self notice:[lens observePreview] ? @"请在两分钟内打开雷鸟官方字幕预览，正常退出后再回到 Turbo 菜单。" : @"请先退出当前字幕并确认清空。若仍不可用，请核对宿主版本。" ];
    }]];
    [items addObject:[UIAction actionWithTitle:@"确认镜片已清空且空闲" image:nil identifier:nil handler:^(UIAction *action) {
        NSUUID *request = self.host.pendingSensorClearID;
        [lens confirmIdle];
        if (request && ![self.host confirmSensorClear:request]) [self notice:@"清屏请求已更新，请重新核对镜片状态。"] ;
    }]];
    if (lens.canStart) {
        [items addObject:[UIAction actionWithTitle:@"确认镜片空闲，开启临时字幕" image:nil identifier:nil handler:^(UIAction *action) {
            if (self.binding) [self.host unbindCaptions:self.binding];
            self.binding = nil;
            if (![lens start]) { [self notice:lens.status]; return; }
            self.binding = [self.host bindCaptions:^(NSString *text) { [lens display:text]; }];
            NSUUID *token = self.binding;
            __weak typeof(self) weak = self;
            lens.onClosing = ^{
                if (token && [token isEqual:weak.binding]) {
                    [weak.host unbindCaptions:token];
                    weak.binding = nil;
                }
            };
            if (!self.binding) [lens stop];
        }]];
    }
    [items addObject:[UIAction actionWithTitle:@"停止临时字幕" image:nil identifier:nil handler:^(UIAction *action) {
        [self suspend:nil];
    }]];
    return items;
}
@end

__attribute__((constructor)) static void LoadTurboEntry(void) {
    TIOEntryLog(@"constructor entered");
    dispatch_async(dispatch_get_main_queue(), ^{
        TIOEntryLog(@"main-queue install dispatch");
        static TIOEntry523 *entry;
        entry = [TIOEntry523 new];
        [entry install];
    });
}
