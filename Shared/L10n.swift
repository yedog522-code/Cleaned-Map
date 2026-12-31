import Foundation

/// App language follows the system. Chinese stays on the current copy; every
/// other language, including English, uses the English interface.
enum AppLanguage: String, Equatable {
    case chinese
    case english

    static func resolve(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        guard let first = preferredLanguages.first?.lowercased() else { return .chinese }
        if first.hasPrefix("zh") { return .chinese }
        return .english
    }
}

enum L10n {
    /// Tests can pin a language. Production reads the system language.
    nonisolated(unsafe) static var languageOverride: AppLanguage?

    static var language: AppLanguage {
        if let languageOverride { return languageOverride }
        // Existing unit tests assert the original Chinese copy. Pin that language
        // while XCTest is running unless a test overrides it.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return .chinese
        }
        return AppLanguage.resolve()
    }

    static var locale: Locale {
        language == .chinese ? Locale(identifier: "zh_CN") : Locale(identifier: "en_US")
    }

    static func t(_ chinese: String, _ english: String) -> String {
        language == .chinese ? chinese : english
    }

    // MARK: - App chrome

    static var appName: String { t("地图", "Maps") }
    static var openingMap: String { t("正在打开地图…", "Opening Maps…") }
    static var searchMaps: String { t("搜索地图", "Search Maps") }
    static var profileAndSettings: String { t("个人资料与设置", "Profile and Settings") }
    static var mapStyle: String { t("地图样式", "Map Style") }
    static var locate: String { t("定位", "Location") }
    static var returnToCurrentLocation: String { t("回到当前位置", "Return to Current Location") }
    static var currentHeading: String { t("当前位置朝向", "Current heading") }
    static var amapShort: String { t("高德", "AMap") }
    static func currentMapSource(_ title: String) -> String {
        t("当前地图来源 \(title)", "Current map source \(title)")
    }

    // MARK: - Search and home

    static var favorites: String { t("收藏", "Favorites") }
    static var recentSearches: String { t("最近搜索", "Recent Searches") }
    static var clear: String { t("清除", "Clear") }
    static var searchHint: String {
        t("搜索地点、餐厅或地址，也可以点选上方分类。", "Search for places, restaurants, or addresses, or tap a category above.")
    }
    static func searchingFor(_ query: String) -> String {
        t("正在查找 “\(query)”", "Searching for “\(query)”")
    }
    static var noSuggestions: String {
        t("暂无搜索建议，可以直接搜索。", "No suggestions yet. You can search directly.")
    }
    static func searchFor(_ query: String) -> String {
        t("搜索 “\(query)”", "Search for “\(query)”")
    }
    static var searching: String { t("正在搜索…", "Searching…") }
    static var searchResults: String { t("搜索结果", "Search Results") }
    static var done: String { t("完成", "Done") }
    static var retry: String { t("重试", "Retry") }
    static var placeFallback: String { t("地点", "Place") }
    static var unnamedPlace: String { t("未命名地点", "Unnamed Place") }
    static var droppedPin: String { t("地图选点", "Dropped Pin") }
    static var currentLocation: String { t("当前位置", "Current Location") }
    static var mapCenter: String { t("地图中心", "Map Center") }

    // MARK: - Place details

    static var directions: String { t("路线", "Directions") }
    static var saved: String { t("已收藏", "Saved") }
    static var save: String { t("收藏", "Save") }
    static var share: String { t("分享", "Share") }
    static var call: String { t("呼叫", "Call") }
    static var website: String { t("网站", "Website") }
    static var noPlaceSelected: String { t("未选择地点", "No place selected") }
    static var back: String { t("返回", "Back") }

    // MARK: - Directions

    static var end: String { t("结束", "End") }
    static var myLocation: String { t("我的位置", "My Location") }
    static var destination: String { t("目的地", "Destination") }
    static var travelMode: String { t("出行方式", "Travel Mode") }
    static var planningRoute: String { t("正在规划路线…", "Planning route…") }
    static var startNavigation: String { t("开始导航", "Start") }
    static var noRouteAvailable: String { t("暂无可用路线", "No routes available") }
    static var viewTransitInAppleMaps: String { t("在 Apple 地图中查看公交", "View Transit in Apple Maps") }
    static var enterAMapKeyForTransit: String {
        t("填写高德 Key 以显示公交路线", "Enter an AMap Key to Show Transit Routes")
    }
    static func walkingDistance(_ distance: String) -> String {
        t("步行 \(distance)", "Walk \(distance)")
    }
    static var noTransfer: String { t("无需换乘", "No transfer") }
    static func transfers(_ count: Int) -> String {
        t("换乘 \(count) 次", count == 1 ? "1 transfer" : "\(count) transfers")
    }
    static func departsAt(_ clock: String) -> String {
        t("出发 \(clock)", "Departs \(clock)")
    }

    // MARK: - Navigation

    static func arriveAt(_ clock: String) -> String {
        t("到达 \(clock)", "Arrive \(clock)")
    }
    static var offRouteWatchSigns: String {
        t("已偏离原路线，请留意道路标志", "You are off the route. Follow road signs.")
    }
    static var arrivedAtDestination: String { t("到达目的地", "Arrived at destination") }
    static var continueOnRoute: String { t("沿路线继续前行", "Continue on the route") }
    static var follow: String { t("跟随", "Follow") }
    static var overview: String { t("全览", "Overview") }
    static var resumeNavigationFollow: String { t("恢复导航跟随", "Resume navigation follow") }
    static var navigationOverview: String { t("导航全览", "Navigation overview") }
    static var details: String { t("详情", "Details") }
    static var routeDetails: String { t("路线详情", "Route Details") }
    static var endNavigation: String { t("结束导航", "End") }
    static var routesHiddenTraffic: String {
        t("已隐藏路线，查看底图路况", "Routes hidden. Showing map traffic.")
    }
    static var currentRoute: String { t("当前路线", "Current Route") }
    static func routeNumber(_ index: Int, name: String) -> String {
        t("路线 \(index)  ·  \(name)", "Route \(index)  ·  \(name)")
    }
    static var traffic: String { t("路况", "Traffic") }
    static var restoreRouteDisplay: String { t("恢复路线显示", "Show routes again") }
    static var hideRoutesShowTraffic: String { t("隐藏路线查看底图路况", "Hide routes and show map traffic") }
    static var autoZoom: String { t("自动缩放", "Auto Zoom") }
    static var close: String { t("关闭", "Close") }
    static var headingChoice: String { t("朝向选择", "Heading") }
    static var mapTurnsWithTravel: String { t("地图随行进方向转动", "The map turns with your direction of travel") }
    static var mapAlwaysNorthUp: String { t("地图始终保持北向上", "The map always stays north-up") }
    static var perspectiveChoice: String { t("视角选择", "Perspective") }
    static var tripOverview: String { t("行程概览", "Trip Overview") }
    static var remainingTime: String { t("剩余时间", "Time Left") }
    static var remainingDistance: String { t("剩余距离", "Distance Left") }
    static var arrive: String { t("到达", "Arrival") }
    static var routeSteps: String { t("路线步骤", "Steps") }
    static var noRouteSteps: String { t("暂无路线步骤", "No route steps") }
    static var startMarker: String { t("起点", "Start") }
    static var rerouting: String { t("正在重新规划…", "Rerouting…") }
    static var rerouteUnavailable: String { t("暂时无法重新规划", "Unable to reroute right now") }
    static func offRouteStatus(_ status: String) -> String {
        t("偏离路线，\(status)", "Off route, \(status)")
    }
    static var continueForward: String { t("继续前行", "Continue") }

    // MARK: - Frequent places

    static var frequentPlaces: String { t("常用地点", "Frequent Places") }
    static var add: String { t("添加", "Add") }
    static var tapToSet: String { t("点击设置", "Tap to Set") }
    static var change: String { t("更改", "Change") }
    static var remove: String { t("移除", "Remove") }
    static func setSlot(_ title: String) -> String { t("设置\(title)", "Set \(title)") }
    static var nameExampleGym: String { t("名称，例如健身房", "Name, for example Gym") }
    static var name: String { t("名称", "Name") }
    static var searchPlace: String { t("搜索地点", "Search for a Place") }
    static var useCurrentLocation: String { t("使用当前位置", "Use Current Location") }
    static var useMapCenter: String { t("使用地图中心", "Use Map Center") }
    static var frequentPlacesFooter: String {
        t(
            "设置后可在首页常用地点中一键打开。长按已保存的地点可以更改或移除。",
            "After saving, open it from Frequent Places on the home sheet. Touch and hold a saved place to change or remove it."
        )
    }
    static var removeThisFrequentPlace: String { t("移除这个常用地点", "Remove This Frequent Place") }
    static var addFrequentPlace: String { t("添加常用地点", "Add Frequent Place") }
    static var changeFrequentPlace: String { t("更改常用地点", "Change Frequent Place") }
    static func settingAssignment(_ title: String) -> String {
        t("正在设置\(title)", "Setting \(title)")
    }
    static var assignmentHint: String {
        t("搜索并选择一个地点，或使用当前位置 / 地图中心。", "Search and choose a place, or use your current location or the map center.")
    }
    static var cancel: String { t("取消", "Cancel") }
    static var home: String { t("家", "Home") }
    static var work: String { t("公司", "Work") }
    static var school: String { t("学校", "School") }

    // MARK: - Map style

    static var map3D: String { t("三维地图", "3D Map") }
    static var map2D: String { t("二维地图", "2D Map") }
    static var standard: String { t("标准", "Standard") }
    static var driving: String { t("驾车", "Drive") }
    static var walking: String { t("步行", "Walk") }
    static var transit: String { t("公交", "Transit") }
    static var satellite: String { t("卫星", "Satellite") }
    static var alwaysNorthUp: String { t("始终朝北", "Always North Up") }
    static var matchCompass: String { t("始终和指南针方向相同", "Match Compass Heading") }
    static var flatMap: String { t("平面地图", "Flat map") }
    static var tiltedNavigation: String { t("倾斜导航视角", "Tilted navigation view") }

    // MARK: - Settings

    static var settings: String { t("设置", "Settings") }
    static var uiStyle: String { t("界面风格", "UI Style") }
    static var uiStyleFooter: String {
        t("切换后立即生效。较早的系统使用自定义玻璃效果。", "Changes apply immediately. Older systems use a custom glass effect.")
    }
    static var navigationPerspective: String { t("导航视角", "Navigation Perspective") }
    static var navigationPerspectiveFooter: String {
        t("打开地图时使用 2D。开始导航时切换到所选视角。", "The map opens in 2D. Starting navigation switches to the selected perspective.")
    }
    static var mapDataSource: String { t("地图数据源", "Map Data Source") }
    static var mapDataSourceFooter: String {
        t("底图始终由 Apple MapKit 绘制。数据源用于搜索、地址解析和路线规划。", "The map canvas is always drawn by Apple MapKit. The data source is used for search, reverse geocoding, and routing.")
    }
    static var pasteAMapKey: String { t("粘贴高德 Web 服务 API Key", "Paste AMap Web Service API Key") }
    static var showKey: String { t("显示 Key", "Show Key") }
    static var saveKey: String { t("保存 Key", "Save Key") }
    static var clearKey: String { t("清除 Key", "Clear Key") }
    static var amapWebKeyHeader: String { t("高德 Web 服务 API Key", "AMap Web Service API Key") }
    static var amapKeyFooter: String {
        t(
            "Key 保存在本机钥匙串中。也可在 AMapConfig.webServiceAPIKey 常量中填写。请在高德开放平台创建「Web服务」类型 Key。未填写时，Apple 原生 MapKit 仍可完整使用。",
            "The key is stored in the on-device Keychain. You can also set AMapConfig.webServiceAPIKey. Create a Web Service key on the AMap Open Platform. Apple MapKit still works fully without a key."
        )
    }
    static var applyAMapKey: String { t("申请高德 Key", "Apply for an AMap Key") }
    static var webServiceAPIDocs: String { t("Web 服务 API 文档", "Web Service API Docs") }
    static var iosSDKKeyReserved: String { t("iOS SDK Key 预留", "iOS SDK Key Reserved") }
    static var notConfigured: String { t("未配置", "Not Set") }
    static var configured: String { t("已配置", "Configured") }
    static var amapIntegration: String { t("高德接入说明", "AMap Integration") }
    static var amapIntegrationFooter: String {
        t(
            "后续如接入高德 iOS SDK，可使用 AMapConfig.iosSDKAPIKey。当前版本仅使用 Web 服务，不依赖第三方 SDK。",
            "A future AMap iOS SDK integration can use AMapConfig.iosSDKAPIKey. This version uses only the Web Service and does not depend on a third-party SDK."
        )
    }
    static var liquidGlass27: String { t("iOS 27 液态玻璃", "iOS 27 Liquid Glass") }
    static var classic18Subtitle: String {
        t("经典磨砂材质、分组圆角控件、贴底卡片", "Classic frosted material, grouped rounded controls, and a docked sheet")
    }
    static var liquidGlass27Subtitle: String {
        t("悬浮玻璃胶囊、高光描边、同心圆角搜索卡片", "Floating glass capsules, specular borders, and a concentric search sheet")
    }
    static var appleNativeMapKit: String { t("Apple 原生 MapKit", "Apple Native MapKit") }
    static var amapTitle: String { t("高德地图（AMap）", "AMap") }
    static var appleMapKitSubtitle: String {
        t("默认数据源，无需配置即可搜索与规划路线", "Default source. Search and routing work without extra setup.")
    }
    static var amapSubtitle: String {
        t("使用高德 Web 服务进行搜索、逆地理编码与路径规划", "Uses AMap Web Service for search, reverse geocoding, and routing")
    }
    static var restoringKeychain: String { t("正在读取本机钥匙串…", "Reading the on-device Keychain…") }
    static var amapKeyConfigured: String { t("已配置高德 Web 服务 Key", "AMap Web Service Key is configured") }
    static var amapKeyMissing: String { t("尚未填写高德 Key", "AMap Key is not set") }
    static func version(_ version: String) -> String { t("版本 \(version)", "Version \(version)") }
    static func versionWithLocalChanges(_ version: String) -> String {
        t("版本 \(version) · 含本地修改", "Version \(version) · Local changes")
    }
    static func gitRevision(_ spoken: String) -> String {
        t("Git 版本 \(spoken)", "Git revision \(spoken)")
    }
    static var localBuild: String { t("本地构建", "Local Build") }

    // MARK: - Banners and errors

    static var fetchingLocation: String { t("正在获取当前位置…", "Getting current location…") }
    static var reselectRouteAfterFix: String {
        t("定位更新后请重新选择路线。", "Choose the route again after location updates.")
    }
    static var passedForkCheckingRoutes: String {
        t("已驶过分岔口，正在检查可用路线。", "You passed the fork. Checking available routes.")
    }
    static var locationDeniedCannotUseCurrent: String {
        t("定位权限未开启，无法使用当前位置。", "Location access is off, so the current location cannot be used.")
    }
    static var cannotReadMapCenter: String {
        t("暂时无法读取地图中心，请移动地图后重试。", "Unable to read the map center. Move the map and try again.")
    }
    static func assignedSlot(_ slot: String, place: String) -> String {
        t("已将\(slot)设为\(place)", "Set \(slot) to \(place)")
    }
    static var addedFrequentPlace: String { t("已添加常用地点", "Frequent place added") }
    static var updatedFrequentPlace: String { t("已更新常用地点", "Frequent place updated") }
    static var locationUnavailableRetry: String {
        t("暂时无法获取当前位置，请检查定位信号后重试。", "Unable to get the current location. Check the location signal and try again.")
    }
    static var locationUnavailableThenAutoRoute: String {
        t(
            "暂时无法获取当前位置，请检查定位信号后重试。定位恢复后将自动规划路线。",
            "Unable to get the current location. Check the location signal and try again. Routing will resume when location returns."
        )
    }
    static var amapKeySaved: String { t("高德 Key 已保存到本机", "AMap Key saved on this device") }
    static var amapKeyCleared: String { t("已清除高德 Key", "AMap Key cleared") }
    static func switchedTo(_ title: String) -> String { t("已切换到\(title)", "Switched to \(title)") }
    static var locationDeniedAllowInSettings: String {
        t("定位权限未开启，请在系统设置中允许「地图」使用位置。", "Location access is off. Allow Maps to use your location in Settings.")
    }
    static var allowLocationToShowPosition: String {
        t("请允许地图使用位置，以便显示当前位置。", "Allow Maps to use your location so it can show where you are.")
    }
    static var fetchingLocationThenAutoRoute: String {
        t("正在获取当前位置，定位后将自动规划路线。", "Getting current location. Routing will start when a fix is available.")
    }
    static var allowLocationInSettings: String {
        t("请在系统设置中允许「地图」使用位置。", "Allow Maps to use your location in Settings.")
    }
    static var networkUnavailable: String { t("当前网络不可用，请联网后重试。", "The network is unavailable. Connect and try again.") }
    static var cannotPlanRouteCheckNetwork: String {
        t("暂时无法规划路线，请检查网络后重试。", "Unable to plan a route. Check the network and try again.")
    }
    static var transitETAUnavailable: String {
        t(
            "暂时无法获取公交预计时间。可在 Apple 地图中查看，或填写高德 Key 获取换乘方案。",
            "Unable to get a transit ETA. View it in Apple Maps, or enter an AMap Key for transfer options."
        )
    }
    static var amapTransitUnavailable: String {
        t("高德暂时无法规划公交路线，请稍后重试或在 Apple 地图中查看。", "AMap cannot plan a transit route right now. Try again later or view it in Apple Maps.")
    }
    static var amapNoRoute: String {
        t("高德未找到可用路线，请检查起终点或更换出行方式。", "AMap found no route. Check the start and destination, or change travel mode.")
    }
    static var amapCannotPlanRoute: String {
        t("高德暂时无法规划路线，请稍后重试或更换出行方式。", "AMap cannot plan a route right now. Try again later or change travel mode.")
    }
    static var appleRouteThrottled: String {
        t("Apple 地图路线请求过于频繁，请稍后重试。", "Apple Maps route requests are too frequent. Try again later.")
    }
    static var appleNoRoute: String {
        t("Apple 地图未找到可用路线，请检查起终点或更换出行方式。", "Apple Maps found no route. Check the start and destination, or change travel mode.")
    }
    static var appleCannotPlanInRegion: String {
        t("当前地区 Apple 地图无法规划路线。可在设置中填写高德 Key 后重试。", "Apple Maps cannot plan a route in this region. Enter an AMap Key in Settings and try again.")
    }
    static var cannotPlanRouteRetry: String {
        t("暂时无法规划路线，请检查网络或更换出行方式后重试。", "Unable to plan a route. Check the network or change travel mode and try again.")
    }
    static var transitProvidedByAMap: String { t("公交路线由高德提供", "Transit route provided by AMap") }
    static var routeProvidedByAMap: String { t("路线由高德提供", "Route provided by AMap") }
    static var missingAMapKey: String {
        t(
            "尚未填写高德 Web 服务 API Key。请点击右上角头像，在设置中粘贴 Key。",
            "No AMap Web Service API Key is set. Tap the avatar in the top-right corner and paste the key in Settings."
        )
    }
    static var noSearchResults: String {
        t("没有找到相关地点，请移动地图或换个关键词后重试。", "No matching places. Move the map or try another keyword.")
    }
    static var searchThrottled: String { t("搜索过于频繁，请稍后重试。", "Search is too frequent. Try again later.") }
    static var searchUnavailable: String { t("暂时无法搜索地点，请稍后重试。", "Unable to search for places. Try again later.") }
    static var transitUnavailable: String {
        t(
            "暂时无法规划公交路线。可在 Apple 地图中查看公交，或填写高德 Key 以在应用内显示公交方案。",
            "Unable to plan a transit route. View transit in Apple Maps, or enter an AMap Key to show transit options in the app."
        )
    }
    static var locationUnavailable: String { t("暂时无法获取当前位置", "Unable to get the current location") }
    static var searchServiceUnreachable: String {
        t("暂时无法连接搜索服务，请检查网络后重试。", "Unable to reach the search service. Check the network and try again.")
    }

    // MARK: - Providers

    static var reverseGeocodeFailed: String { t("逆地理编码失败", "Reverse geocoding failed") }
    static var drivingRoutePrefix: String { t("驾车路线", "Driving Route") }
    static var walkingRoutePrefix: String { t("步行路线", "Walking Route") }
    static var cannotDetermineTransitCity: String {
        t("无法确定公交规划所需的城市信息", "Unable to determine the city needed for transit planning")
    }
    static var cannotBuildAMapRequest: String { t("无法构造高德请求", "Unable to build the AMap request") }
    static var amapTooFrequent: String { t("高德接口请求过于频繁，请稍后重试。", "AMap requests are too frequent. Try again later.") }
    static var amapTooFrequentLater: String { t("高德接口请求过于频繁，请稍后再试。", "AMap requests are too frequent. Try again later.") }
    static var amapUnreachable: String { t("高德服务暂时无法连接，请稍后重试。", "Unable to reach AMap. Try again later.") }
    static var amapUnreadable: String { t("高德返回了无法解析的数据", "AMap returned data that could not be read") }
    static var amapInvalidKey: String {
        t("高德 Key 无效，请检查是否为 Web 服务类型的 API Key。", "The AMap Key is invalid. Check that it is a Web Service API Key.")
    }
    static var amapKeyRecycled: String { t("高德 Key 已被回收，请重新申请。", "The AMap Key was recycled. Apply for a new one.") }
    static var amapSignatureFailed: String { t("高德数字签名校验失败。", "AMap signature verification failed.") }
    static var amapServiceUnavailable: String { t("高德服务暂不可用。", "AMap is temporarily unavailable.") }
    static var amapRequestFailed: String {
        t("高德服务暂时无法完成请求，请稍后重试。", "AMap cannot complete the request right now. Try again later.")
    }
    static var amapQuotaExhausted: String { t("高德服务余额已耗尽。", "The AMap quota is exhausted.") }
    static var amapOverseasQuotaExhausted: String { t("高德海外服务余额已耗尽。", "The AMap overseas quota is exhausted.") }
    static var amapServiceExpired: String { t("高德服务已到期。", "The AMap service has expired.") }
    static var amapDailyLimit: String { t("高德 Key 今日调用量已达上限。", "This AMap Key has reached today's call limit.") }
    static var amapAccountDailyLimit: String { t("高德账号今日调用量已达上限。", "This AMap account has reached today's call limit.") }
    static var amapOverseasDailyLimit: String { t("高德海外服务调用量已达上限。", "The AMap overseas call limit has been reached.") }
    static var amapIPLimit: String { t("当前 IP 的高德访问量已达上限。", "This IP has reached the AMap access limit.") }
    static var subway: String { t("地铁", "Subway") }
    static func fareYuan(_ value: Double, fractionDigits: Int) -> String {
        if language == .chinese {
            return fractionDigits == 0
                ? String(format: "票价 %.0f 元", value)
                : String(format: "票价 %.1f 元", value)
        }
        return fractionDigits == 0
            ? String(format: "Fare ¥%.0f", value)
            : String(format: "Fare ¥%.1f", value)
    }
    static func transitRouteNumber(_ index: Int) -> String {
        t("公交路线 \(index)", "Transit Route \(index)")
    }
    static func viaStops(_ count: Int) -> String {
        t("途经 \(count) 站", count == 1 ? "1 stop" : "\(count) stops")
    }
    static func viaAndStops(_ via: String, count: Int) -> String {
        t("\(via) · \(count) 站", "\(via) · \(count == 1 ? "1 stop" : "\(count) stops")")
    }
    static func rideLine(_ name: String) -> String { t("乘坐 \(name)", "Take \(name)") }
    static func rideLineVia(_ name: String, via: String) -> String {
        t("乘坐 \(name)（\(via)）", "Take \(name) (\(via))")
    }
    static func numberedRoute(_ index: Int) -> String { t("路线 \(index)", "Route \(index)") }
    static var transitETAName: String { t("公交预计到达", "Transit ETA") }
    static var appleTransitETAInstruction: String {
        t("Apple 地图可提供该路线的公交方案与到站时间", "Apple Maps can show transit options and arrival times for this trip")
    }
    static var appleTransitETASource: String {
        t(
            "Apple 地图仅提供公交预计时间，完整换乘方案请在 Apple 地图中查看。",
            "Apple Maps only provides a transit ETA. View full transfers in Apple Maps."
        )
    }
    static var appleTransitETAShort: String { t("Apple 公交预计时间", "Apple transit ETA") }

    static func categoryTitle(_ id: String) -> String {
        switch id {
        case "food": return t("美食", "Food")
        case "coffee": return t("咖啡", "Coffee")
        case "park": return t("公园", "Parks")
        case "parking": return t("停车场", "Parking")
        case "gas": return t("加油站", "Gas")
        case "hotel": return t("酒店", "Hotels")
        case "market": return t("超市", "Groceries")
        case "hospital": return t("医院", "Hospitals")
        default: return id
        }
    }

    static func categoryMapKitQuery(_ id: String) -> String {
        switch id {
        case "food": return t("餐厅", "Restaurant")
        case "coffee": return t("咖啡", "Coffee")
        case "park": return t("公园", "Park")
        case "parking": return t("停车场", "Parking")
        case "gas": return t("加油站", "Gas Station")
        case "hotel": return t("酒店", "Hotel")
        case "market": return t("超市", "Grocery")
        case "hospital": return t("医院", "Hospital")
        default: return id
        }
    }

    static func poiCategory(_ raw: String) -> String? {
        switch raw {
        case "restaurant": return t("餐厅", "Restaurant")
        case "cafe": return t("咖啡", "Cafe")
        case "bakery": return t("面包店", "Bakery")
        case "park": return t("公园", "Park")
        case "parking": return t("停车场", "Parking")
        case "gasStation": return t("加油站", "Gas Station")
        case "hotel": return t("酒店", "Hotel")
        case "foodMarket": return t("超市", "Grocery")
        case "hospital": return t("医院", "Hospital")
        case "pharmacy": return t("药店", "Pharmacy")
        case "bank": return t("银行", "Bank")
        case "atm": return "ATM"
        case "publicTransport": return t("公共交通", "Public Transit")
        case "airport": return t("机场", "Airport")
        case "store": return t("商店", "Store")
        case "museum": return t("博物馆", "Museum")
        case "theater": return t("剧院", "Theater")
        case "nightlife": return t("夜生活", "Nightlife")
        case "fitnessCenter": return t("健身", "Fitness")
        case "school": return t("学校", "School")
        case "university": return t("大学", "University")
        case "library": return t("图书馆", "Library")
        case "postOffice": return t("邮局", "Post Office")
        case "police": return t("警察局", "Police")
        case "fireStation": return t("消防站", "Fire Station")
        case "beach": return t("海滩", "Beach")
        case "nationalPark": return t("国家公园", "National Park")
        case "zoo": return t("动物园", "Zoo")
        case "aquarium": return t("水族馆", "Aquarium")
        case "stadium": return t("体育场", "Stadium")
        case "movieTheater": return t("电影院", "Movie Theater")
        default: return nil
        }
    }

    // MARK: - Formatters and Live Activities

    static func meters(_ value: Int) -> String {
        t("\(value) 米", "\(value) m")
    }
    static func compactMeters(_ value: Int) -> String {
        t("\(value)米", "\(value) m")
    }
    static func kilometers(_ value: String) -> String {
        t("\(value) 公里", "\(value) km")
    }
    static func compactKilometers(_ value: String) -> String {
        t("\(value)公里", "\(value) km")
    }
    static func hoursAndMinutes(_ hours: Int, _ minutes: Int) -> String {
        t("\(hours) 小时 \(minutes) 分钟", "\(hours) hr \(minutes) min")
    }
    static func compactHoursAndMinutes(_ hours: Int, _ minutes: Int) -> String {
        t("\(hours)小时\(minutes)分钟", "\(hours) hr \(minutes) min")
    }
    static func hours(_ hours: Int) -> String {
        t("\(hours) 小时", hours == 1 ? "1 hr" : "\(hours) hr")
    }
    static func compactHours(_ hours: Int) -> String {
        t("\(hours)小时", hours == 1 ? "1 hr" : "\(hours) hr")
    }
    static func minutes(_ minutes: Int) -> String {
        t("\(minutes) 分钟", "\(minutes) min")
    }
    static func compactMinutes(_ minutes: Int) -> String {
        t("\(minutes)分钟", "\(minutes) min")
    }
    static var lessThanOneMinute: String { t("不到 1 分钟", "Less than 1 min") }
    static var compactLessThanOneMinute: String { t("不到1分钟", "Less than 1 min") }
    static func headingTo(_ destination: String) -> String {
        t("前往 \(destination)", "To \(destination)")
    }
    static var widgetDisplayName: String { t("地图导航", "Maps Navigation") }
}
