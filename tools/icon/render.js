// Renders the icon's SVG files (make_icon.py) to PNG with Chromium, through Playwright.
//   node render.js IN.svg OUT.png SIZE [opaque]
// SIZE is the PNG's width and height in pixels. Without "opaque" the background stays transparent.
const fs = require('fs');
const { chromium } = require('playwright');

(async () => {
  const [input, output, sizeText, opaque] = process.argv.slice(2);
  const size = parseInt(sizeText, 10);
  if (!input || !output || !size) {
    console.error('usage: node render.js IN.svg OUT.png SIZE [opaque]');
    process.exit(2);
  }
  const svg = fs.readFileSync(input).toString('base64');
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: size, height: size }, deviceScaleFactor: 1 });
  await page.setContent(`<!doctype html><html><body style="margin:0;background:transparent">
    <img id="icon" width="${size}" height="${size}" style="display:block" src="data:image/svg+xml;base64,${svg}">
    </body></html>`);
  await page.waitForFunction(() => document.getElementById('icon').complete);
  await page.screenshot({ path: output, omitBackground: opaque !== 'opaque', clip: { x: 0, y: 0, width: size, height: size } });
  await browser.close();
})();
