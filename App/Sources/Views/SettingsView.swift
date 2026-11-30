import MergeCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var nickname = ""
    @State private var serverOK: Bool?
    /// The rank meter fills from empty once the screen has zoomed open (as on home).
    @State private var meterIn = false

    /// "1.0.0 (build 34)": the build number is the CI run that made the IPA.
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "1.0"
        guard let build = info["CFBundleVersion"] as? String, build != "1" else { return short }
        return "\(short) (build \(build))"
    }

    var body: some View {
        Form {
            Section {
                profileCard
                    .listRowBackground(Color.white.opacity(0.75))
            }
            Section("玩家") {
                LabeledContent {
                    TextField("昵称", text: $nickname)
                        .multilineTextAlignment(.trailing)
                        .onSubmit { save() }
                        .submitLabel(.done)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                } label: {
                    SettingLabel(title: "昵称", icon: "person.fill", tint: Color(hex: 0xFF8A3D))
                }
            }
            Section("声音与震动") {
                Toggle(isOn: Binding(get: { app.settings.sound }, set: { v in change { $0.sound = v } })) {
                    SettingLabel(title: "音效", icon: "speaker.wave.2.fill", offIcon: "speaker.slash.fill",
                                 tint: Color(hex: 0xFF7A59), on: app.settings.sound)
                }
                Toggle(isOn: Binding(get: { app.settings.music }, set: { v in change { $0.music = v } })) {
                    SettingLabel(title: "背景音乐", icon: "music.note", tint: Color(hex: 0xFF5FA2), on: app.settings.music)
                }
                Toggle(isOn: Binding(get: { app.settings.haptics }, set: { v in change { $0.haptics = v } })) {
                    SettingLabel(title: "震动反馈", icon: "iphone.radiowaves.left.and.right", offIcon: "iphone.slash",
                                 tint: Color(hex: 0x8F7BEA), on: app.settings.haptics)
                }
                Toggle(isOn: Binding(get: { app.settings.gentle }, set: { v in change { $0.gentle = v } })) {
                    SettingLabel(title: "温柔模式（关闭危险心跳）", icon: "heart.fill", tint: Theme.leaf, on: app.settings.gentle)
                }
            }
            Section {
                Toggle(isOn: Binding(get: { app.settings.tierNumbers }, set: { v in change { $0.tierNumbers = v } })) {
                    SettingLabel(title: "显示等级数字", icon: "number", tint: Color(hex: 0x4CB6E8), on: app.settings.tierNumbers)
                }
            } header: {
                Text("显示")
            } footer: {
                Text("在每个角色脚边标出它的等级数字，一眼看出谁和谁能合成。")
            }
            Section("联机") {
                HStack {
                    SettingLabel(title: "服务器", icon: "network", tint: Color(hex: 0x45B5D6))
                    Spacer()
                    serverStatus
                }
            }
            Section("帮助") {
                Button {
                    SoundEngine.shared.tap()
                    app.showTutorial = true
                } label: {
                    HStack {
                        SettingLabel(title: "重新查看玩法说明", icon: "questionmark", tint: Theme.accent)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.ink.opacity(0.3))
                    }
                }
            }
            Section {
                Text("角色图片由玩家提供，仅供个人娱乐。所有音乐、音效与特效均为程序生成。")
                    .font(.footnote).foregroundStyle(.secondary)
                LabeledContent("版本", value: Self.version)
            }
        }
        // The app's rounded type for everything the form draws itself (section headers,
        // footers, the version row), so it matches the rest of the app.
        .fontDesign(.rounded)
        .tint(Theme.accent)
        .scrollContentBackground(.hidden)
        .background(PlayfulBackground())
        .navigationTitle("设置")
        .onAppear { nickname = app.nickname }
        .onDisappear { save() }
        .task { await checkServer() }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            meterIn = true
        }
    }

    /// The player's crown (the set they played last) as a 3D figure, name, rank and XP.
    private var profileCard: some View {
        let xp = app.profile.xp
        return HStack(spacing: 14) {
            if let crown = Catalog.shared.crown(of: app.profile.lastSet) {
                Character3DView(crown, interactive: true, autoSpin: true)
                    .frame(width: 84, height: 84)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(app.nickname)
                    .font(.system(size: 19, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                Text(Rank.title(xp: xp))
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.success)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.leaf.opacity(0.16)))
                MeterBar(value: meterIn ? Rank.progress(xp: xp) : 0, color: Theme.leaf, height: 8)
                HStack(spacing: 4) {
                    Text("经验")
                    CountUpText(value: xp, font: .system(size: 12, weight: .heavy, design: .rounded),
                                color: Theme.ink.opacity(0.8))
                    Text(Rank.toNext(xp: xp).map { "· 再获得 \($0) 经验升级" } ?? "· 已达到最高段位")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.6))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var serverStatus: some View {
        switch serverOK {
        case .none:
            ProgressView()
        case .some(true):
            Label("正常", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
                .transition(.scale.combined(with: .opacity))
        case .some(false):
            HStack(spacing: 10) {
                Label("无法连接", systemImage: "xmark.circle.fill")
                    .foregroundStyle(Theme.danger)
                Button("重试") {
                    SoundEngine.shared.tap()
                    withAnimation(Theme.Motion.snappy) { serverOK = nil }
                    Task { await checkServer() }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 14, weight: .bold, design: .rounded))
            }
            .transition(.scale.combined(with: .opacity))
        }
    }

    /// Saves a setting with a tick of feedback (the haptic follows the new setting).
    private func change(_ edit: (inout Settings) -> Void) {
        app.updateSettings(edit)
        SoundEngine.shared.tap()
        Haptics.shared.select()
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
        let ok: Bool
        if let (_, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 {
            ok = true
        } else {
            ok = false
        }
        withAnimation(Theme.Motion.bouncy) { serverOK = ok }
    }
}

/// A settings row title with a small tinted symbol tile, as in the system Settings app. For a
/// toggle (`on` given), the tile follows the switch: switched off it fades to a soft grey (and
/// swaps to its "off" symbol, if it has one); switched back on it takes its colour back, and a
/// symbol without an "off" form gives one small bounce.
private struct SettingLabel: View {
    let title: String
    let icon: String
    var offIcon: String? = nil
    let tint: Color
    var on: Bool? = nil
    @State private var bounces = 0

    var body: some View {
        let lit = on ?? true
        let tile = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 12) {
            Image(systemName: lit ? icon : (offIcon ?? icon))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: bounces)
                .frame(width: 30, height: 30)
                .background {
                    tile.fill(lit ? tint : Theme.ink.opacity(0.28))
                        .overlay(tile.fill(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0)],
                                                          startPoint: .top, endPoint: .bottom)))
                }
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.ink)
        }
        .animation(Theme.Motion.snappy, value: lit)
        .onChange(of: lit) { _, now in
            if now && offIcon == nil { bounces += 1 }
        }
    }
}
