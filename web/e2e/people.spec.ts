// An admin invites someone, who signs in on their own phone with the code emailed to
// them. Both emails land in the dev mailbox (http://localhost:4000/dev/mailbox).
import { devices, expect, test, type Browser } from '@playwright/test';
import { codesFor, MAIL_WAIT, mailTo } from './mailbox';

const BASE = process.env.COURTSIDE_URL ?? 'https://localhost:5173';

async function phone(browser: Browser, hash = '') {
	const context = await browser.newContext({ ...devices['iPhone 13'], baseURL: BASE, ignoreHTTPSErrors: true });
	const page = await context.newPage();
	await page.goto('/' + hash);
	return page;
}

test('an admin invites someone, who signs in with an emailed code', async ({ browser }) => {
	// Unique per run: devices are named for the first name ("Jordan…'s phone").
	const run = Date.now().toString(36);
	const email = `e2e-${run}@example.com`;
	const first = `Jordan${run}`;

	// The dev user is an admin of the seed's program.
	const admin = await phone(browser, '#token=dev-phone-token');
	await expect(admin.getByText('All saved')).toBeVisible();
	await admin.locator('nav.tabs').getByRole('button', { name: /^More/ }).click();
	await admin.getByRole('button', { name: /^People/ }).click();
	await admin.getByRole('button', { name: 'Invite someone' }).click();
	await admin.getByLabel('Name').fill(`${first} Reyes`);
	await admin.getByLabel('Email').fill(email);
	await admin.getByRole('button', { name: 'Invite', exact: true }).click();
	// In the list (the toast names them too).
	await expect(admin.locator('.person', { hasText: `${first} Reyes` })).toContainText(/Invited, expires/);

	await expect.poll(async () => (await mailTo(email)).length, MAIL_WAIT).toBe(1);
	expect((await mailTo(email))[0].text_body).toContain('Add to Home Screen');

	// Jordan signs in on a phone of their own.
	const jordan = await phone(browser);
	await jordan.getByLabel('Email').fill(email);
	await jordan.getByRole('button', { name: 'Email me a code' }).click();
	await expect.poll(async () => (await mailTo(email)).length, MAIL_WAIT).toBe(2);
	const [code] = await codesFor(email);
	await jordan.getByLabel('Code').fill(code);
	await jordan.getByRole('button', { name: 'Sign in' }).click();
	await expect(jordan.getByText('All saved')).toBeVisible();

	// Jordan has only the Games role: games yes, practice and the roster no.
	const tab = (name: string) => jordan.locator('nav.tabs').getByRole('button', { name: new RegExp(`^${name}`) });
	await tab('Games').click();
	await expect(jordan.getByRole('button', { name: '+ New game' })).toBeVisible();
	await tab('Practice').click();
	await expect(jordan.getByRole('heading', { level: 1 })).toBeVisible();
	await expect(jordan.getByRole('button', { name: '+ Add a drill' })).toHaveCount(0);
	await tab('Roster').click();
	await expect(jordan.getByText('Only a coach can change the roster.')).toBeVisible();
	// A player opens read-only, with their history still in reach.
	await jordan.locator('.prow-r').first().click();
	await expect(jordan.getByRole('button', { name: 'Name history' })).toBeVisible();
	await expect(jordan.getByRole('button', { name: 'Save', exact: true })).toHaveCount(0);
	await jordan.keyboard.press('Escape');
	await tab('More').click();
	await expect(jordan.getByRole('button', { name: /^People/ })).toHaveCount(0);

	// The admin now sees Jordan's phone among the devices.
	await admin.getByRole('button', { name: '‹ More' }).click();
	await admin.getByRole('button', { name: /^Devices/ }).click();
	await expect(admin.getByText(`${first}'s phone`)).toBeVisible();

	// Removing Jordan from the program signs their phone out.
	await admin.getByRole('button', { name: '‹ More' }).click();
	await admin.getByRole('button', { name: /^People/ }).click();
	const row = admin.locator('.person', { hasText: `${first} Reyes` });
	await row.getByRole('button', { name: 'Edit' }).click();
	await row.getByRole('checkbox', { checked: true }).uncheck();
	await row.getByRole('button', { name: /^Remove from/ }).click();
	await expect(admin.locator('.person', { hasText: `${first} Reyes` })).toHaveCount(0);
	await jordan.reload();
	await expect(jordan.getByText('Sign in', { exact: true })).toBeVisible();
});
