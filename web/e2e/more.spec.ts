// The More tab and each of its screens keep the bottom tabs, so there is always a way
// out of them.
import { devices, expect, test } from '@playwright/test';

test('every More screen keeps the tab bar, and a tab leaves it', async ({ browser }) => {
	const context = await browser.newContext({
		...devices['iPhone 13'],
		baseURL: process.env.COURTSIDE_URL ?? 'https://localhost:5173',
		ignoreHTTPSErrors: true
	});
	const page = await context.newPage();
	// The dev seed's user: an admin of the program and of the organization, so every More screen is there.
	await page.goto('/#token=dev-phone-token');
	await expect(page.getByText('All saved')).toBeVisible();

	const tabs = page.locator('nav.tabs');
	const tab = (name: string) => tabs.getByRole('button', { name: new RegExp(`^${name}`) });
	await tab('More').click();
	await expect(page.getByRole('heading', { level: 1, name: 'More' })).toBeVisible();
	await expect(tabs).toBeVisible();

	for (const screen of ['Account', 'People', 'Devices', 'Programs', 'Sync']) {
		await page.getByRole('button', { name: new RegExp(`^${screen}`) }).click();
		await expect(page.getByRole('button', { name: '‹ More' })).toBeVisible();
		await expect(tabs, `the tab bar on ${screen}`).toBeVisible();
		await page.getByRole('button', { name: '‹ More' }).click();
	}

	await tab('Games').click();
	await expect(page.getByRole('heading', { level: 1, name: 'Games' })).toBeVisible();
	await context.close();
});
