# GeoPort Mobile 1.2.0｜隱私與建置說明

[SideStore 手機續簽、安裝與更新捷徑](SIDESTORE.md) · [下載最新測試版](https://github.com/chessmanbry/GeoPort-Mobile/releases/latest)


[安裝及實機驗收](SETUP.md)

## 上架準備

- **Locus** 為授權測試裝置使用的開發版。SwiftUI 透過 idevice FFI、LocalDevVPN 和 DVT 開發者服務模擬系統定位。請勿把這個 target 當成 App Store 發行版。
- **GeoPortRoutes** 是獨立的地圖演練 App。只編譯共用的 SwiftUI 畫面、MapKit 路線計算、播放及地點儲存。未連結 idevice，也未編入配對、裝置定位通道或背景服務。使用者可在地圖內比較步行和單車路線及預估時間。
- 正式送審前，請確認名稱與圖示授權、隱私政策及支援網址、App Store Connect 隱私揭露與實機測試結果，並檢查封存檔的隱私報告。App Review 對假定位資訊、公開 API 和背景用途有明確規範，請參考 [Apple 審查指南 1.1.6、2.5.1、2.5.4](https://developer.apple.com/app-store/review/guidelines/)。尚未送審，無法保證通過。

## 資料流與保護

- Locus 在首次開啟及切回前景時可向 GitHub 檢查新版，設定可以關閉。透過捷徑進行的檢查另由手機的個人自動化控制。更新檢查不傳送座標、帳號、描述檔或配對資料。請參考 [SideStore 資料與發佈說明](SIDESTORE.md)。
- 效期取自 App 自己的內嵌描述檔，只用來顯示和提醒。未知效期會提示到 SideStore 核對。通知由使用者選擇啟用。GeoPort 不代管簽署憑證。
- App 不要求讀取真實 GPS，不再使用持續背景定位或靜音音訊。Locus 僅在使用者開啟背景移動並按下兩點路線的開始按鈕時，向 iOS 26 以上申請 [Apple 持續背景任務](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)。任務使用立即執行策略，不排隊補跑。進度依成功送出的路程計算，系統介面只顯示移動模式和進度，不含地名或座標。
- 背景執行須由系統核准。尚未核准、系統拒絕或未開啟時，離開 App 會暫停移動。抵達、停止或連線失敗都會結束任務。取消或逾時時嘗試清除模擬定位。強制關閉或系統直接終止程序時不保證收到通知。定點與抵達後的停留不會申請背景執行。
- Apple 地圖載入地圖資料。按下搜尋會將查詢交由 Apple 處理。道路規劃會送出起終點與交通模式。直線計算在本機完成。地圖服務仍可能連網。
- 常用地點及最近使用由原先的 UserDefaults 搬到 Application Support，原子寫入成功後才移除舊副本。配對與地點目錄排除備份並使用 iOS 檔案保護。資料可在 App 內刪除。舊版備份、來源副本與先前的剪貼簿內容不在 App 控制範圍。
- 開發版只接受使用者選取的本機配對檔或手動啟動的裝置配對。限制 64 KB，以 plist 及 idevice 解析器驗證，驗證通過才替換。移除剪貼簿與外部網址自動匯入。配對碼只在前景顯示，配對服務逾時停止廣播。通道限定私人 IPv4 位址，請只使用受信任的本機通道。
- 隱私清單聲明 App 自己使用的 UserDefaults 用途。詳見 [Apple 必要理由 API 文件](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons)。這次變更沒有涵蓋第三方二進位完整安全稽核。

## 重現驗證

在 Mac 的專案根目錄執行，無須實機或配對檔。

    sh mobile-app/Tests/check.sh
    xcodebuild -project mobile-app/Locus.xcodeproj -scheme Locus -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
    xcodebuild -project mobile-app/Locus.xcodeproj -scheme GeoPortRoutes -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build

離線測試使用暫存資料夾及測試用的定位輸出，涵蓋距離插值、速度、常用地點移轉、通道位址限制、到達、取消、重試與模擬背景執行授權的生命週期。請另以實機確認 iOS 版本、配對、背景排程、前背景移動與停止恢復。

## 原始碼與授權

來源：https://github.com/odometer112/locus
固定 revision：83c8fb324983728e8f44759cfd834dc637ee38b5
上游來源：https://github.com/ChrisMack32/Locus
通訊套件：https://github.com/jkcoxson/idevice

保留 LICENSE 與作者歸屬。Vendor/idevice/libidevice_ffi.a 是來源專案隨附的
預編譯靜態庫；尚未自行從 Rust 原始碼重建，也未驗證它對應的精確 upstream revision。
本原型不是完整的可重現建置交付；正式發布前須固定並重建這個依賴。
