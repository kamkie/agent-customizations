# Paired capture

Run both builds using the repository's documented test setup. Verify which revision each URL serves. From a project with Playwright and Chromium available, run the following in a Node ES module with arguments for the two URLs, a CSS selector identifying the ready state and an existing scratch directory. Adapt the task sequence before capture for interactive states.

```js
import { chromium } from 'playwright'
import { join } from 'node:path'
const [before, after, ready, output] = process.argv.slice(2)
const browser = await chromium.launch()
try {
  for (const [width, height] of [[1280, 800], [390, 844]]) {
    for (const [label, url] of Object.entries({ before, after })) {
      const page = await browser.newPage({
        viewport: { width, height }, deviceScaleFactor: 1,
        colorScheme: 'light', reducedMotion: 'reduce', locale: 'en-US'
      })
      await page.goto(url)
      await page.locator(ready).waitFor({ state: 'visible' })
      const failures = await page.evaluate(async () => {
        await document.fonts.ready
        const visible = [...document.images].filter(image => {
          const box = image.getBoundingClientRect()
          return box.bottom > 0 && box.top < innerHeight && box.width && box.height
        })
        const results = await Promise.allSettled(visible.map(image => image.decode()))
        return results.filter(result => result.status === 'rejected').length
      })
      if (failures) console.warn(label, width, 'visible images failed to decode', failures)
      await page.screenshot({ path: join(output, label + '-' + width + '.png'), animations: 'disabled' })
      await page.close()
    }
  }
} finally {
  await browser.close()
}
```

Inspect each pair for matching content, loaded assets and clipping. Capture a specific component with a locator screenshot when the full viewport would hide the detail. For different component heights, use a common viewport so the layout shift stays visible.
