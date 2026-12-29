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
                        Button {
                            session.settings.uiStyle = style
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: style.symbolName)
                                    .foregroundStyle(MapsTheme.blue)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(style.title)
                                        .foregroundStyle(.primary)
                                    Text(style.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if session.settings.uiStyle == style {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(MapsTheme.blue)
                                }
                            }
                        }
                    }
                } header: {
                    Text("界面风格")
                } footer: {
                    Text("切换后立即生效，无需重新启动。iOS 27 液态玻璃为默认风格；在 iOS 18–25 上会使用高完成度的自定义液态玻璃效果。")
                }

                Section {
                    ForEach(MapDataSource.allCases) { source in
                        Button {
                            session.setDataSource(source)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: source.symbolName)
                                    .foregroundStyle(MapsTheme.blue)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(source.title)
                                        .foregroundStyle(.primary)
                                    Text(source.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if session.settings.dataSource == source {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(MapsTheme.blue)
                                }
                            }
                        }
                    }
                } header: {
                    Text("地图来源 / 数据源")
                } footer: {
                    Text("地图画面始终由 Apple MapKit 绘制。切换数据源会改变搜索、逆地理编码和路线规划所使用的服务。")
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
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(session.settings.uiStyle.isLiquidGlass ? .hidden : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                draftKey = session.settings.amapWebKey
            }
        }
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
