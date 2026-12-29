# GeoPort Mobile · iOS 測試版 1.2.0

[SideStore 手機續簽、安裝與更新捷徑](SIDESTORE.md) · [下載最新測試版](https://github.com/chessmanbry/GeoPort-Mobile/releases/latest)


[開啟 Xcode 專案](Locus.xcodeproj) · [安裝與操作](SETUP.md) · [隱私、驗證與來源](MOBILE-README.md)

| Xcode Scheme | 用途 | 可用裝置 |
| --- | --- | --- |
| Locus | 開發者測試系統定位，需要配對與 LocalDevVPN | 實體 iPhone |
| GeoPortRoutes | 僅在地圖內預覽路線，無配對與裝置通道 | iOS 模擬器或實機 |

兩個版本共用繁體中文地圖與移動引擎。可在地圖選取起終點，或從搜尋、經緯度與常用地點選擇。Locus 在 iOS 26 以上可申請背景移動。開始後請等到顯示「背景移動已啟用，可切換 App」。GeoPortRoutes 維持前景預覽。

## License

MIT. `Vendor/idevice` contains the idevice FFI (MIT). Locus is an independent open-source project and is not affiliated with Mirage / Wapixel.
