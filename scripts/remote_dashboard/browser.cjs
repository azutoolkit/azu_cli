// Opens the dashboard through the relay as a person does, and looks for what must not be there.
const assert = require('node:assert');

let chromium;
try {
  ({ chromium } = require('playwright'));
} catch {
  console.log('SKIP the browser: playwright is not installed');
  process.exit(0);
}

const [link, app] = process.argv.slice(2);

(async () => {
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 1280, height: 720 }, deviceScaleFactor: 2 });
    const page = await context.newPage();
    const problems = [];
    page.on('pageerror', (error) => problems.push(`script: ${error.message}`));
    page.on('console', (message) => message.type() === 'error' && problems.push(message.text()));
    page.on('request', (request) => request.url().startsWith(new URL(link).origin) || request.url().startsWith('data:') || problems.push(`asked ${request.url()}`));

    await page.goto(link);
    await page.waitForURL('**/dev-dashboard');
    assert.match(await page.locator('body').innerText(), /Read-only for ana/);
    // the first look starts the collection: give it something
    for (let n = 0; n < 40; n += 1) await fetch(`${app}/hello`);
    await fetch(`${app}/boom/2`);
    await page.reload();

    const tabs = await page.locator('[role=tab]').all();
    assert(tabs.length > 5, 'there are tabs');
    for (const tab of tabs) {
      await tab.click();
      const panel = page.locator(`#${await tab.getAttribute('aria-controls')}`);
      await panel.waitFor({ state: 'visible' });
    }
    console.log(`ok: ${tabs.length} tabs open in the browser`);

    assert.doesNotMatch(await page.content(), /Requests are not recorded/);
    if (process.env.AZU_SCREENSHOT) {
      await page.waitForTimeout(11000); // a page is drawn again after 10 seconds
      await page.reload();
      await tabs[0].click();
      await page.waitForTimeout(1000);
      await page.screenshot({ path: process.env.AZU_SCREENSHOT });
    }

    // the message of an error is what a visitor wrote
    const errors = await page.evaluate(async () => (await fetch('/dev-dashboard/errors.json')).json());
    await page.goto(new URL(`/dev-dashboard/errors/${errors[0].latest_id}`, link).href);
    assert.notEqual(await page.title(), 'injected');
    assert.deepEqual(problems, []);
    console.log('ok: no script failed, nothing was asked elsewhere, nothing was injected');

    // the cookie is for the relay's own name, not for whatever else listens on this machine
    assert.equal((await context.cookies(new URL('/dev-dashboard', link).href)).length, 1);
    for (const host of ['127.0.0.1', 'localhost', 'other.localhost']) {
      assert.deepEqual(await context.cookies(`http://${host}:${new URL(app).port}/dev-dashboard`), []);
    }

    // a page elsewhere cannot use the browser's session
    const other = await context.newPage();
    await other.goto(`${app}/hello`);
    const status = await other.evaluate(async (url) => (await fetch(url, { credentials: 'include' }).catch(() => ({ status: 'blocked' }))).status, new URL('/dev-dashboard', link).href);
    assert.equal(status, 'blocked');
    const answer = await other.goto(link);
    assert.equal(answer.status(), 403);
    console.log('ok: another page gets nothing, and the link works once');
  } finally {
    await browser.close();
  }
})().catch((error) => { console.error(error); process.exit(1); });
