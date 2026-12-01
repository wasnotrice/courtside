// The two things a coach opens the app to do: start a game and start a practice. Also
// that an organization admin, who holds no program roles of their own, can do both:
// they once saw neither button, because only the Coach, Games and Practice roles
// showed them.
import { devices, expect, test, type Browser, type Page } from '@playwright/test';

const PREFIX = 'E2E ';
const DRILL = 'E2E basics drill';
const COACH = 'dev-phone-token'; // every role (server/priv/repo/seeds.exs)
const ORG_ADMIN = 'dev-admin-token'; // an organization admin with no roles

async function phone(browser: Browser, token: string): Promise<Page> {
	const context = await browser.newContext({
		...devices['iPhone 13'],
		baseURL: process.env.COURTSIDE_URL ?? 'https://localhost:5173',
		ignoreHTTPSErrors: true
	});
	const page = await context.newPage();
	await page.goto(`/#token=${token}`);
	await expect(page.getByText('All saved')).toBeVisible();
	return page;
}

const tab = (page: Page, name: string) => page.locator('nav.tabs').getByRole('button', { name: new RegExp(`^${name}`) });

async function gamesList(page: Page) {
	await tab(page, 'Games').click();
	await page.getByRole('tab', { name: 'Games', exact: true }).click();
}

/** Starts a game against `opponent` and lands on its live screen. */
async function newGame(page: Page, opponent: string) {
	await gamesList(page);
	await page.getByRole('button', { name: '+ New game' }).click();
	await page.locator('.sheet').getByPlaceholder('Lincoln').fill(opponent);
	await page.locator('.sheet').getByRole('button', { name: 'Create game' }).click();
	await expect(page.locator('header.game')).toBeVisible();
}

/** Starts today's practice with the drill, making the drill the first time. Lands on its entry screen. */
async function startPractice(page: Page) {
	await tab(page, 'Practice').click();
	await page.getByRole('button', { name: '+ Add a drill' }).click();
	const sheet = page.locator('.sheet');
	const existing = sheet.getByRole('button', { name: new RegExp(DRILL) });
	if (await existing.count()) {
		await existing.click();
		await sheet.getByRole('button', { name: 'Start' }).click();
	} else {
		await sheet.getByRole('button', { name: '+ New drill' }).click();
		await sheet.getByLabel('Name').fill(DRILL);
		await sheet.getByRole('button', { name: 'Create and start' }).click();
	}
	await expect(page.getByRole('heading', { level: 1, name: DRILL })).toBeVisible();
}

/** How many of this test's drill runs the server still has, asking as the coach's phone does. */
async function liveRuns(page: Page): Promise<number> {
	const response = await page.request.get(`/api/pull?client_id=e2e-check-${Date.now()}`, {
		headers: { authorization: `Bearer ${COACH}` }
	});
	const { changes } = (await response.json()) as {
		changes: Record<'drills' | 'runs', { id: string; deleted: boolean; name?: string; drill_id?: string }[]>;
	};
	const ours = new Set(changes.drills.filter((d) => d.name === DRILL).map((d) => d.id));
	return changes.runs.filter((r) => !r.deleted && ours.has(r.drill_id!)).length;
}

/** Deletes the games and practice drills these tests made, so the dev database stays as it was. */
test.afterEach(async ({ browser }) => {
	const page = await phone(browser, COACH);
	await gamesList(page);
	const games = page.locator('.card', { hasText: PREFIX });
	while (await games.count()) {
		await games.first().click();
		await page.locator('header .title').click();
		await page.locator('.sheet').getByRole('button', { name: 'Delete game' }).click();
		await page.locator('.sheet').getByRole('button', { name: 'Delete game' }).click();
		await expect(page.locator('header.game')).toHaveCount(0);
		await expect(page.getByText('All saved')).toBeVisible();
	}
	await tab(page, 'Practice').click();
	const runs = page.locator('.card', { hasText: DRILL });
	while (await runs.count()) {
		const before = await runs.count();
		await runs.first().click();
		await page.getByRole('button', { name: 'Remove this drill from the practice' }).click();
		await page.locator('.sheet').getByRole('button', { name: /^Remove/ }).click();
		// Back on the list without it: the change is queued, so "All saved" means it's sent.
		await expect(runs).toHaveCount(before - 1);
		await expect(page.getByText('All saved')).toBeVisible();
	}
	// "All saved" can show for a moment before the last removal is queued, so ask the server.
	await expect.poll(() => liveRuns(page), { message: 'practice runs left on the server' }).toBe(0);
	await page.context().close();
});

test('a coach starts a game, and it is in the list', async ({ browser }) => {
	const opponent = PREFIX + Date.now().toString(36);
	const page = await phone(browser, COACH);
	await newGame(page, opponent);
	await page.locator('header .back').click();
	await expect(page.locator('.card', { hasText: opponent })).toContainText('Live');
});

test('a coach starts a practice and enters a result', async ({ browser }) => {
	const page = await phone(browser, COACH);
	await startPractice(page);
	await page.locator('.prow').first().click();
	await page.getByRole('group', { name: 'Number pad' }).getByRole('button', { name: '7', exact: true }).click();
	await page.getByRole('group', { name: 'Number pad' }).getByRole('button', { name: 'Next ›' }).click();
	await expect(page.getByText('All saved')).toBeVisible();
	await expect(page.locator('.sum')).toContainText('1 of');
	await page.getByRole('button', { name: '‹ Practice' }).click();
	await expect(page.locator('.card', { hasText: DRILL })).toContainText('1 of');
});

test('an organization admin with no roles can start a game and a practice', async ({ browser }) => {
	const page = await phone(browser, ORG_ADMIN);
	const opponent = PREFIX + Date.now().toString(36);
	await newGame(page, opponent);
	await page.locator('header .back').click();
	await expect(page.locator('.card', { hasText: opponent })).toBeVisible();

	await startPractice(page);
	await expect(page.getByText('All saved')).toBeVisible();
});
