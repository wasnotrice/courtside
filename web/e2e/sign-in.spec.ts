// Signing in for real: the dev user (server/priv/repo/seeds.exs) asks for a code, which
// the dev server keeps in its mailbox (http://localhost:4000/dev/mailbox), and types it
// into the app.
import { devices, expect, test } from '@playwright/test';
import { codesFor, MAIL_WAIT } from './mailbox';

const EMAIL = 'dev@example.com';

test('a phone signs in with the code emailed to its user, and signs out', async ({ browser }) => {
	const context = await browser.newContext({
		...devices['iPhone 13'],
		baseURL: process.env.COURTSIDE_URL ?? 'https://localhost:5173',
		ignoreHTTPSErrors: true
	});
	const page = await context.newPage();
	await page.goto('/');
	await expect(page.getByText('Sign in', { exact: true })).toBeVisible();

	const before = await codesFor(EMAIL);
	await page.getByLabel('Email').fill(EMAIL);
	await page.getByRole('button', { name: 'Email me a code' }).click();
	await expect(page.getByLabel('Code')).toBeVisible();

	let code: string | undefined;
	await expect
		.poll(async () => {
			const now = await codesFor(EMAIL);
			code = now.length > before.length ? now[0] : undefined;
			return code;
		}, MAIL_WAIT)
		.toBeTruthy();

	await page.getByLabel('Code').fill(code!);
	await page.getByRole('button', { name: 'Sign in' }).click();
	await expect(page.getByText('All saved')).toBeVisible();

	await page.locator('nav.tabs').getByRole('button', { name: /^More/ }).click();
	await page.getByRole('button', { name: /^Account/ }).click();
	await expect(page.getByText(EMAIL)).toBeVisible();
	// This phone comes first; earlier runs may have left other devices of the dev user.
	await expect(page.getByText("Dev's phone").first()).toBeVisible();

	// Signing out revokes this phone and deletes its data: it's back at Sign in.
	await page.getByRole('button', { name: 'Sign out of this phone' }).click();
	await page.getByRole('button', { name: 'Yes, sign out' }).click();
	await expect(page.getByText('Sign in', { exact: true })).toBeVisible();
	await page.reload();
	await expect(page.getByText('Sign in', { exact: true })).toBeVisible();
	await context.close();
});
