# Cleaned-Map

[简体中文](README.md) | English

An Apple Maps-style native iOS maps app (v1 baseline). Built with Swift, SwiftUI, MapKit, and Core Location. The interface follows the system language: English when the system language is English, and Simplified Chinese when the system language is Chinese. There are no ads and no third-party SDKs. During active turn-by-turn navigation the screen stays awake; it can sleep again when navigation ends or the app leaves the foreground.

The map canvas is always rendered by Apple MapKit. Search, reverse geocoding, and route planning can switch data providers from the avatar button in the top-right corner:

- **Apple Native MapKit** (default, works out of the box)
- **AMap (高德地图)** (available after entering a Web Service API Key)

## Note

I am an indie developer and built this project mainly for my own use, so I have only developed and tested it on my own iPhone Air and have not tested it on any other phones. Issues may occur on other devices. I cannot guarantee that there will not be bugs on iPhones other than the iPhone Air, nor can I guarantee that it runs completely without issues on the iPhone Air—there are still unfixed bugs, and the app is currently at a usable stage.

## Requirements

- macOS + Xcode 16 or later (verified on Xcode 27.2 / iOS 27.2 SDK)
- Deployment target: iOS 18.0+
- iPhone or iOS Simulator

## Running in Xcode

1. Open `Maps.xcodeproj`.
2. Select the **Maps** scheme.
3. Choose your Personal Team under Signing & Capabilities.
4. Select an iPhone simulator (iPhone Air recommended), or connect an iPhone Air / other iPhone with Developer Mode enabled.
5. Run (⌘R).
6. Allow "While Using the App" location access on first launch.

You can also build the simulator target from the command line:

```bash
xcodebuild -project Maps.xcodeproj -scheme Maps \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -configuration Debug build
```

If you edit `project.yml`, regenerate the project with:

```bash
xcodegen generate
```

## Key Features

- Full-screen MapKit map: Standard / Driving / Transit / Satellite, 2D and 3D pitch, user location
- Top-right glass controls: map style, location follow / heading mode
- Draggable bottom sheet: search, live autocomplete, category quick actions, frequent places (Home / Work / School / Custom), favorites, recent searches
- Place details: address, distance, phone, website, share, save, directions
- Driving / walking / transit route planning, multi-route comparison, navigation preview (turn-by-turn maneuvers + step list)
- Location button frames the current-location arrow in the visible map area above the sheet; if permission is missing or location is not yet available, it only shows a prompt instead of jumping to an unrelated spot
- Light / Dark mode
- Instant UI style switching in Settings: **iOS 18** classic frosted glass, or **iOS 27 Liquid Glass** (default)

Apple MapKit's `MKDirections.calculate()` does not return full transit routes and can only estimate travel time via `calculateETA()`. In MapKit mode: if an AMap key is configured, transit automatically switches to AMap and notes "Transit route provided by AMap" (`公交路线由高德提供`); if no key is configured, it shows Apple's transit ETA along with a "View Transit in Apple Maps" (`在 Apple 地图中查看公交`) option and a shortcut to enter an AMap key.

## UI Styles

Open the top-right avatar → Settings → **UI Style (界面风格)**:

- **iOS 27 Liquid Glass** (default): floating glass controls, specular borders, concentric rounded search sheet. Uses system `glassEffect` on iOS 26/27, with a custom Liquid Glass fallback on iOS 18–25.
- **iOS 18**: classic frosted material, grouped rounded controls, bottom-docked sheet.

Changes take effect immediately without restarting.

## Switching to AMap

1. Open [AMap Open Platform](https://console.amap.com/dev/key/app) to create a key, selecting **Web Service (Web服务)** as the service platform.
2. Tap the top-right avatar in the app.
3. Switch the data provider to **AMap (高德地图)**.
4. Paste your **AMap Web Service API Key** and save. The key is stored in the local Keychain.

You can also set it in `Maps/Config/AMapConfig.swift`:

```swift
static let webServiceAPIKey = "YOUR_KEY"
```

A key saved in Settings takes precedence over this constant.

AMap returns GCJ-02 coordinates. Within China, the app converts between GCJ-02 and the WGS-84 coordinates used by MapKit so pins and routes align with the map. `AMapConfig.iosSDKAPIKey` is reserved for future AMap iOS SDK integration and is not read in the current version.

Without an AMap key, Apple Native MapKit remains fully usable.

## Project Structure

```
Maps/
  MapsApp.swift
  Config/AMapConfig.swift
  Models/                  Places, routes, session state
  Providers/               MapDataProvider, MapKit, AMap Web Service
  Services/                Location, favorites/recent searches, settings
  Theme/                   Liquid Glass and classic materials
  Utilities/               Coordinate conversion, Keychain, formatting
  Views/                   Map, bottom sheet, frequent places, details, routes, settings
```

## Permissions

`Info.plist` includes `NSLocationWhenInUseUsageDescription` for showing current location, nearby search, and route planning.
