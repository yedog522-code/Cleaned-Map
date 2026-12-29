import SwiftUI

struct ProfileSettingsView: View {
    @Bindable var session: MapSession
    @Environment(\.dismiss) private var dismiss
    @State private var draftKey = ""
    @State private var revealKey = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SettingsAppHeader(build: AppBuildRevision.current)
                        .padding(.vertical, 6)
                }

                Section {
                    ForEach(UIStyle.allCases) { style in
                        choiceRow(
                            title: style.title, subtitle: style.subtitle, symbol: style.symbolName,
                            selected: session.settings.uiStyle == style
                        ) {
                            session.settings.uiStyle = style
                        }
                    }
                } header: {
                    Text("界面风格")
                } footer: {
                    Text("切换后立即生效。较早的系统使用自定义玻璃效果。")
                }

                Section {
                    Picker("导航视角", selection: Binding(
                        get: { session.navigationPerspective },
                        set: { session.setNavigationPerspective($0) }
                    )) {
                        ForEach(NavigationMapPerspective.allCases) { perspective in
                            Text(perspective.title).tag(perspective)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("导航视角")
                } footer: {
                    Text("打开地图时使用 2D。开始导航时切换到所选视角。")
                }

                Section {
                    ForEach(MapDataSource.allCases) { source in
                        choiceRow(
                            title: source.title, subtitle: source.subtitle, symbol: source.symbolName,
                            selected: session.settings.dataSource == source
                        ) {
                            session.setDataSource(source)
                        }
                    }
                } header: {
                    Text("地图数据源")
                } footer: {
                    Text("底图始终由 Apple MapKit 绘制。数据源用于搜索、地址解析和路线规划。")
                }

                Section {
                    HStack {
                        Image(systemName: session.settings.hasAMapKey ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(session.settings.hasAMapKey ? .green : .orange)
                        Text(session.settings.amapKeyStatusText)
                        Spacer()
                    }

                    if revealKey {
                        TextField("粘贴高德 Web 服务 API Key", text: $draftKey)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    } else {
                        SecureField("粘贴高德 Web 服务 API Key", text: $draftKey)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    Toggle("显示 Key", isOn: $revealKey)

                    Button("保存 Key") {
                        session.setAMapKey(draftKey)
                    }

                    if session.settings.hasAMapKey {
                        Button("清除 Key", role: .destructive) {
                            draftKey = ""
                            session.setAMapKey("")
                        }
                    }
                } header: {
                    Text("高德 Web 服务 API Key")
                } footer: {
                    Text("Key 保存在本机钥匙串中。也可在 AMapConfig.webServiceAPIKey 常量中填写。请在高德开放平台创建「Web服务」类型 Key。未填写时，Apple 原生 MapKit 仍可完整使用。")
                }

                Section {
                    Link("申请高德 Key", destination: AMapConfig.applyKeyURL)
                    Link("Web 服务 API 文档", destination: AMapConfig.webServiceDocsURL)
                    LabeledContent("iOS SDK Key 预留") {
                        Text(AMapConfig.iosSDKAPIKey.isEmpty ? "未配置" : "已配置")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("高德接入说明")
                } footer: {
                    Text("后续如接入高德 iOS SDK，可使用 AMapConfig.iosSDKAPIKey。当前版本仅使用 Web 服务，不依赖第三方 SDK。")
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 12, for: .scrollContent)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(session.settings.uiStyle.isLiquidGlass ? .hidden : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await session.settings.waitForAMapKey()
                guard !Task.isCancelled, draftKey.isEmpty else { return }
                draftKey = session.settings.amapWebKey
            }
        }
    }

    private func choiceRow(
        title: String, subtitle: String, symbol: String,
        selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(MapsTheme.blue)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(MapsTheme.blue)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsAppHeader: View {
    let build: AppBuildRevision?
    @Environment(\.mapsUIStyle) private var style
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                iconAndTitle.fixedSize()
                Spacer(minLength: 0)
                revisionLabel.fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) {
                iconAndTitle
                revisionLabel
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var iconAndTitle: some View {
        HStack(spacing: 14) {
            appIcon.accessibilityHidden(true)
            title
        }
    }

    @ViewBuilder private var appIcon: some View {
        let image = Image("SettingsAppIcon").resizable().frame(width: 48, height: 48)
        if style.isLiquidGlass, #available(iOS 26.0, *) {
            image.clipShape(ConcentricRectangle(corners: .concentric(minimum: 12), isUniform: true))
        } else {
            image.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("地图")
                .font(.title3.weight(.semibold))
            if let version {
                Text(build?.hasLocalChanges == true ? "版本 \(version) · 含本地修改" : "版本 \(version)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var revisionLabel: some View {
        if let build {
            HStack(spacing: 6) {
                Text("Git")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(verbatim: build.revision)
                    .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                    .textSelection(.enabled)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(.quaternary, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Git 版本 \(build.revision.map(String.init).joined(separator: " "))")
        } else {
            Text("本地构建")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
