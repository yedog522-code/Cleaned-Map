import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    private let sourceKey = "maps.dataSource"
    private let uiStyleKey = "maps.uiStyle"
    private let autoZoomKey = "maps.navigationAutoZoom"
    private let perspectiveKey = "maps.navigationPerspective"
    private let defaults: UserDefaults
    private let keychainAccount: String?

    var dataSource: MapDataSource {
        didSet { defaults.set(dataSource.rawValue, forKey: sourceKey) }
    }

    /// Persisted with the same UserDefaults store used by `@AppStorage("maps.uiStyle")`.
    var uiStyle: UIStyle {
        didSet { defaults.set(uiStyle.rawValue, forKey: uiStyleKey) }
    }

    var navigationAutoZoom: Bool {
        didSet { defaults.set(navigationAutoZoom, forKey: autoZoomKey) }
    }

    var navigationPerspective: NavigationMapPerspective {
        didSet { defaults.set(navigationPerspective.rawValue, forKey: perspectiveKey) }
    }

    private(set) var amapWebKey = ""
    private var keyRestore: Task<Void, Never>?
    var isRestoringAMapKey: Bool { keyRestore != nil }

    // Only AMap requests need the result. MapKit and the initial UI can proceed.
    @discardableResult
    func restoreAMapKey(using read: @escaping @Sendable () -> String?) -> Task<Void, Never> {
        keyRestore?.cancel()
        let lookup = Task.detached(priority: .userInitiated) { read() }
        let restore = Task { [weak self] in
            let value = await lookup.value
            guard let self, !Task.isCancelled else { return }
            self.amapWebKey = value ?? ""
            self.keyRestore = nil
        }
        keyRestore = restore
        return restore
    }

    func waitForAMapKey() async {
        await keyRestore?.value
    }

    func setAMapKey(_ key: String) {
        // A late startup read must never undo a manual save or removal.
        keyRestore?.cancel()
        keyRestore = nil
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if let keychainAccount { KeychainStore.set(trimmed, account: keychainAccount) }
        amapWebKey = trimmed
    }

    var resolvedAMapKey: String {
        let stored = amapWebKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stored.isEmpty { return stored }
        return AMapConfig.webServiceAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasAMapKey: Bool { !resolvedAMapKey.isEmpty }

    var amapKeyStatusText: String {
        if isRestoringAMapKey { return L10n.restoringKeychain }
        if hasAMapKey {
            return L10n.amapKeyConfigured
        }
        return L10n.amapKeyMissing
    }

    init(defaults: UserDefaults = .standard, keychainAccount: String? = "amap.webServiceAPIKey") {
        self.defaults = defaults
        self.keychainAccount = keychainAccount
        navigationAutoZoom = defaults.object(forKey: autoZoomKey) as? Bool ?? true
        navigationPerspective = defaults.string(forKey: perspectiveKey)
            .flatMap(NavigationMapPerspective.init(rawValue:)) ?? .threeD
        if let raw = defaults.string(forKey: sourceKey),
           let source = MapDataSource(rawValue: raw) {
            dataSource = source
        } else {
            dataSource = .appleMapKit
        }
        if let raw = defaults.string(forKey: uiStyleKey),
           let style = UIStyle(rawValue: raw) {
            uiStyle = style
        } else {
            uiStyle = .liquidGlass27
            defaults.set(UIStyle.liquidGlass27.rawValue, forKey: uiStyleKey)
        }
        if let keychainAccount {
            restoreAMapKey { KeychainStore.get(account: keychainAccount) }
        }
        // Older versions also wrote a redundant plaintext copy here.
        defaults.removeObject(forKey: "maps.amapWebKey.present")
    }
}

/// The revision is captured when the app is built, including for offline installs.
struct AppBuildRevision: Decodable {
    let revision: String
    let hasLocalChanges: Bool

    static let current: AppBuildRevision? = {
        guard let url = Bundle.main.url(forResource: "MapsGitRevision", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }()

    static func decode(_ data: Data) -> AppBuildRevision? {
        guard let build = try? JSONDecoder().decode(Self.self, from: data),
              build.revision.utf8.count == 6,
              build.revision.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return build
    }
}
