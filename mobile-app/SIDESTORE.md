# GeoPort Mobile 1.2.0（6）｜SideStore 手機設定

適用於自己的 iPhone 測試機，最低 iOS 18。首次設定需要電腦。完成後，日常續簽及安裝新版可在 iPhone 進行。每支手機都要自行設定一次。

- [下載 v1.2.0 IPA](https://github.com/chessmanbry/GeoPort-Mobile/releases/download/v1.2.0/GeoPort-Mobile-1.2.0.ipa) · [檔案校驗值](https://github.com/chessmanbry/GeoPort-Mobile/releases/download/v1.2.0/SHA256SUMS.txt)
- [查看最新發佈](https://github.com/chessmanbry/GeoPort-Mobile/releases/latest) · [定位配對與地圖操作](SETUP.md)

## 1　先保留舊版

目前由 Xcode 安裝的 GeoPort 需要改由 SideStore 管理。先停止模擬，記下重要收藏的名稱及座標，確認手上仍有自己的 RPPairing 檔。先別刪除舊 App。更換簽署方式可能改變 App 識別碼與資料存放位置，收藏和定位配對不保證自動轉移。需要重新匯入時請使用自己的檔案。

請勿在 GitHub、聊天或公開網址傳送配對檔、Apple 帳號密碼、雙重驗證碼或憑證。GeoPort 不會要求你輸入 Apple 密碼。若工具要求撤銷舊開發憑證，先確認影響範圍，原有 Xcode 測試 App 也可能受影響。

## 2　首次安裝 SideStore

已在這支手機設定好 SideStore 且能手動重新整理的人可直接到第 3 節。

1. 在電腦依 [SideStore 官方準備說明](https://docs.sidestore.io/docs/installation/prerequisites) 取得 iloader。以 USB 連接已解鎖的測試機，依提示信任電腦。
2. 在 iloader 登入自己的 Apple 帳號，選這支 iPhone，再選 **Install SideStore (Stable)**。確認你信任這項第三方工具後才登入。
3. 在手機「設定 → 一般 → VPN 與裝置管理」信任自己的開發者項目。在「隱私權與安全性」開啟「開發者模式」，依提示重開機。
4. 連接 Wi-Fi 並開啟已安裝的 **LocalDevVPN**，可略過 WireGuard 與 EMProxy 設定。開啟 SideStore，允許所需的區域網路權限，用與 iloader 相同的 Apple 帳號登入。
5. 在 SideStore → **My Apps** 點 SideStore 旁的剩餘天數，先完成自身的第一次重新整理。確認成功再拔線。若需配對，依 [SideStore 安裝流程](https://docs.sidestore.io/docs/installation/install) 處理。SideStore 的裝置配對與 GeoPort 的定位配對各自管理。

## 3　加入更新來源並安裝

在 iPhone 複製下方整行。在 SideStore 的 **Sources**（部分版本在 Browse 內）點「＋」貼上，確認專案為 chessmanbry/GeoPort-Mobile。

```text
https://github.com/chessmanbry/GeoPort-Mobile/releases/latest/download/source.json
```

1. 從來源選取 **GeoPort Mobile** 安裝。若無法加入來源，可先將上方 IPA 儲存至「檔案」，再用 **My Apps → ＋** 匯入。公開 IPA 不含個人簽章，直接在 Safari 點檔案不能完成安裝。
2. 在 **My Apps** 確認 GeoPort 出現並有剩餘天數。從這裡點天數可手動續簽。免費個人帳號的 App 名額包含 SideStore 自己。
3. 打開剛安裝的 GeoPort，確認版本 1.2.0（6）。依畫面完成定位配對。進入「設定 → SideStore 續簽與更新」，開啟「到期與續簽未確認提醒」並允許通知。回首頁即可看到目前描述檔剩餘時間。
4. 安裝前或重新整理前請停止任何模擬。若簽署工具修改 App 識別碼但沒有同步背景任務識別碼，背景移動會回到前景模式。請以實機「背景移動已啟用」狀態為準。

## 4　每天自動續簽

在 iPhone「捷徑 → 自動化操作 → ＋ → 特定時間」新增每日排程。建議選在家中有 Wi-Fi、LocalDevVPN 已連接且未執行定位測試的時間，例如 20:00。選「立即執行」，保留失敗通知。以下每一行是一個動作，縮排代表放在「如果」內。

```text
GeoPort Mobile → 檢查 GeoPort 是否需要續簽
如果「檢查 GeoPort 是否需要續簽」的結果為「是」
    SideStore → Refresh All Apps
    等待 15 秒
    GeoPort Mobile → 確認 GeoPort 續簽結果
結束如果
```

- 剩餘 72 小時內或讀不到效期時會回傳「是」。請將條件設為布林值「是」，不要用「有任何值」。SideStore 的動作會處理它管理的其他 App，包含 SideStore 本身。若兩者到期日不同，請特別留意 SideStore 自己的期限，並保持其背景重新整理功能開啟。
- 開啟提醒後，GeoPort 依最近讀到的效期排定到期前 3 天、1 天通知。若需要續簽，執行第一個動作時也會預排 15 分鐘後的未確認通知。確認動作讀到較晚的效期時取消該通知。若 App 在安裝時重啟、捷徑中斷或描述檔無法讀取，收到通知只表示尚未確認，請到 **My Apps** 檢查。
- [Apple 個人自動化說明](https://support.apple.com/zh-tw/guide/shortcuts/-apd690170742/ios) · [SideStore 續簽說明](https://docs.sidestore.io/docs/faq.html)

## 5　每天自動檢查與安裝新版

再建立一個每日排程，例如 20:30，避免與續簽同時執行。自動更新會讓手機安裝此 GitHub 專案未來發佈的版本，請只在信任這個來源時啟用。

```text
GeoPort Mobile → 檢查 GeoPort 是否有新版
如果「檢查 GeoPort 是否有新版」的結果為「是」
    GeoPort Mobile → 取得 GeoPort 新版 IPA
    SideStore → Install IPA（檔案選上一步輸出的 IPA）
結束如果
```

在 **Install IPA** 的檔案欄選擇上一步的變數，勿固定選取舊 IPA。首次請解鎖手機手動跑過兩組動作，依系統提示允許網路與 App 互動。若當前版本已是最新版，第二組應安靜結束，直到下個版本才能完整測試升級。

若找不到 **Install IPA**，先開啟 SideStore 和 GeoPort 各一次，並確認該 SideStore 版本有這個動作。也可直接在 SideStore 更新來源或用 GeoPort「設定 → 檢查更新」後點選安裝。開啟 GeoPort 的自動檢查只會提示新版，安裝由 SideStore 執行。[SideStore 捷徑實作](https://github.com/SideStore/SideStore/blob/0.7.0-alpha/AltStore/Intents/App%20Intents/RefreshAllAppsIntent.swift) · [來源格式](https://docs.sidestore.io/docs/advanced/app-sources)

## 6　拔線驗收與故障處理

- 拔掉 USB，電腦可關機。保持 Wi-Fi 與 LocalDevVPN，先在 SideStore → My Apps 手動重新整理 GeoPort，確認成功，再重新打開 GeoPort 核對到期日。記得檢查 SideStore 自己也能續簽。
- 剩餘超過 3 天時，第一組不會強行重新安裝。可在「捷徑」單獨測試 Refresh All Apps。若遇登入、驗證碼、權限或逾時提示，依手機畫面確認，必要時先開 SideStore 再重試。
- 手機離線、只有行動網路、VPN 斷線、iOS 限制或配對失效都可能導致自動化未完成。若 SideStore 自身已過期、系統更新後失去配對或手機被重置，可能仍需用電腦恢復。請勿等待第 7 天才第一次檢查。
- 若 GeoPort 正在模擬定位，先按停止再重試。到期提醒不等於續簽成功。系統的憑證撤銷、信任狀態和配對有效性無法只由描述檔日期判斷。

## 資料與發佈

GeoPort 只在本機讀取內嵌描述檔的到期欄位。自動檢查可在設定關閉，另設的「捷徑」排程需在捷徑 App 停用。更新時透過 HTTPS 讀取公開 GitHub 來源，GitHub 會接收一般網路請求資訊。GeoPort 的下載捷徑僅接受指定儲存庫的新版，檢查檔案大小和 SHA-256。這項比對能發現損毀，仍需信任發佈帳號與來源。SideStore 直接安裝時由 SideStore 處理下載和簽署。

維護者發佈後續版本時，請調高 Locus 的三段式版本及建置號碼，執行下列命令。將輸出目錄中的 IPA、GeoPort.png、source.json 及 SHA256SUMS.txt 一起附在同一個公開 GitHub Release，標籤為 v 加版本，並設為 Latest。此儲存庫的 Latest 必須保留這四個檔案。

```sh
bash mobile-app/build-unsigned.sh
sh mobile-app/Tests/check.sh --local outputs/v1.2.0
# 發佈後核對公開下載，請將版本替換為實際版本
sh mobile-app/Tests/check.sh --published outputs/v1.2.0
```
