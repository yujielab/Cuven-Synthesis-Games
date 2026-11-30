import MergeCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var nickname = ""
    @State private var serverOK: Bool?

    /// "1.0.0 (build 34)": the build number is the CI run that made the IPA.
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "1.0"
        guard let build = info["CFBundleVersion"] as? String, build != "1" else { return short }
        return "\(short) (build \(build))"
    }

    var body: some View {
        Form {
            Section("玩家") {
                LabeledContent("昵称") {
                    TextField("昵称", text: $nickname)
                        .multilineTextAlignment(.trailing)
                        .onSubmit { save() }
                        .submitLabel(.done)
                }
                LabeledContent("段位", value: Rank.title(xp: app.profile.xp))
                LabeledContent("经验", value: "\(app.profile.xp)")
            }
            Section("声音与震动") {
                Toggle("音效", isOn: Binding(get: { app.settings.sound }, set: { v in app.updateSettings { $0.sound = v } }))
                Toggle("背景音乐", isOn: Binding(get: { app.settings.music }, set: { v in app.updateSettings { $0.music = v } }))
                Toggle("震动反馈", isOn: Binding(get: { app.settings.haptics }, set: { v in app.updateSettings { $0.haptics = v } }))
                Toggle("温柔模式（关闭危险心跳）", isOn: Binding(get: { app.settings.gentle }, set: { v in app.updateSettings { $0.gentle = v } }))
            }
            Section {
                Toggle("显示等级数字", isOn: Binding(get: { app.settings.tierNumbers }, set: { v in app.updateSettings { $0.tierNumbers = v } }))
            } header: {
                Text("显示")
            } footer: {
                Text("在每个角色脚边标出它的等级数字，一眼看出谁和谁能合成。")
            }
            Section("联机") {
                HStack {
                    Text("服务器")
                    Spacer()
                    switch serverOK {
                    case .none: ProgressView()
                    case .some(true): Label("正常", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .some(false): Label("无法连接", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    }
                }
            }
            Section("帮助") {
                Button("重新查看玩法说明") { app.showTutorial = true }
            }
            Section {
                Text("角色图片由玩家提供，仅供个人娱乐。所有音乐、音效与特效均为程序生成。")
                    .font(.footnote).foregroundStyle(.secondary)
                LabeledContent("版本", value: Self.version)
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlayfulBackground())
        .navigationTitle("设置")
        .onAppear { nickname = app.nickname }
        .onDisappear { save() }
        .task { await checkServer() }
    }

    private func save() {
        let n = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        app.updateProfile { $0.nickname = String(n.prefix(12)) }
    }

    private func checkServer() async {
        guard let url = URL(string: app.settings.serverURL + "/api/health") else { serverOK = false; return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        if let (_, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 {
            serverOK = true
        } else {
            serverOK = false
        }
    }
}
