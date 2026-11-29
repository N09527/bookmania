# iOS 擴充執行環境的授權

- 日期：2026-11-29
- 範圍：iOS 版帶著擴充執行環境建置時（[design.md](./design.md) 的 E-1），App 裡多出來的元件，以及它們的授權義務怎麼做到。
- 標示：【已查證】＝實際讀過檔案或在這裡、GitHub 上執行過；【推論】＝由事實推導、沒有實測；【決定】＝我做的選擇，列出理由。

## 1. App 多了什麼

只有 GitHub 上的快取裡有執行環境的套件時（[ios-jvm.yml](../../.github/workflows/ios-jvm.yml) 建出），App 才會帶著它；沒有時 App 照常建置，只是不含這些元件。

| 元件 | 在 App 裡的形式 | 採用的授權 | 元件提供的授權 |
|---|---|---|---|
| Eclipse OpenJ9 0.61.0 | 虛擬機（只用直譯器），靜態連結進執行檔 | Apache-2.0 | EPL-2.0、Apache-2.0、GPL-2.0（附 Classpath Exception 或 Assembly Exception）三選一 |
| Eclipse OMR | OpenJ9 的執行期元件，靜態連結進執行檔 | Apache-2.0 | EPL-2.0 或 Apache-2.0 |
| OpenJDK 21 類別庫（ibmruntimes/openj9-openjdk-jdk21） | jlink 產生的執行環境映像（`jre/lib/modules`）放在 App 的資源裡；8 個原生程式庫（java、net、nio、zip、jimage、prefs、management、extnet）靜態連結進執行檔 | GPL-2.0 附 Classpath Exception | 同左 |
| libffi、zlib（OpenJ9 內附、經 OpenJ9 修改） | 靜態連結進執行檔 | MIT、Zlib | 同左 |
| Oneechan runtime（子模組 `ios/Vendor/oneechan-runtime`） | 擴充主機 `host/oneechan-host.jar`；虛擬機的建置指令碼與修補檔 | MPL-2.0；其中來自其他專案的檔案保留原授權（AOSP、Tachiyomi、dex2jar 的檔案是 Apache-2.0） | 同左 |
| Suwayomi-Server（Oneechan runtime 的子模組） | Android 相容層（AndroidCompat）與 Tachiyomi 來源 API、擴充載入的程式，編譯進擴充主機 | MPL-2.0；AndroidCompat 有 AOSP 等的 Apache-2.0 檔案，Tachiyomi 部分（`eu.kanade.tachiyomi`）是 Apache-2.0 | 同左 |
| Android API（AOSP，android-11.0.0_r1） | 由 API 簽名產生的空殼類別，在擴充主機裡 | Apache-2.0 | 同左 |
| 擴充主機的 82 個函式庫 | 在擴充主機裡 | 見下表 | — |

前五列的授權檔由執行環境的套件提供（`licenses/openj9`、`omr`、`openjdk`、`libffi`、`zlib`，各有 `component.toml`），執行環境映像自己的聲明在 `jre/legal`（20 個模組）。後三列與函式庫的授權檔在 [ios/Licenses/ExtensionRuntime](../../ios/Licenses/ExtensionRuntime)，由 [ios/Tools/extension-licenses.py](../../ios/Tools/extension-licenses.py) 產生。【已查證：2026-11-29 GitHub 上的 App 建置（提交 `08f856b`）回報「8 components, 82 host libraries, 20 runtime image modules」】

### 1.1 函式庫的授權

依 `ios/Licenses/ExtensionRuntime/host/index.tsv` 的「used under」欄分類【已查證】：

| 授權 | 數量 | 函式庫 |
|---|---|---|
| Apache-2.0 | 58 | Kotlin、kotlinx、OkHttp、Okio、Koin、RxJava、dex2jar、Apache Commons 等；JNA 也在這裡（見第 2 節） |
| BSD（2 條款、3 條款） | 15 | TwelveMonkeys（7）、ASM（5）、ANTLR 3 與 4、apk-parser |
| MIT | 4 | jsoup、SLF4J API、Brotli 解碼器、injekt-koin |
| EPL-2.0 | 2 | logback-classic、logback-core（見第 2 節） |
| MPL-2.0 | 1 | Rhino |
| Unicode-3.0 | 1 | ICU4J |
| Bouncy Castle Licence（MIT 型） | 1 | bcprov |

每個函式庫的授權檔取自它的 jar；jar 裡沒有時取自它的 sources jar；再沒有時取自它原始碼庫在該版本的檔案。另外補上：

