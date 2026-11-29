# Bookmania 的 App 圖示

2026-11-29 的圖示：深青綠漸層上一本玻璃質感的書，左頁是文字、右頁是漫畫分格，依擁有者提供的參考圖重畫。

- `make_icon.py`：所有形狀的定義（參考圖的座標）與輸出。只用 Python 標準函式庫。
- `render.js`：用 Playwright 的 Chromium 把 SVG 轉成 PNG。

重新產生：

```bash
python3 tools/icon/make_icon.py build-icon
node tools/icon/render.js build-icon/ios-1024.svg ios-1024.png 1024 opaque   # 再去掉透明通道，存成 AppIcon-1024.png
node tools/icon/render.js build-icon/android-foreground.svg app/src/main/res/mipmap-xxxhdpi/ic_bookmania_glass_foreground.png 432
python3 tools/icon/make_icon.py --android-background > app/src/main/res/drawable/ic_bookmania_glass_background.xml
python3 tools/icon/make_icon.py --android-monochrome > app/src/main/res/drawable/ic_bookmania_glass_monochrome.xml
```

Android 前景的各解析度：mdpi 108、hdpi 162、xhdpi 216、xxhdpi 324、xxxhdpi 432 像素。

大小：iOS 圖示的書占寬度 66%（參考圖約 60%，舊圖示 46%）；Android 自適應圖示的書寬 52dp（108dp 畫布，可見範圍 72dp，主要內容應留在中央 66dp 的圓內）。
