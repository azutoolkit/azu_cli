// Asks for changes in edit mode as a person does; check_remote_dashboard.py answers in the terminal, each in its turn.
const assert = require('node:assert');

let chromium;
try {
  ({ chromium } = require('playwright'));
} catch {
  console.log('SKIP');
  process.exit(3);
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
    await page.goto(link);
    await page.waitForURL('**/dev-dashboard');
    assert.match(await page.locator('#azd-remote').innerText(), /EDIT MODE[\s\S]*for changes of tasks, flags/);

    const dialog = page.locator('#azd-change');
    const ask = async (button, ends, name) => {
      await button.click();
      await dialog.waitFor({ state: 'visible' });
      await dialog.getByText(/terminal/i).waitFor();
      if (process.env.AZU_SCREENSHOT && name) await page.screenshot({ path: process.env.AZU_SCREENSHOT.replace(/\.png$/, `-${name}.png`) });
      await dialog.getByText(ends).first().waitFor({ timeout: 30000 });
      const said = await dialog.innerText();
      await dialog.getByRole('button', { name: 'Close' }).click();
      return said;
    };
    const open = (text) => page.locator('[role=tab]').filter({ hasText: text }).first().click();

    await open('Task Runner');
    assert.equal(await page.locator('[data-task="users:delete"]').count(), 0, 'a task that is not for here has a button');
    await page.locator('[data-task="users:unlock"]').waitFor();
    await page.locator('#azd-task-users\\:unlock [data-argument=email]').fill('ada@example.com');
    const unlock = page.locator('[data-task="users:unlock"]');
    assert.match(await ask(unlock, /unlocked ada@example.com/, 'task'), /users:unlock/);
    assert.match(await ask(unlock, /taken back|withdrawn|nothing was changed/i), /users:unlock/);

    await page.waitForTimeout(3100); // after a no the terminal wants a moment

    await open('Features');
    const flag = page.locator('button[data-name="new_checkout"]').first();
    assert.doesNotMatch(await ask(flag, /done|made/i, 'flag'), /failed/i);
    assert.deepEqual(problems, []);

    // a page elsewhere, with the browser's cookies
    const other = await context.newPage();
    await other.goto(`${app}/hello`);
    const target = new URL('/dev-dashboard/changes', link).href;
    const forged = await other.evaluate(async (url) => {
      const body = JSON.stringify({ kind: 'tasks', name: 'users:unlock', arguments: ['email=eve@example.com'] });
      const tried = [];
      for (const mode of ['cors', 'no-cors']) {
        for (const headers of [{}, { 'X-Requested-With': 'azu-dashboard' }]) {
          tried.push(await fetch(url, { method: 'POST', mode, credentials: 'include', headers, body }).then((answer) => answer.status, () => 'blocked'));
        }
      }
      const form = Object.assign(document.createElement('form'), { method: 'POST', action: url, target: '_blank' });
      document.body.append(form);
      form.submit();
      return tried;
    }, target);
    assert(forged.every((status) => status === 'blocked' || status === 0), `a page elsewhere could ask: ${forged}`);
    await page.waitForTimeout(1000);
  } finally {
    await browser.close();
  }
})().catch((error) => { console.error(error); process.exit(1); });
