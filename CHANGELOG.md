# 變更紀錄

Bookmania 的版本從 1.0.0 開始。分出來之前的變更，見 Yōkai 在分叉點（提交 `843a59b`）的[變更紀錄](https://github.com/N09527/bookmania/blob/843a59b20e4edd26c545dc48989a00162ac65937/CHANGELOG.md)。

格式參考 [Keep a Changelog](https://keepachangelog.com/zh-TW/1.1.0/)，版本號依 [語意化版本](https://semver.org/lang/zh-TW/)。

## [1.5.0] - 2026-11-29

書櫃與來源的封面可以用兩指縮放，作品之間的間距加大，換上新的圖示；也可以和 Readify 交換閱讀進度。報告見 [docs/library-grid/report.md](./docs/library-grid/report.md) 與 [docs/extensions-and-sync/readify.md](./docs/extensions-and-sync/readify.md)。Android 版在模擬器上測過；iPhone／iPad 版的縮放在模擬器的 UI 測試中測過，Readify 交換只在 Linux 上測過核心。都**還沒有在實機上測試過**，也還沒有和實際的 Readify App 對過。

### 新增

- 書櫃與來源的封面格狀畫面：兩指捏合或張開，封面跟著手指放大縮小，放開時吸附到最接近的一段（沿用「格狀大小」設定的 8 段）。Android 與書櫃顯示選項的滑桿是同一個設定；iPhone／iPad 存在這台裝置。
- 與 Readify 交換閱讀進度（WebDAV 同步畫面，預設關閉）：兩個 App 都有的書（EPUB、MOBI、AZW3、CBZ、ZIP）互通已讀、進度與漫畫頁數，文字書的位置是近似值。Bookmania 讀寫 Readify 資料夾裡的 `sync_state.json`，只改兩邊都有的書的進度欄位；上傳時帶 `If-Match`，避免蓋掉 Readify 剛寫入的內容。

### 變更

- 作品之間的間距加大：Android 書櫃相鄰 16 dp（原 12）、來源 12 dp（原 8）；iPhone／iPad 橫 20 pt、直 24 pt。
- 新的 App 圖示：依參考圖重畫，書放大，左頁是文字、右頁是漫畫。
- 版本 1.5.0（內部編號 205）。

## [1.4.0] - 2026-11-29

iPhone／iPad 版可以在 App 內加入擴充來源：App 內建 Java 虛擬機（Eclipse OpenJ9，只用直譯器）與 Oneechan 的擴充主機，執行 Tachiyomi 系的擴充。仍是測試版，**還沒有在實機上測試過**；報告見 [docs/extensions-and-sync/extensions-report.md](./docs/extensions-and-sync/extensions-report.md)。Bookmania 不內建任何來源庫。

### 新增（iPhone／iPad）

- 「瀏覽 › 擴充套件」：加入與移除來源庫；安裝、更新、解除安裝擴充；簽署者與來源庫不符時，要你確認後才信任。
- 網站要求 Cloudflare 驗證時，App 打開驗證頁讓你通過，之後自動重試。
- 來源：熱門、最新、搜尋、篩選、來源設定。
- 作品頁與章節清單；線上閱讀（左右滑動翻頁、下一章）。
- 線上作品可以加入書櫃與分類，「最新」列出它們的閱讀記錄與新章節；書櫃的重新整理會向來源取得新章節。
- 備份與 WebDAV 同步也包含線上作品（與 Android 版互通）。
- 「更多 › 擴充執行環境」：啟動測試、記憶體與執行環境的記錄；「開放原始碼授權」列出執行環境的元件。
- 統計資料也計入書櫃中的線上作品。

### 變更（Android）

- WebDAV 同步：別台裝置（包括 iPhone／iPad）加入、這台還沒有的線上作品，現在也會加入書櫃；打開作品頁時向來源取得資料與章節。

### 變更

- 版本 1.4.0（內部編號 204）。IPA 因為含執行環境，從約 1.4 MB 變成約 80 MB。

### 授權

- IPA 含 OpenJDK 類別庫（GPL-2.0 與 Classpath Exception）、Eclipse OpenJ9 與 OMR（多重授權，選用 Apache-2.0）、Oneechan runtime 與 Suwayomi-Server（MPL-2.0）。發布時附上它們的原始碼，見 [docs/extensions-and-sync/licenses.md](./docs/extensions-and-sync/licenses.md)。

## [1.3.0] - 2026-11-28

Android 版與 iPhone／iPad 版可以透過你自己的 WebDAV 伺服器（只限 HTTPS）同步書櫃、閱讀進度、設定與書檔。使用方式見 [docs/extensions-and-sync/sync-guide.md](./docs/extensions-and-sync/sync-guide.md)，驗證結果見 [docs/extensions-and-sync/sync-report.md](./docs/extensions-and-sync/sync-report.md)。Android 版在模擬器上測試過；iPhone／iPad 版**只確認了編譯，還沒有執行過**。

### 新增

- WebDAV 同步（Android：「設定 > WebDAV 同步」；iPhone／iPad：「更多 > WebDAV 同步」）：
  - **同步的內容**：書櫃與分類、已讀、頁數、書籤、文字書的閱讀位置、閱讀記錄；排版、閱讀器與書櫃的設定（不含無痕模式）；書櫃中本機來源作品的書檔（可以關閉，預設只在 Wi-Fi 下傳送）。
  - **同步的時機**：開始閱讀前取得其他裝置的進度（最多等 5 秒）；離開閱讀與 App 切到背景時送出進度；App 開啟、回到前景，以及書櫃或設定改變之後同步書櫃。
  - **連不上伺服器時**：進度記為待同步，之後再送出。
  - **安全措施**：不會刪除或覆蓋任何檔案；同名而大小不同的書檔，兩邊都保持原樣，並顯示在同步畫面。
  - **密碼**：Android 以系統金鑰加密保存，iOS 存在鑰匙圈。

### 變更

- 版本 1.3.0（內部編號 203）。

## [1.2.0] - 2026-11-26

iPhone／iPad 版完成設計說明列的全部階段（iOS-2～iOS-6），仍是測試版，**還沒有在實機上測試過**；報告見 [docs/ios/stage2-6-report.md](./docs/ios/stage2-6-report.md)。Android 版沒有變更，APK 只有版本號不同。

### 新增（iPhone／iPad）

- 排版設定面板：三層（全部書籍／這部作品／這個檔案）、字體與匯入字型、字級、行距、字距、首行縮排、段落間距、邊距、字體加粗，每個數值可以直接輸入；書寫方向、翻頁方向、雙欄與中縫陰影。
- 閱讀位置的保存與還原、已讀與頁數、閱讀記錄與閱讀時間、無痕模式；目錄、全書進度滑桿、章節面板、書中的連結。
- 翻頁動畫：捲曲、滑動、無（文字閱讀器）。
- 書櫃：加入書櫃、分類、排序、篩選、搜尋、顯示方式、未讀標籤；作品頁的已讀、書籤、章節排序與篩選、繼續閱讀；「最新」的記錄與更新；設定與統計資料。
- 圖片閱讀器：ZIP／CBZ、圖片資料夾、圖片型 EPUB；單頁式（由左至右、由右至左、由上至下）與長圖；雙頁與中縫陰影；捲曲翻頁。EPUB 可以在文字與圖片模式之間切換。
- 備份與還原：與 Android 版互通的 .tachibk 檔（書櫃、分類、已讀與書籤、閱讀記錄、文字書的閱讀位置、設定）。

### 變更

- 版本 1.2.0（內部編號 202）。

## [1.1.0] - 2026-11-25

第一個附上 iPhone／iPad 版的版本。iOS 版還在開發中，這一版是它的測試版（iOS 階段 1），**還沒有在實機上測試過**；設計與報告見 [docs/ios](./docs/ios)。Android 版沒有變更，APK 只有版本號不同。

### 新增

- iPhone／iPad 測試版，需要 iOS／iPadOS 26 以上。Releases 上的 IPA 沒有簽章，要用自己的 Apple ID 側載安裝，步驟見 [docs/ios/INSTALL.md](./docs/ios/INSTALL.md)。這一版包含：
  - 本機來源：「檔案」App 裡的「Bookmania > local」，作品資料夾的結構與 Android 版相同。
  - 書櫃、作品頁（內容簡介、共 N 冊）、關於與開放原始碼授權；正體中文與英文。
  - 文字閱讀器：EPUB、MOBI、AZW3，直排與橫排，與 Android 版用同一份排版程式；點擊、滑動或實體鍵盤（左右方向鍵、空白鍵、Page Up／Page Down）翻頁，讀完一個檔案接著下一個。
  - 受 DRM 保護、損毀與 KFX 格式的檔案顯示說明（與 Android 版相同的文字）。
- 發布流程同時建置 Android 的 APK 與 iOS 的 IPA，兩者都建置成功才發布。

### 變更

- 版本 1.1.0（內部編號 201）。

## [1.0.0] - 2026-11-24

第一個以 Bookmania 為名的版本，包含 2026-11-16 起的全部開發。各階段的設計、測試與報告見 [docs/ebook-reader](./docs/ebook-reader)。

### 新增

- 文字書閱讀器：EPUB（2、3）、MOBI、AZW3（KF8），從本機來源開啟。
- 直排與橫排排版；翻頁方向依書籍、右開或左開。
- 雙欄（開啟、關閉、僅橫向畫面）與雙欄的中縫陰影；雙欄時左右邊距的上限，避免版面在單欄與雙欄之間跳動。
- 排版設定：字體（可匯入 TTF／OTF）、字級、行距、字距、首行縮排、段落間距、上下左右邊距、字體加粗；全部書籍／這部作品／這個檔案三層；每個數值可以直接輸入。
- 翻頁動畫：捲曲、滑動、無。漫畫閱讀器也可以用捲曲翻頁，雙頁時有中縫陰影。
- 目錄、全書進度滑桿、章節面板；閱讀位置的保存與還原，並寫入備份。
- 受 DRM 保護與損毀的檔案顯示說明，不會當機。
- 書籍內容的隔離：不執行書中的腳本，書的內容不能連網，也不能讀取 App 的其他檔案。

### 變更

- 名稱改為 Bookmania，使用新的圖示與套件名稱 `io.github.n09527.bookmania`。
- GitHub Releases 發布 debug 版（「Bookmania Debug」），以存放庫中固定的 debug 金鑰簽章，新版可以直接覆蓋安裝。
- 版本號從 1.0.0 重新開始（內部編號 200）。release 版 1.0.0 可以直接覆蓋先前提供的測試版（顯示 1.10.3，內部編號 162）；Releases 上的 debug 版是另一個 App，不會覆蓋它。
- 作品頁的「關於此…」改為「內容簡介」，「共 N 章」改為「共 N 冊」。
- 「關於」頁的 GitHub 連結改為 Bookmania 的存放庫；「這一版的新功能」連到這份變更紀錄。
- 追蹤服務連線時的 User-Agent 改為 Bookmania。
- 「說明」（更多選單、設定頁）改連到 Bookmania 的 README。原本連到 tachiyomi.org 的說明已失效，改為 Mihon 網站上相同主題的說明（來源遷移、新增來源、疑難排解、書櫃常見問題）。

### 移除

- Firebase 當機回報與使用分析，以及「傳送當機報告」設定。
- Yōkai 的建置版本（standard、dev）、發布管道（beta、nightly）與更新來源。「關於」頁每次打開時向 Yōkai 查詢新版本的檢查不再執行（App 沒有內建更新功能）。
- 「關於」頁的 Mihon 網站、Discord 與翻譯平台連結。

[1.5.0]: https://github.com/N09527/bookmania/releases/tag/v1.5.0
[1.4.0]: https://github.com/N09527/bookmania/releases/tag/v1.4.0
[1.3.0]: https://github.com/N09527/bookmania/releases/tag/v1.3.0
[1.2.0]: https://github.com/N09527/bookmania/releases/tag/v1.2.0
[1.1.0]: https://github.com/N09527/bookmania/releases/tag/v1.1.0
[1.0.0]: https://github.com/N09527/bookmania/releases/tag/v1.0.0