- Rhino 的 `NOTICE.txt`：其中有 V8（BSD）與 Raffaello Giulietti（MIT）的條款，散布二進位檔時要附上。
- Kotlin、kotlinx（coroutines、serialization、atomicfu）、dex2jar 放在原始碼庫、沒放進 jar 的 `NOTICE` 檔（Apache-2.0 第 4 條 d 款）。

jar 裡沒有任何授權檔的 26 個函式庫都是 Apache-2.0，App 顯示它們時附上 Apache License 2.0 全文。

## 2. GPL、LGPL、AGPL

- **沒有 AGPL 的元件。**【已查證：82 個函式庫的 POM 宣告；擴充主機編譯的原始碼目錄（AndroidCompat、Suwayomi 伺服器中編譯的部分、執行環境的 overlay、host-core、host-embedded、compat-config）裡沒有任何檔頭提到 GPL 或 LGPL】
- **OpenJDK 類別庫：GPL-2.0 附 Classpath Exception。**
  - Classpath Exception 允許把它與獨立的模組連結成執行檔，並以自訂的條款散布，所以 Bookmania 其他部分的授權（Apache-2.0）不受影響。
  - 但類別庫本身仍是 GPL-2.0：散布含它的 IPA 時，必須提供它完整的對應原始碼（GPL-2.0 第 3 條），包括建置它的指令碼。做法見第 3 節。
  - Bookmania 的原始碼裡另有 OpenJDK 的兩個 JNI 標頭檔 `jni.h`、`jni_md.h`（`ios/Bookmania/Extensions/Runtime/jni`），未修改【已查證：與 openj9-openjdk-jdk21 的提交 `2e01e904` 逐位元組相同】，檔頭標明適用 Classpath Exception。它們提到的 LICENSE 檔放在 `ios/Licenses/OpenJDK/LICENSE`，並寫進存放庫的 NOTICE。
- **OpenJ9、OMR：**【決定】採 Apache-2.0（執行環境的套件也是這樣標示）。它們也提供 GPL-2.0 與 EPL-2.0；採 Apache-2.0 時，散布二進位檔要附上授權全文與 NOTICE 檔（套件已附 `NOTICES.md`、`NOTICE.md`），不必提供原始碼。第 3 節仍附上它們的原始碼，因為 OpenJDK 類別庫的建置用到它們。
- **JNA（LGPL-2.1 以上 或 Apache-2.0）：**【決定】採 Apache-2.0。它的 LICENSE 寫著「You can freely decide which license you want to apply to the project」。擴充主機的 jar 拿掉了 JNA 的原生程式庫，只留 Java 類別【已查證：host-embedded/build.gradle.kts 的 `exclude("com/sun/jna/**/*jnidispatch*")`】。
- **logback（EPL-2.0 或 LGPL-2.1）：**【決定】採 EPL-2.0。它的 LICENSE.txt 寫著由使用者擇一（per the licensee's choosing）。EPL-2.0 要求散布二進位檔時說明原始碼在哪裡取得，見第 3 節。

授權工具遇到提供多種授權、卻沒有在 `ELECTED` 裡做選擇的函式庫時會停止，避免新加入的 LGPL／GPL 雙授權元件被默默帶進來。

## 3. 原始碼的提供方式

### 3.1 發布版本

[release 工作流程](../../.github/workflows/release.yml)發現 IPA 含擴充執行環境時，會多跑一個工作（[ios-runtime-sources.sh](../../.github/scripts/ios-runtime-sources.sh)），把下列檔案和 IPA 放在同一個發布頁：

