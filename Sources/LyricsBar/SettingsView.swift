import AppKit
import SwiftUI
import Observation
import LyricsCore

/// View-local state lives here: the Command Line Tools toolchain has no SwiftUI macro plugin, so @State is unavailable.
@MainActor @Observable
final class SettingsState {
    var launchAtLogin = LaunchAtLogin.isEnabled
}

struct SettingsView: View {
    let model: AppModel
    @Bindable var settings: AppSettings
    @Bindable var state: SettingsState
    private let families = NSFontManager.shared.availableFontFamilies


    var body: some View {
        Form {
            Section("状态栏歌词") {
                Picker("字体", selection: $settings.fontName) {
                    Text("系统字体").tag("")
                    Divider()
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                LabeledContent("字号") {
                    HStack {
                        Slider(value: $settings.fontSize, in: AppSettings.fontSizeRange, step: 1)
                        Text("\(Int(settings.fontSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("宽度") {
                    HStack {
                        Slider(value: $settings.width, in: AppSettings.widthRange, step: 10)
                        Text("\(Int(settings.width))").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle("悬停显示播放控制", isOn: $settings.hoverControls)
                Text("“翻译+原文”模式下状态栏显示两行，字号固定为 9 pt。").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("开机启动", isOn: $state.launchAtLogin)
                    .onChange(of: state.launchAtLogin) { _, on in
                        if !LaunchAtLogin.set(on) { state.launchAtLogin = LaunchAtLogin.isEnabled }
                    }
                Button("退出 LyricsBar") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
