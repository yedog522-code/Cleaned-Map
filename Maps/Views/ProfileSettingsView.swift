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
                    Text(L10n.uiStyle)
                } footer: {
                    Text(L10n.uiStyleFooter)
                }

                Section {
                    Picker(L10n.navigationPerspective, selection: Binding(
                        get: { session.navigationPerspective },
                        set: { session.setNavigationPerspective($0) }
                    )) {
                        ForEach(NavigationMapPerspective.allCases) { perspective in
                            Text(perspective.title).tag(perspective)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(L10n.navigationPerspective)
                } footer: {
                    Text(L10n.navigationPerspectiveFooter)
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
                    Text(L10n.mapDataSource)
                } footer: {
                    Text(L10n.mapDataSourceFooter)
                }

                Section {
                    HStack {
                        Image(systemName: session.settings.hasAMapKey ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(session.settings.hasAMapKey ? .green : .orange)
                        Text(session.settings.amapKeyStatusText)
                        Spacer()
                    }

                    if revealKey {
                        TextField(L10n.pasteAMapKey, text: $draftKey)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    } else {
                        SecureField(L10n.pasteAMapKey, text: $draftKey)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    Toggle(L10n.showKey, isOn: $revealKey)

                    Button(L10n.saveKey) {
                        session.setAMapKey(draftKey)
                    }

                    if session.settings.hasAMapKey {
                        Button(L10n.clearKey, role: .destructive) {
                            draftKey = ""
                            session.setAMapKey("")
                        }
                    }
                } header: {
                    Text(L10n.amapWebKeyHeader)
                } footer: {
                    Text(L10n.amapKeyFooter)
                }

                Section {
                    Link(L10n.applyAMapKey, destination: AMapConfig.applyKeyURL)
                    Link(L10n.webServiceAPIDocs, destination: AMapConfig.webServiceDocsURL)
                    LabeledContent(L10n.iosSDKKeyReserved) {
                        Text(AMapConfig.iosSDKAPIKey.isEmpty ? L10n.notConfigured : L10n.configured)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(L10n.amapIntegration)
                } footer: {
                    Text(L10n.amapIntegrationFooter)
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 12, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.settings)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(session.settings.uiStyle.isLiquidGlass ? .hidden : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.done) { dismiss() }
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
            Text(L10n.appName)
                .font(.title3.weight(.semibold))
            if let version {
                Text(build?.hasLocalChanges == true ? L10n.versionWithLocalChanges(version) : L10n.version(version))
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
            .accessibilityLabel(L10n.gitRevision(build.revision.map(String.init).joined(separator: " ")))
        } else {
            Text(L10n.localBuild)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