| 檔案 | 內容 |
|---|---|
| `bookmania-vX.Y.Z-source-openjdk.tar.xz` | OpenJDK 類別庫與建置系統，[ibmruntimes/openj9-openjdk-jdk21](https://github.com/ibmruntimes/openj9-openjdk-jdk21) 的提交 `2e01e904eaf9` |
| `bookmania-vX.Y.Z-source-openj9.tar.xz` | [eclipse-openj9/openj9](https://github.com/eclipse-openj9/openj9) 的提交 `a1daf225f5cb`（標籤 openj9-0.61.0） |
| `bookmania-vX.Y.Z-source-omr.tar.xz` | [eclipse-openj9/openj9-omr](https://github.com/eclipse-openj9/openj9-omr) 的提交 `ebd02d9129dc`（標籤 openj9-0.61.0） |
| `bookmania-vX.Y.Z-source-oneechan-runtime.tar.xz` | Oneechan runtime（子模組的提交）連同 Suwayomi-Server（它的子模組的提交）：取得與建置上面三者的指令碼、修補檔（`jvm-ios/patches`）、擴充主機 |
| `bookmania-vX.Y.Z-source-index.txt` | 每個檔案是什麼、在哪個提交、怎麼建置 |

三個上游專案的提交取自執行環境的 `jvm-ios/fetch-openj9.sh`，也就是套件實際建置用的版本。腳本會確認下載到的提交與指定的一致，Oneechan runtime 與 Suwayomi 用 `git archive` 打包已提交的內容（不含工作目錄裡的建置產物）。

這依 GPL-2.0 第 3 條最後一段：從指定的地方提供執行檔的下載時，在同一個地方提供原始碼，就算是提供了原始碼。【已查證：在這裡以 OMR 與 Oneechan runtime 試跑腳本，OMR 5.4 MB、Oneechan runtime 連同 Suwayomi 16 MB，內容正確】【未驗證：OpenJDK 與 OpenJ9 的打包，以及整個發布流程，要等第一個含執行環境的版本發布時才會實際執行】

MPL-2.0 與 EPL-2.0 的元件：

- Oneechan runtime 與 Suwayomi-Server 的原始碼在上表的檔案裡。
- Rhino 與 logback 沒有修改，原始碼是 Maven Central 上同版本的 sources jar。App 的授權頁在這三個函式庫顯示它們的網址【已查證：三個網址都存在】。

### 3.2 GitHub Actions 的建置產物

每次推送後 [iOS 工作流程](../../.github/workflows/ios.yml) 產生的 IPA（Actions 頁面上的 artifact）也含擴充執行環境，但沒有附原始碼檔案。它的原始碼是這個存放庫在那個提交的內容、子模組指向的提交，以及 `fetch-openj9.sh` 指定的上游提交。【建議】要把 App 給別人時，請用發布版本（附有原始碼），不要轉傳 Actions 的建置產物。

### 3.3 發布前要先做的事

GitHub 的快取依分支隔離：在功能分支上建好的執行環境套件，`main` 讀不到。所以要發布含執行環境的版本，必須先讓 iOS JVM 工作流程在 `main` 上跑完（約 70 分鐘【已查證：2026-11-28 在 macos-26 上建置一次用了 69 分鐘】），再推送改了版本號的提交。兩者同時推送時，release 工作流程找不到套件，就會發布不含執行環境的 IPA（工作流程會出現警告）。步驟寫在 [docs/RELEASING.md](../RELEASING.md)。

## 4. App 裡的顯示

「更多 › 開放原始碼授權」在含執行環境的版本多一個「擴充執行環境」區段：

- 8 個元件（OpenJ9、OMR、OpenJDK 類別庫、libffi、zlib、Oneechan runtime、Suwayomi-Server、Android API）：版本、授權、提供的授權、包含方式、原始碼網址，以及授權全文。
- 「Java 執行環境映像的聲明」：`jre/legal` 的每個模組。
- 「擴充主機的函式庫」：82 個，各自的授權、採用的授權、MPL／EPL 函式庫的原始碼網址，以及授權全文（jar 沒附授權檔時補上 Apache-2.0 或 EPL-2.0 全文）。

讀取這些檔案的程式（`RuntimeLicenses.swift`）在這裡用 Linux 上的 Swift 對實際的檔案跑過：82 個函式庫都有可顯示的文字【已查證】。畫面本身：GitHub 上能編譯【已查證：提交 `08f856b` 的 App 建置成功】，還沒有在模擬器或實機上看過。

## 5. 執行環境更新時

1. 在 `ios/Vendor/oneechan-runtime/extension-host` 建出擴充主機（Gradle 的快取裡才會有所有 jar），並列出它的依賴：

   ```bash
   ./gradlew :host-embedded:shadowJar
   ```

   ```bash
   ./gradlew :host-embedded:dependencies --configuration runtimeClasspath > /tmp/host-deps.txt
   ```

2. 回到存放庫根目錄，重新產生授權檔：

   ```bash
   python3 ios/Tools/extension-licenses.py ios/Vendor/oneechan-runtime /tmp/host-deps.txt ios/Licenses/ExtensionRuntime
   ```

3. 看它的輸出：
   - 沒有授權檔的函式庫必須都是 Apache-2.0（App 會補上全文）；不是的話，在工具的 `SOURCES` 加上它原始碼庫的授權檔。
   - 出現「no licence chosen」時，確認那個函式庫的授權條款，在 `ELECTED` 寫下採用的授權與理由。
   - 出現「used under a GPL-family licence」時，不能直接併入，要先確認義務。
   - 工具遇到 HTML 頁面（登入或機器人檢查）會停止：那不是授權檔。
4. 執行環境本身的授權有變（例如 OpenJ9 換版本）時，也要更新這份文件與 `NOTICE`。
