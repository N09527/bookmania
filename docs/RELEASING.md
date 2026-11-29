# 發布新版本

Bookmania 在 [Releases](https://github.com/N09527/bookmania/releases) 發布 Android 的 **debug 版**（自用），1.1.0 起也附上 iOS 的**未簽章 IPA**。`main` 上 `app/build.gradle.kts` 的版本號改變並推送後，GitHub Actions 的 [release 工作流程](../.github/workflows/release.yml) 會自動：

- Android：跑單元測試、建置 debug 版的五個 APK、檢查簽章。
- iOS：在 Linux 跑核心程式的單元測試；在 macOS 建置 App、檢查內容與版本號，打包成 IPA（見下方「iOS 的 IPA」）。
- 兩邊都成功後，建立版本標籤 `v1.2.3`，發布 APK、IPA 與 SHA-256；IPA 含擴充執行環境時，也發布它的原始碼（見下方「擴充執行環境」）。任何一邊失敗就什麼都不發布。

不需要設定任何 secrets，也不需要自己推送標籤。已經發布過的版本會跳過。

## debug 版是什麼

- App 名稱「Bookmania Debug」，套件名稱 `io.github.n09527.bookmania.debug`。和 release 版（`io.github.n09527.bookmania`）是不同的 App：可以同時安裝，資料不共用。
- 沒有經過 R8 縮減，檔案較大、速度較慢。
- 含開發用工具：網路檢查 Chucker 在 App 連網時會顯示通知；記憶體洩漏偵測 LeakCanary 發現洩漏時會傾印記憶體並顯示通知，傾印時 App 可能停頓幾秒。
- 用存放庫裡的 debug 金鑰 `app/debug.keystore` 簽章（別名 `androiddebugkey`，密碼 `android`）。每次建置都用同一把，所以新版可以直接覆蓋安裝舊版，資料保留。
- 這把金鑰是公開的：任何人都能用它簽出可以覆蓋你這個 debug 版的 APK。只從這個存放庫的 Releases 下載，就不會遇到這種情況。
- **不要更換或刪除 `app/debug.keystore`**。換了之後，新版就無法覆蓋安裝舊版，必須先解除安裝（會清除 App 資料）。

## 每次發布

1. 修改 `app/build.gradle.kts`：
   - `_versionName` 改成新版本，例如 `"1.2.0"`。iOS 版用同一個版本號。
   - `versionCode` 加一以上，例如 `202`。**只能變大**，否則手機無法覆蓋安裝；沒有比上一個發布的版本大時，工作流程會停止。iOS 版的內部版本號（CFBundleVersion）也用它。
2. 在 [CHANGELOG.md](../CHANGELOG.md) 新增這一版的段落，標題寫成 `## [1.2.0] - 日期`，並在檔尾加上 `[1.2.0]: https://github.com/N09527/bookmania/releases/tag/v1.2.0`。發布的說明會取用這一段。
3. 提交並推送到 `main`。推送的變更包含 `app/build.gradle.kts` 時，工作流程會自動開始。
4. 到存放庫的「Actions」看進度。完成後 Releases 會出現新版本，附上五個 APK、iOS 的 IPA 與 `SHA256SUMS.txt`。macOS 的執行器有時要排隊，iOS 的部分可能比 Android 晚完成。

也可以手動執行：「Actions」分頁 > 左側的「Release」>「Run workflow」，分支選 `main`。它會發布 `main` 目前的版本；這個版本已經發布過時，什麼都不做。適合用在第一次發布、或上一次執行失敗之後重試。

工作流程會先檢查：只在 `main` 上執行；這個版本還沒發布；同名的標籤如果已經存在，必須指向同一個提交；`versionCode` 比上一個發布的版本大；每個 APK 都用 `app/debug.keystore` 簽章；IPA 裡的 App 帶著同一個版本號，排版殼層、授權聲明與兩種語言的字串都在。任何一項不符就停止，不會發布。

第一次使用前，請確認「Settings > Actions > General」的「Actions permissions」允許執行 Actions；「Actions」分頁如果出現啟用工作流程的按鈕，請按下去。

## iOS 的 IPA

- 檔名 `bookmania-v1.2.3-ios-unsigned.ipa`，需要 iOS／iPadOS 26 以上，iPhone 與 iPad 共用。
- 在 GitHub 的 `macos-26` 執行器上，用 XcodeGen 從 `ios/project.yml` 產生 Xcode 專案，以 Release 設定建置（[.github/scripts/ios-build.sh](../.github/scripts/ios-build.sh)），再檢查並打包（[.github/scripts/ios-package.sh](../.github/scripts/ios-package.sh)）。平常推送改到 iOS 的程式時，[iOS 工作流程](../.github/workflows/ios.yml) 也用這兩個腳本。
- **沒有簽章**。要用自己的 Apple ID 以側載工具簽章後安裝，步驟見 [docs/ios/INSTALL.md](./ios/INSTALL.md)。發布流程不需要 Apple 的帳號或憑證。

### 擴充執行環境（iOS 的擴充來源）

iOS 版可以帶著擴充執行環境建置：內建的 Java 虛擬機與擴充主機（[docs/extensions-and-sync/design.md](./extensions-and-sync/design.md) 的 E-1）。它由 [iOS JVM 工作流程](../.github/workflows/ios-jvm.yml) 建出，存在 GitHub 的快取裡；建置 IPA 時快取裡有它，IPA 就會包含它（約多 140 MB）。

- **快取依分支隔離。** 要發布含執行環境的版本，先把含執行環境改動的提交推送到 `main`、等 iOS JVM 工作流程在 `main` 上跑完（約 70 分鐘；執行環境的版本、Xcode 版本沒變時只要幾秒），**再**推送改了版本號的提交。兩者在同一次推送時，release 工作流程會找不到它，發布出不含執行環境的 IPA，並在「iOS (unsigned IPA)」工作留下警告。
- **原始碼。** IPA 含執行環境時，release 工作流程會多跑「iOS extension runtime (source code)」，把 OpenJDK 類別庫、OpenJ9、OMR 與 Oneechan runtime 的原始碼（`bookmania-v1.2.3-source-*.tar.xz`）與說明（`bookmania-v1.2.3-source-index.txt`）一起發布，並寫進 `SHA256SUMS.txt` 與發布說明。這是 GPL-2.0 對 OpenJDK 類別庫的要求，見 [docs/extensions-and-sync/licenses.md](./extensions-and-sync/licenses.md)；這個工作失敗時什麼都不發布。

## release 版（選用）

release 版（經過 R8 縮減、沒有開發工具）用另一把私人的金鑰簽章，金鑰不在存放庫中。在自己的電腦上建置時，在 `~/.gradle/gradle.properties` 加上（路徑與密碼換成你的）：

```properties
bookmaniaStoreFile=/path/to/bookmania-release.jks
bookmaniaStorePassword=金鑰庫密碼
bookmaniaKeyAlias=bookmania
bookmaniaKeyPassword=金鑰密碼
```

然後執行 `./gradlew :app:assembleBookmaniaRelease`，APK 在 `app/build/outputs/apk/bookmania/release/`。沒有設定這些屬性時，產生的是未簽章的 APK。release 版的金鑰遺失後，同一個 release 版就無法再更新，請另外備份。
