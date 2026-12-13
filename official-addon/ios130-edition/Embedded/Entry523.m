#import <UIKit/UIKit.h>
#import "TurboAssistant-Swift.h"
#import "Lens523.h"
#import <objc/runtime.h>

// Keep the stock assistant callback intact. Forward only explicit final commands
// in the foreground session in which the user enabled voice routing.
static void (*OriginalASR)(id, SEL, id, BOOL, id);
static __weak TIOHost523 *VoiceHost;
static NSUInteger VoiceGeneration;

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
        if (generation == VoiceGeneration && UIApplication.sharedApplication.applicationState == UIApplicationStateActive)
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
    self.host = [TIOHost523 connect];
    if (!self.host) return;
    NSNotificationCenter *events = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[UIApplicationDidBecomeActiveNotification, UIWindowDidBecomeKeyNotification, UISceneDidActivateNotification]) {
        [events addObserver:self selector:@selector(attach:) name:name object:nil];
    }
    [events addObserver:self selector:@selector(suspend:) name:UIApplicationWillResignActiveNotification object:nil];
    [self attach:nil];
}

- (void)suspend:(NSNotification *)notification {
    if (notification && VoiceHost) { SetVoiceHost(nil); [self.host endVoice]; }
    [TIOLens523.shared stop];
    if (self.binding) [self.host unbindCaptions:self.binding];
    self.binding = nil;
}

- (void)attach:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (!window.isKeyWindow || window.windowLevel != UIWindowLevelNormal || !window.rootViewController) continue;
                UIView *root = window.rootViewController.view;
                if (self.button.superview == root) { [root bringSubviewToFront:self.button]; return; }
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
                return;
            }
        }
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
    NSMutableArray *items = [NSMutableArray arrayWithObject:[self.host menuActionFrom:self.button.window.rootViewController]];
    [items addObject:[UIAction actionWithTitle:VoiceHost ? @"关闭本次眼镜语音指令" : @"开启本次眼镜语音指令…" image:nil identifier:nil handler:^(UIAction *action) {
        if (VoiceHost) { SetVoiceHost(nil); [self.host endVoice]; return; }
        UIViewController *root = self.button.window.rootViewController;
        if (!root || root.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"本次前台启用"
            message:@"明确说「DSH，检查项目」会向已绑定电脑派发任务。「查知识库，项目排班」会发给已配置的知识库和模型，字幕开启时也会显示查库结果。官方语音流程继续运行，切出应用后关闭。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"开启" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
            if (!SetVoiceHost(self.host)) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self notice:@"语音接口不匹配，请使用 Turbo IO 内的键盘听写。" ]; });
            }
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
    dispatch_async(dispatch_get_main_queue(), ^{
        static TIOEntry523 *entry;
        entry = [TIOEntry523 new];
        [entry install];
    });
}
