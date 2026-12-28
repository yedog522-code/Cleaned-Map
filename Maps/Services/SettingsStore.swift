import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    private let sourceKey = "maps.dataSource"
    private let uiStyleKey = "maps.uiStyle"
    private let autoZoomKey = "maps.navigationAutoZoom"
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

    private(set) var amapWebKey: String

    func setAMapKey(_ key: String) {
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
        if hasAMapKey {
            return "已配置高德 Web 服务 Key"
        }
        return "尚未填写高德 Key"
    }

    init(defaults: UserDefaults = .standard, keychainAccount: String? = "amap.webServiceAPIKey") {
        self.defaults = defaults
        self.keychainAccount = keychainAccount
        navigationAutoZoom = defaults.object(forKey: autoZoomKey) as? Bool ?? true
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
        amapWebKey = keychainAccount.flatMap { KeychainStore.get(account: $0) } ?? ""
        // Older versions also wrote a redundant plaintext copy here.
        defaults.removeObject(forKey: "maps.amapWebKey.present")
    }
}
