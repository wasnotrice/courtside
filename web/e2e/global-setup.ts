// Makes sure the dev database has what the tests need, once before they run: a
// season that includes today and at least two players on the first team's roster
// for it. The live-entry tests tap the second player button, which without a roster
// is Opp. Changes go through the API as the dev seed's device, like any phone's,
// and nothing is added when it's already there.
import { request, type APIRequestContext } from '@playwright/test';

const TOKEN = 'dev-phone-token'; // server/priv/repo/seeds.exs
const PLAYERS = ['E2E Ana', 'E2E Bea'];

type Row = { id: string; deleted: boolean } & Record<string, unknown>;
type Pull = { changes: Record<'teams' | 'seasons' | 'players' | 'roster_entries', Row[]> };

/** The school year a date falls in, as web/src/lib/ui/domain.ts's schoolYear(). */
function schoolYear(date: string) {
	const y = Number(date.slice(0, 4));
	const start = Number(date.slice(5, 7)) >= 8 ? y : y - 1;
	return { name: `${start}–${String(start + 1).slice(2)}`, starts_on: `${start}-08-01`, ends_on: `${start + 1}-07-31` };
}

const live = (rows: Row[]) => rows.filter((r) => !r.deleted);

async function call<T>(api: APIRequestContext, method: 'get' | 'post', path: string, data?: unknown): Promise<T> {
	const response = await api[method](path, { data });
	if (!response.ok()) throw new Error(`${method.toUpperCase()} ${path}: ${response.status()} ${await response.text()}`);
	return response.json();
}

export default async function globalSetup() {
	const api = await request.newContext({
		baseURL: process.env.COURTSIDE_URL ?? 'https://localhost:5173',
		ignoreHTTPSErrors: true,
		extraHTTPHeaders: { authorization: `Bearer ${TOKEN}` }
	});
	// A client of its own each run, so its mutation ids can start at 1.
	const clientId = `e2e-setup-${Date.now()}`;

	const { changes } = await call<Pull>(api, 'get', `/api/pull?client_id=${clientId}`);
	const team = live(changes.teams)[0];
	if (!team) throw new Error('No team in the dev database. Run `mix setup` (or `mix ecto.reset`) in server/.');

	const today = new Date().toISOString().slice(0, 10);
	const mutations: { name: string; args: Record<string, unknown> }[] = [];

	let season = live(changes.seasons).find((s) => String(s.starts_on) <= today && today <= String(s.ends_on));
	if (!season) {
		season = { id: crypto.randomUUID(), deleted: false, ...schoolYear(today) };
		mutations.push({ name: 'season.put', args: { id: season.id, ...schoolYear(today) } });
	}

	const rostered = live(changes.roster_entries).filter((r) => r.team_id === team.id && r.season_id === season.id);
	for (const [i, name] of PLAYERS.slice(rostered.length).entries()) {
		const player = crypto.randomUUID();
		mutations.push(
			{ name: 'player.put', args: { id: player, program_id: team.program_id, name } },
			{
				name: 'roster.put',
				args: { id: crypto.randomUUID(), team_id: team.id, season_id: season.id, player_id: player, jersey: String(90 + i) }
			}
		);
	}

	if (mutations.length > 0) {
		const result = await call<{ rejections: { reason: string }[] }>(api, 'post', '/api/push', {
			client_id: clientId,
			mutations: mutations.map((m, i) => ({ ...m, id: i + 1 }))
		});
		if (result.rejections.length > 0) {
			throw new Error(`Setting up the roster was refused: ${result.rejections.map((r) => r.reason).join('; ')}`);
		}
	}

	await api.dispose();
}
