import Foundation

/// 高德地图接入配置。
///
/// 当前版本通过 **Web 服务 API**（`restapi.amap.com`）完成搜索、逆地理编码与路径规划，
/// 地图画布始终使用 Apple MapKit 渲染。
///
/// 填写 Key 的两种方式（设置页保存的值优先）：
/// 1. 打开 App → 右上角头像 → 设置 → 粘贴「高德 Web 服务 API Key」
/// 2. 将 Key 填入下方 `webServiceAPIKey` 常量后重新编译
///
/// 申请地址：https://console.amap.com/dev/key/app
/// 创建 Key 时服务平台请选择 **Web服务**。
enum AMapConfig {
    /// 高德 Web 服务 API Key。可留空，改由设置页填写。
    static let webServiceAPIKey = ""

    /// 预留给后续接入高德 iOS 地图 SDK。当前版本不读取此值，也不会链接 AMap SDK。
    static let iosSDKAPIKey = ""

    static let applyKeyURL = URL(string: "https://console.amap.com/dev/key/app") ?? URL(fileURLWithPath: "/")
    static let webServiceDocsURL = URL(string: "https://lbs.amap.com/api/webservice/summary") ?? URL(fileURLWithPath: "/")
}
