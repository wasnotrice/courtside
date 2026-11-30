// Signing in for real: the dev user (server/priv/repo/seeds.exs) asks for a code, which
// the dev server keeps in its mailbox (http://localhost:4000/dev/mailbox), and types it
// into the app.
import { devices, expect, request, test } from '@playwright/test';

const API = process.env.COURTSIDE_API ?? 'http://localhost:4000';
const EMAIL = 'dev@example.com';

type Mail = { to: { email: string }[] | [string, string][]; text_body: string; sent_at?: string };

/** The codes the dev mailbox holds for EMAIL, newest first. */
async function codes(): Promise<string[]> {
	const api = await request.newContext();
	const { data } = (await (await api.get(`${API}/dev/mailbox/json`)).json()) as { data: Mail[] };
	await api.dispose();
	return data
		.filter((m) => JSON.stringify(m.to).includes(EMAIL))
		.map((m) => m.text_body.match(/\b\d{6}\b/)?.[0])
		.filter((c): c is string => !!c);
}

test('a phone signs in with the code emailed to its user, and signs out', async ({ browser }) => {
	const context = await browser.newContext({
		...devices['iPhone 13'],
		baseURL: process.env.COURTSIDE_URL ?? 'https://localhost:5173',
		ignoreHTTPSErrors: true
	});
	const page = await context.newPage();
	await page.goto('/');
	await expect(page.getByText('Sign in', { exact: true })).toBeVisible();

	const before = await codes();
	await page.getByLabel('Email').fill(EMAIL);
	await page.getByRole('button', { name: 'Email me a code' }).click();
	await expect(page.getByLabel('Code')).toBeVisible();

	let code: string | undefined;
	await expect
		.poll(async () => {
			const now = await codes();
			code = now.length > before.length ? now[0] : undefined;
			return code;
		})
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
