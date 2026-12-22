// Puts a line of text over each of the app's pictures for Google Play:
//
//     node design/store-pictures.js <folder with the app's pictures> <folder for the results>
//
// The pictures come from test/store_pictures_test.dart. Needs Playwright with Chromium.
const { chromium } = require('playwright')
const path = require('path'), fs = require('fs')
;(async () => {
  const [from, to] = process.argv.slice(2).map((p) => path.resolve(p))
  fs.mkdirSync(to, { recursive: true })
  const browser = await chromium.launch()
  const page = await browser.newPage({ viewport: { width: 1080, height: 1920 } })
  for (const file of fs.readdirSync(from).filter((f) => /^\d-.*\.png$/.test(f)).sort()) {
    const name = file.slice(0, -4)
    await page.goto('about:blank')
    await page.goto(`file://${path.join(__dirname, 'store-pictures.html')}#${encodeURIComponent(`${name}|file://${from}`)}`)
    await page.evaluate(async (src) => { await document.fonts.ready; const i = new Image(); i.src = src; await i.decode() }, `file://${from}/${file}`)
    const fits = await page.evaluate(() => { const h = document.querySelector('h1'); return h.getBoundingClientRect().height <= 230 && h.scrollWidth <= h.clientWidth && document.fonts.size === 2 && [...document.fonts][0].status === 'loaded' })
    if (!fits) throw new Error(`${name}: the line does not fit, or a font is missing`)
    await page.screenshot({ path: path.join(to, file) })
  }
  await browser.close()
})()
