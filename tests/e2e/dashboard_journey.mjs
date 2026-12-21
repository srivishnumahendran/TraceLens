// Real browser journey through the TraceLens UI, using the installed Google Chrome with normal
// certificate validation. Usage:
//   npm --prefix tests/e2e ci && node tests/e2e/dashboard_journey.mjs <baseUrl> <sampleImage> <outDir>
// Makes 2 analysis requests (one valid image, one corrupt PNG), so it fits inside the public
// deployment's per-visitor rate limit. Screenshots and results.json go to <outDir>.
import { chromium } from 'playwright-core'
import fs from 'node:fs'
import path from 'node:path'
import { createRequire } from 'node:module'

const axeSource = fs.readFileSync(createRequire(import.meta.url).resolve('axe-core/axe.min.js'), 'utf8')
async function axeViolations(page) {
  await page.evaluate(axeSource) // via DevTools, so a strict page CSP does not block it
  return page.evaluate(async () => (await window.axe.run(document, { runOnly: ['wcag2a', 'wcag2aa', 'wcag21aa'] }))
    .violations.map(v => `${v.id} (${v.nodes.length}): ${v.nodes[0].target.join(' ')}`))
}

const [base, sample, out] = process.argv.slice(2)
if (!base || !sample || !out) { console.error('usage: dashboard_journey.mjs <baseUrl> <sampleImage> <outDir>'); process.exit(2) }
fs.mkdirSync(out, { recursive: true })
const results = []
const check = (name, ok, detail = '') => { results.push({ name, ok: !!ok, detail }); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? '  — ' + detail : ''}`) }
const shot = (page, name, opts = {}) => page.screenshot({ path: path.join(out, name), ...opts })

const browser = await chromium.launch({ channel: 'chrome', headless: true })
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, colorScheme: 'light', acceptDownloads: true })
const page = await context.newPage()
const appRequests = [], consoleMsgs = [], pageErrors = [], failedReqs = [], badResponses = [], analyzePosts = []
page.on('console', m => { if (['error', 'warning'].includes(m.type())) consoleMsgs.push(`${m.type()}: ${m.text()}`) })
page.on('pageerror', e => pageErrors.push(String(e)))
page.on('requestfailed', r => failedReqs.push(`${r.method()} ${r.url()} ${r.failure()?.errorText}`))
page.on('request', r => { if (r.url().startsWith('http')) appRequests.push(r.url()) })
page.on('request', r => { if (r.method() === 'POST' && r.url().endsWith('/api/analyze')) analyzePosts.push(r.url()) })
page.on('response', r => { if (r.status() >= 400) badResponses.push(`${r.status()} ${r.request().method()} ${r.url()}`) })

const analyse = page.getByTestId('analyse')
const fileInput = page.getByTestId('file-input')

// 1. Load, branding, server readiness
const resp = await page.goto(base, { waitUntil: 'networkidle' })
check('page loads', resp.status() === 200, `HTTP ${resp.status()}`)
check('TraceLens branding in title and header', (await page.title()).startsWith('TraceLens') && (await page.locator('.brand-name').innerText()) === 'TraceLens')
const favicon = await page.evaluate(async () => (await fetch(document.querySelector('link[rel=icon]').href)).status)
check('favicon served', favicon === 200, `HTTP ${favicon}`)
await page.getByTestId('server-status').filter({ hasText: 'Ready' }).waitFor({ timeout: 180_000 })
check('server status shows ready', true, await page.getByTestId('server-status').innerText())
check('analyse disabled before an image is chosen', await analyse.isDisabled())
const vlmToggle = page.getByTestId('vlm-toggle')
check('VLM switch off and disabled on a CPU server', !(await vlmToggle.isChecked()) && await vlmToggle.isDisabled())
check('no third-party requests (fonts, analytics)', !(await page.evaluate(() => performance.getEntriesByType('resource').some(e => new URL(e.name).origin !== location.origin))))
const reloaded = await page.reload({ waitUntil: 'networkidle' })
await page.getByTestId('server-status').filter({ hasText: 'Ready' }).waitFor({ timeout: 60_000 })
check('browser refresh works', reloaded.status() === 200 && page.url() === new URL(base).href, page.url())
await shot(page, '01_initial.png', { fullPage: true })

// 2. Upload + preview
await fileInput.setInputFiles(sample)
await page.locator('img[alt="Original uploaded image"]').waitFor()
check('preview shown from a local blob URL', (await page.locator('img[alt="Original uploaded image"]').getAttribute('src')).startsWith('blob:'))
check('file name shown', (await page.getByTestId('file-name').innerText()) === path.basename(sample))
check('analyse enabled after upload', await analyse.isEnabled())

// 3. Loading state, then result
const t0 = Date.now()
const analyzeResp = page.waitForResponse(r => r.url().endsWith('/api/analyze'))
await analyse.click()
await page.getByTestId('run-status').waitFor({ timeout: 2000 })
check('loading state: busy, disabled, elapsed-time status, stop button', (await analyse.innerText()).includes('Analysing') && await analyse.isDisabled() &&
  (await analyse.getAttribute('aria-busy')) === 'true' && await page.getByTestId('cancel').isVisible())
await analyse.click({ force: true, timeout: 1000 }).catch(() => {}) // a repeated click must not send a second request
await shot(page, '02_loading.png')
const r1 = await analyzeResp
const body = await r1.json()
await page.getByTestId('verdict').waitFor()
check('analyze request 200', r1.status() === 200, `round trip in browser ${Date.now() - t0} ms`)
check('repeated click while running sent no extra request', analyzePosts.length === 1, `${analyzePosts.length} POST(s)`)
check('verdict rendered', (await page.getByTestId('verdict').innerText()) === body.verdict, body.verdict)
check('score rendered', (await page.getByTestId('score').innerText()).includes((body.ai_probability * 100).toFixed(1) + '%'), await page.getByTestId('score').innerText())
check('region count rendered', (await page.getByTestId('regions').innerText()) === `${body.evidence_regions} region${body.evidence_regions === 1 ? '' : 's'}`)
check('top artifact category rendered', (await page.getByTestId('top-category').innerText()).length > 0, await page.getByTestId('top-category').innerText())
check('7 artifact rows', (await page.getByTestId('artifact-list').locator('li').count()) === 7)
check('timings shown are the real server values', (await page.getByTestId('timings').innerText()).includes(body.inference_seconds.toFixed(2)))
check('screen-reader announcement of the result', (await page.getByTestId('announcer').innerText()).includes(body.verdict))
const overlay = page.getByTestId('evidence-image')
check('evidence overlay decoded', await overlay.evaluate(img => img.complete && img.naturalWidth > 0 && img.src.startsWith('data:image/png')))
await shot(page, '03_result.png', { fullPage: true })
let violations = await axeViolations(page)
check('axe WCAG 2.1 AA: no violations on the result view (light)', violations.length === 0, violations.join(' | '))

// 4. Evidence views, compare, zoom/pan
for (const label of ['Score map', 'Region outlines', 'Unaltered crop']) {
  const tab = page.getByRole('tab', { name: label })
  if (!(await tab.count())) { check(`evidence view "${label}" available`, label === 'Unaltered crop' && !body.evidence_crop, 'no crop for this image'); continue }
  await tab.click()
  const ok = await overlay.evaluate(img => img.complete && img.naturalWidth > 0)
  check(`evidence view "${label}" renders`, ok && (await tab.getAttribute('aria-selected')) === 'true')
}
await page.getByRole('tab', { name: 'Overlay' }).click()
await page.getByRole('button', { name: 'Zoom in' }).click()
await page.getByRole('button', { name: 'Zoom in' }).click()
check('zoom in', (await page.getByTestId('zoom-level').innerText()) === '156%', await page.getByTestId('zoom-level').innerText())
const frame = page.locator('.frame').first()
const before = await page.locator('.frame-content').first().getAttribute('style')
const box = await frame.boundingBox()
await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2)
await page.mouse.down(); await page.mouse.move(box.x + box.width / 2 + 80, box.y + box.height / 2 + 40, { steps: 5 }); await page.mouse.up()
const after = await page.locator('.frame-content').first().getAttribute('style')
check('drag pans the zoomed image (both panels stay in sync)', before !== after && after === await page.locator('.frame-content').nth(1).getAttribute('style'), after)
await frame.focus(); await page.keyboard.press('0')
check('keyboard 0 resets zoom', (await page.getByTestId('zoom-level').innerText()) === '100%')
await page.keyboard.press('+')
check('keyboard + zooms', (await page.getByTestId('zoom-level').innerText()) === '125%')
await page.getByRole('button', { name: 'Reset zoom' }).click()
await page.getByTestId('compare').click()
await page.getByTestId('compare-slider').fill('25')
check('compare slider view', await page.locator('.compare-top').evaluate(el => el.style.clipPath.includes('75%')))
await shot(page, '04_compare.png')
await page.getByRole('button', { name: 'Side by side' }).click()

// 5. Report download + VLM status
const sections = await page.getByTestId('report').locator('h3').allInnerTexts()
check('report sections rendered', sections.length >= 3, sections.join(' | '))
const [download] = await Promise.all([page.waitForEvent('download'), page.getByTestId('download-report').click()])
const reportPath = path.join(out, download.suggestedFilename())
await download.saveAs(reportPath)
const reportText = fs.readFileSync(reportPath, 'utf8')
check('report wording: model score, not probability or certainty', reportText.includes('AI-generated model score') && reportText.includes('Category score') &&
  !/AI probability|Category probability|\bAuthentic\b/.test(reportText) && /^(Not flagged|Flagged) as AI-generated/m.test(reportText))
check('verdict label is a flag, not a certainty', ['Flagged as AI-generated', 'Not flagged as AI-generated'].includes(body.verdict), body.verdict)
check('report downloads with image name and full text', download.suggestedFilename() === `tracelens-report-${path.basename(sample).replace(/\.[^.]+$/, '')}.txt` &&
  reportText.startsWith('TraceLens analysis report') && reportText.includes(body.report.split('\n')[0]), download.suggestedFilename())
const vlmText = await page.getByTestId('vlm-text').innerText()
check('VLM panel explains it is unavailable on this server', /not available/i.test(vlmText), vlmText.slice(0, 80))

const footerLink = page.getByTestId('attribution-link')
check('footer attribution link points to ATTRIBUTION.md', await footerLink.isVisible() &&
  (await footerLink.getAttribute('href')).endsWith('/blob/main/ATTRIBUTION.md') && (await footerLink.getAttribute('rel')) === 'noreferrer',
  await footerLink.getAttribute('href'))

// 6. Theme
await page.getByRole('button', { name: 'Switch to dark theme' }).click()
check('dark theme applied', (await page.evaluate(() => document.documentElement.dataset.theme)) === 'dark')
await page.evaluate(() => window.scrollTo(0, 0))
await shot(page, '05_dark.png', { fullPage: true })
violations = await axeViolations(page)
check('axe WCAG 2.1 AA: no violations on the result view (dark)', violations.length === 0, violations.join(' | '))
await page.getByRole('button', { name: 'Switch to light theme' }).click()

// 7. Invalid inputs
await fileInput.setInputFiles({ name: 'notes.txt', mimeType: 'text/plain', buffer: Buffer.from('hello') })
let err = await page.getByTestId('input-error').innerText()
check('client rejects a .txt file', err.includes('PNG, JPEG or WebP'), err)
check('previous result kept after a rejected file', await page.getByTestId('verdict').isVisible())
await fileInput.setInputFiles({ name: 'big.png', mimeType: 'image/png', buffer: Buffer.alloc(21 * 1024 * 1024) })
check('client rejects > 20 MB', (await page.getByTestId('input-error').innerText()).includes('20 MB'))
await fileInput.setInputFiles({ name: 'empty.png', mimeType: 'image/png', buffer: Buffer.alloc(0) })
check('client rejects an empty file', (await page.getByTestId('input-error').innerText()).includes('empty'))
await fileInput.setInputFiles({ name: 'corrupt.png', mimeType: 'image/png', buffer: Buffer.from('not really a png') })
check('selecting a new image clears the old result and error', !(await page.getByTestId('input-error').count()) && !(await page.getByTestId('verdict').count()))
await analyse.click()
await page.getByTestId('run-error').waitFor()
err = await page.getByTestId('run-error').innerText()
check('server error for a corrupt PNG shown', err.includes('Cannot decode'), err)
check('analyse usable again after an error', await analyse.isEnabled())
await shot(page, '06_invalid_corrupt.png')
await page.getByRole('button', { name: 'Clear' }).click()

// 8. Mobile: menu behaviour and layout
await page.setViewportSize({ width: 390, height: 844 })
await page.evaluate(() => window.scrollTo(0, 0))
const menu = page.getByRole('button', { name: 'Open menu' })
check('mobile menu button visible, nav hidden', await menu.isVisible() && !(await page.locator('#site-nav').isVisible()))
await menu.click()
check('menu opens with aria-expanded=true', (await page.getByRole('button', { name: 'Close menu' }).getAttribute('aria-expanded')) === 'true' && await page.locator('#site-nav').isVisible())
await shot(page, '07_mobile_menu.png')
await page.keyboard.press('Escape')
check('Escape closes the menu and returns focus to the button', !(await page.locator('#site-nav').isVisible()) &&
  (await page.evaluate(() => document.activeElement?.getAttribute('aria-controls'))) === 'site-nav')
await page.getByRole('button', { name: 'Open menu' }).click()
await page.locator('#site-nav').getByRole('link', { name: 'Method' }).click()
check('choosing a link closes the menu', !(await page.locator('#site-nav').isVisible()))
const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)
check('no horizontal overflow at 390 px', overflow <= 0, `${overflow}px`)
await page.evaluate(() => window.scrollTo(0, 0))
await shot(page, '08_mobile.png')

// Console / network
const prefix = new URL('.', base).href // the app must stay inside the path it is served from
const outside = appRequests.filter(u => !u.startsWith(prefix))
check(`every request stays under ${new URL(prefix).pathname}`, outside.length === 0, outside.join(' | ') || `${appRequests.length} requests`)
const deliberate = badResponses.filter(s => /^400 POST .*\/api\/analyze$/.test(s))
const unexpected = badResponses.filter(s => !deliberate.includes(s))
check('no uncaught page errors', pageErrors.length === 0, pageErrors.join(' | '))
check('no failed network requests', failedReqs.length === 0, failedReqs.join(' | '))
check('no unexpected HTTP errors (only the deliberate corrupt upload)', unexpected.length === 0 && deliberate.length === 1, `deliberate=${deliberate.length}; unexpected=${unexpected.join(' | ')}`)
const unexpectedConsole = consoleMsgs.filter(m => !/Failed to load resource: the server responded with a status of 400/.test(m))
check('no unexpected console errors/warnings', unexpectedConsole.length === 0, JSON.stringify(consoleMsgs))

fs.writeFileSync(path.join(out, 'results.json'), JSON.stringify({ base, results, consoleMsgs, pageErrors, failedReqs, badResponses, analyzePosts: analyzePosts.length }, null, 2))
await browser.close()
const failed = results.filter(r => !r.ok).length
console.log(`\n${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
