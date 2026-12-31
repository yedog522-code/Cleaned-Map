# Cleaned-Map

简体中文 | [English](README.en.md)

Apple Maps 风格的原生 iOS 地图应用（v1 基线）。使用 Swift、SwiftUI、MapKit 与 Core Location。界面跟随系统语言：系统为英文时显示英文，系统为中文时保持简体中文。无广告、无第三方 SDK。正在进行逐步导航时屏幕保持常亮；结束导航或应用离开前台后恢复自动锁定。

地图画布始终由 Apple MapKit 绘制。搜索、逆地理编码和路线规划可通过右上角头像切换数据源：

- **Apple 原生 MapKit**（默认，开箱即用）
- **高德地图（AMap）**（填写 Web 服务 API Key 后即可使用）

## 说明

我是一个个人开发者，只是想把这个项目给自己使用，所以只在自己的 iPhone Air 上做了开发和测试，没有在其他手机上做过任何测试。因此在其他手机上可能会出现问题。我不保证除了 iPhone Air 以外的其他苹果手机不会出现 bug，也不保证在 iPhone Air 上能够完整运行，因为现在还有 bug 没有修好，目前只是处于能用的阶段。

## 系统要求

- macOS + Xcode 16 或更新版本（本仓库在 Xcode 27.2 / iOS 27.2 SDK 上验证）
- 部署目标：iOS 18.0+
- iPhone 或 iOS Simulator

## 在 Xcode 中运行

1. 打开 `Maps.xcodeproj`。
2. 选择 **Maps** scheme。
3. 在 Signing & Capabilities 中选择你的 Personal Team。
4. 选择一台 iPhone 模拟器（推荐 iPhone Air），或连接已开启开发者模式的 iPhone Air / 其他 iPhone。
5. 运行（⌘R）。
6. 首次启动时允许「使用 App 期间」访问位置。

也可以用命令行编译模拟器版本：

```bash
xcodebuild -project Maps.xcodeproj -scheme Maps \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -configuration Debug build
```

若修改了 `project.yml`，可重新生成工程：

```bash
xcodegen generate
```

## 主要功能

- 全屏 MapKit 地图：标准 / 驾车 / 公交 / 卫星，二维与三维俯仰，用户位置
- 右上角玻璃控件：地图样式、定位跟随 / 朝向
- 可拖动底部卡片：搜索、实时补全、分类快捷入口、常用地点（家 / 公司 / 学校 / 自定义）、收藏、最近搜索
- 地点详情：地址、距离、电话、网站、分享、收藏、路线
- 驾车 / 步行 / 公交路线规划，多路线对比，导航预览（机动指示 + 步骤列表）
- 定位按钮会把当前位置箭头放到卡片上方的可见地图区域；无权限或尚未定位时只提示，不会跳到无关位置
- 浅色 / 深色模式
- 界面风格可在设置中即时切换：**iOS 18** 经典磨砂，或 **iOS 27 液态玻璃**（默认）

Apple MapKit 的 `MKDirections.calculate()` 不能返回完整公交路线，只能用 `calculateETA()` 估算时间。因此在 MapKit 模式下：若已填写高德 Key，公交会自动改用高德规划并标注「公交路线由高德提供」；若未填写 Key，会显示 Apple 公交预计到达时间，并提供「在 Apple 地图中查看公交」和填写高德 Key 的入口。

## 界面风格

打开右上角头像 → 设置 → **界面风格**：

- **iOS 27 液态玻璃**（默认）：悬浮玻璃控件、高光描边、同心圆角搜索卡片。iOS 26/27 使用系统 `glassEffect`；iOS 18–25 使用自定义液态玻璃回退。
- **iOS 18**：经典磨砂材质、分组圆角控件、贴底卡片。

切换后立即生效，无需重新启动。

## 切换到高德地图

1. 打开 [高德开放平台](https://console.amap.com/dev/key/app) 创建 Key，服务平台选择 **Web服务**。
2. 在 App 中点击右上角头像。
3. 将数据源切换为 **高德地图（AMap）**。
4. 粘贴 **高德 Web 服务 API Key** 并保存。Key 存放在本机钥匙串。

也可以在 `Maps/Config/AMapConfig.swift` 中填写：

```swift
static let webServiceAPIKey = "你的Key"
```

设置页中保存的 Key 优先于该常量。

高德返回的是 GCJ-02 坐标。App 会在中国境内与 MapKit 使用的 WGS-84 之间转换，使图钉和路线与地图对齐。`AMapConfig.iosSDKAPIKey` 预留给后续接入高德 iOS SDK，当前版本不会读取它。

未填写高德 Key 时，Apple 原生 MapKit 仍可完整使用。

## 工程结构

```
Maps/
  MapsApp.swift
  Config/AMapConfig.swift
  Models/                  地点、路线、会话状态
  Providers/               MapDataProvider、MapKit、高德 Web 服务
  Services/                定位、收藏/最近搜索、设置
  Theme/                   液态玻璃与经典材质
  Utilities/               坐标转换、钥匙串、格式化
  Views/                   地图、底部卡片、常用地点、详情、路线、设置
```

## 权限

`Info.plist` 包含 `NSLocationWhenInUseUsageDescription`，用于显示当前位置、附近搜索和路线规划。
