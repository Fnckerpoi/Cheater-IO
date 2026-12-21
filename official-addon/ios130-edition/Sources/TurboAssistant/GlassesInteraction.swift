import Foundation

/// Ordinary ASR text does not contain the official skill type. Admit only opt-in questions.
enum GlassesQuestion {
    static func matches(_ text: String, aliases: [String]) -> Bool {
        let normalized = AAVoice.key(text).replacingOccurrences(of: " ", with: "")
        let reserved = ["dsh", "aa", "问模型", "知识库", "有问必答", "派发", "继续", "发给",
                        "导航", "拍照", "录像", "录音", "翻译", "播放", "音量", "打电话",
                        "发消息", "提醒", "待办", "闹钟", "打开", "关闭", "退出", "取消",
                        "密码", "验证码", "密钥", "bearer", "sk-"] + aliases.map {
            AAVoice.key($0).replacingOccurrences(of: " ", with: "")
        }
        guard !reserved.contains(where: { !$0.isEmpty && normalized.contains($0) }),
              text.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        return ["什么", "怎么", "怎样", "如何", "为何", "为什么", "哪些", "多少", "哪里",
                "哪种", "哪天", "哪个", "几时", "是否", "请问", "？", "?"].contains(where: normalized.contains)
            || normalized.trimmingCharacters(in: CharacterSet(charactersIn: "。！")).hasSuffix("吗")
    }
}

struct VoiceWindow {
    private(set) var started = false
    private var deadline: ContinuousClock.Instant?
    var active: Bool { started && (deadline == nil || allowsBackground()) }
    mutating func start(background: Bool, now: ContinuousClock.Instant = .now) {
        started = true
        deadline = background ? now.advanced(by: .seconds(600)) : nil
    }
    func allowsBackground(at now: ContinuousClock.Instant = .now) -> Bool {
        guard let deadline else { return false }
        return started && now < deadline
    }
}

func answerCaption(_ text: String, display: Bool) -> String? {
    guard display else { return nil }
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : String(value.prefix(120))
}

#if os(iOS)
import SwiftUI

@MainActor final class GlassesInteraction: ObservableObject {
    let supported: Bool
    @Published var questions = false
    @Published var background = false
    @Published var phoneDisplay = false
    @Published var window = VoiceWindow()

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        supported = Host523Identity.matches(info) && info["CFBundleVersion"] as? String == "586"
    }
}

struct InteractionScreen: View {
    @ObservedObject var interaction: GlassesInteraction
    @ObservedObject var voice: VoiceResults
    var body: some View {
        Form {
            Section {
                LabeledContent("眼镜语音", value: interaction.window.started ? "已开启" : "未开启")
                Toggle("普通提问也发给模型", isOn: $interaction.questions)
                Toggle("后台接收明确口令（10 分钟）", isOn: $interaction.background)
            } header: { Text("语音分流") } footer: {
                Text("先在这里选择，再从 Turbo 菜单开启眼镜语音。更改分流请先关闭本次语音。普通提问仅在前台按问句特征识别，可能误判，官方也可能回答。后台仅限未锁屏时的“问模型”和查库口令，需系统继续投递。")
            }.disabled(interaction.window.started)
            Section {
                Toggle("手机问答自动上镜", isOn: $interaction.phoneDisplay)
            } header: { Text("模型与查库结果") } footer: {
                Text("临时字幕需另行开启。前台语音回答会自动上镜，近距监控优先。设置仅在本次应用运行中有效。")
            }
            if !voice.message.isEmpty {
                Section("最近一次语音结果") { Text(verbatim: voice.message).textSelection(.enabled) }
            }
        }.navigationTitle("眼镜交互")
    }
}
#endif
