import 'fake-indexeddb/auto';
import { TABLES } from './replay';
import Dexie from 'dexie';
import { describe, expect, it } from 'vitest';
import { DexieStore } from './dexie-store';
import { MemoryStore, type LocalStore } from './store';
import { player } from './testing/fixtures';
import type { PullResponse } from './types';

const pull = (over: Partial<PullResponse> = {}, changes: Partial<PullResponse['changes']> = {}): PullResponse => ({
	cursor: 1,
	data_id: 'data-1',
	last_mutation_id: 0,
	rejections: [],
	...over,
	changes: { ...(Object.fromEntries(TABLES.map((t) => [t, []])) as unknown as PullResponse['changes']), ...changes }
});

const ana = { id: crypto.randomUUID(), program_id: crypto.randomUUID(), name: 'Ana' };
const rejection = (id: number) => ({ mutation_id: id, name: 'player.put', args: {}, reason: 'No' });

let n = 0;
const stores: [string, () => LocalStore][] = [
	['MemoryStore', () => new MemoryStore()],
	['DexieStore', () => new DexieStore(`test-${n++}`)]
];

describe.each(stores)('%s', (_name, make) => {
	it('creates a client id once and keeps it', async () => {
		const store = make();
		const first = await store.load();
		expect(first.clientId).toMatch(/^[0-9a-f-]{36}$/);
		expect((await store.load()).clientId).toBe(first.clientId);
		expect(first).toMatchObject({ cursor: 0, lastMutationId: 0, pending: [], rejections: [] });
	});

	it('records which device its client id belongs to, and can start a new client id keeping the queue', async () => {
		const store = make();
		const first = (await store.load()).clientId;
		expect((await store.load()).deviceId).toBeNull();
		await store.enqueue(player());
		await store.applyPull(pull({ cursor: 7, last_mutation_id: 0 }, { players: [{ ...ana, deleted: false, version: 7 }] }));

		await store.bindDevice('device-1', { newClient: false });
		expect(await store.load()).toMatchObject({ clientId: first, deviceId: 'device-1' });

		await store.bindDevice('device-2', { newClient: true });
		const snap = await store.load();
		expect(snap).toMatchObject({ deviceId: 'device-2', lastMutationId: 0, cursor: 7 });
		expect(snap.clientId).not.toBe(first);
		expect(snap.pending.map((m) => m.id)).toEqual([1]);
		expect(snap.base.players.get(ana.id)).toEqual(ana);
		// Numbering carries on, so mutation ids stay unique on this device.
		expect((await store.enqueue(player())).id).toBe(2);
	});

	it("keeps the user's scope from the last pull", async () => {
		const store = make();
		expect((await store.load()).scope).toBeNull();
		const scope = { id: 'scope-1', org_admin: false, roles: { [ana.program_id]: ['games' as const] } };
		await store.applyPull(pull({ scope }));
		expect((await store.load()).scope).toEqual(scope);
		await store.applyPull(pull({ scope: null }));
		expect((await store.load()).scope).toBeNull();
	});

	it('numbers mutations in order', async () => {
		const store = make();
		const a = await store.enqueue(player());
		const b = await store.enqueue(player());
		expect([a.id, b.id]).toEqual([1, 2]);
		expect((await store.load()).pending.map((m) => m.id)).toEqual([1, 2]);
	});

	it('applies a pull: rows, tombstones, cursor, confirmed mutations and rejections', async () => {
		const store = make();
		await store.enqueue(player());
		await store.enqueue(player());
		await store.applyPull(
			pull(
				{ cursor: 7, last_mutation_id: 1, rejections: [rejection(1)] },
				{
					players: [{ ...ana, deleted: false, version: 7 }],
					results: [{ drill_run_id: 'r', player_id: ana.id, value: 3, setup: null, deleted: false, version: 7 }]
				}
			)
		);

		let snap = await store.load();
		expect(snap.cursor).toBe(7);
		expect(snap.lastMutationId).toBe(1);
		expect(snap.pending.map((m) => m.id)).toEqual([2]);
		expect(snap.base.players.get(ana.id)).toEqual(ana);
		expect(snap.base.results.size).toBe(1);
		expect(snap.rejections).toEqual([rejection(1)]);

		await store.applyPull(
			pull({ cursor: 8, last_mutation_id: 1 }, { players: [{ ...ana, deleted: true, version: 8 }] })
		);
		snap = await store.load();
		expect(snap.base.players.size).toBe(0);
	});

	it('keeps one copy of each rejection and dismisses them', async () => {
		const store = make();
		await store.applyPull(pull({ rejections: [rejection(2), rejection(1)] }));
		await store.applyPull(pull({ rejections: [rejection(1)] }));
		expect((await store.load()).rejections.map((r) => r.mutation_id)).toEqual([1, 2]);

		await store.dismissRejection(1);
		expect((await store.load()).rejections.map((r) => r.mutation_id)).toEqual([2]);
	});

	it('remembers the data id of the last pull', async () => {
		const store = make();
		expect((await store.load()).dataId).toBeNull();
		await store.applyPull(pull({ data_id: 'data-7' }));
		expect((await store.load()).dataId).toBe('data-7');
	});

	it('restartBase drops the base and cursor but keeps the client id, queue and rejections', async () => {
		const store = make();
		const { clientId } = await store.load();
		await store.enqueue(player());
		await store.enqueue(player());
		await store.applyPull(
			pull({ cursor: 7, rejections: [rejection(1)] }, { players: [{ ...ana, deleted: false, version: 7 }] })
		);

		await store.restartBase();

		const snap = await store.load();
		expect(snap).toMatchObject({ clientId, cursor: 0, dataId: null });
		expect(snap.base.players.size).toBe(0);
		expect(snap.pending.map((m) => m.id)).toEqual([1, 2]);
		expect(snap.rejections).toEqual([rejection(1)]);
		expect((await store.enqueue(player())).id).toBe(3);
	});

	it('reset starts over as a new client', async () => {
		const store = make();
		const { clientId } = await store.load();
		await store.enqueue(player());
		await store.reset();

		const snap = await store.load();
		expect(snap.clientId).not.toBe(clientId);
		expect(snap.pending).toEqual([]);
		expect((await store.enqueue(player())).id).toBe(1);
	});
});

describe('DexieStore schema upgrades', () => {
	it('keeps pending changes when upgrading from version 1, and drops the old base', async () => {
		// A database as version 1 of the app left it.
		const old = new Dexie('courtside-upgrade-test');
		old.version(1).stores({
			players: 'id',
			drills: 'id',
			runs: 'id',
			results: 'key, drill_run_id',
			pending: 'id',
			rejections: 'mutation_id',
			meta: 'key'
		});
		await old.table('players').put({ id: 'p1', name: 'Ana', jersey: '4', active: true });
		await old.table('pending').bulkPut([
			{ id: 1, name: 'player.put', args: { id: 'p1', name: 'Ana B' } },
			{ id: 2, name: 'player.put', args: { id: 'p2', name: 'Bea' } }
		]);
		await old.table('meta').bulkPut([
			{ key: 'client_id', value: 'old-client' },
			{ key: 'cursor', value: 41 },
			{ key: 'next_mutation_id', value: 3 }
		]);
		old.close();

		// Opening upgrades through every later version (2, then 3).
		const store = new DexieStore('upgrade-test');
		const snap = await store.load();

		expect(snap.pending.map((m) => m.id)).toEqual([1, 2]);
		expect(snap).toMatchObject({ clientId: 'old-client', cursor: 0, dataId: null });
		expect(snap.base.players.size).toBe(0);
		expect((await store.enqueue(player())).id).toBe(3);
	});
});

describe('DexieStore upgrade to games (version 3)', () => {
	it('adds games and plays, keeps the queue, and starts the base over', async () => {
		const v2 = new Dexie('courtside-v3-test');
		v2.version(2).stores({
			...Object.fromEntries(
				['programs', 'seasons', 'teams', 'players', 'roster_entries', 'drills', 'runs', 'results'].map((t) => [
					`base_${t}`,
					'key'
				])
			),
			pending: 'id',
			rejections: 'mutation_id',
			meta: 'key'
		});
		await v2.table('base_players').put({ key: 'p1', id: 'p1', program_id: 'g', name: 'Ana' });
		await v2.table('pending').put({ id: 1, name: 'player.put', args: { id: 'p1', name: 'Ana B' } });
		await v2.table('meta').bulkPut([
			{ key: 'client_id', value: 'v2-client' },
			{ key: 'cursor', value: 99 },
			{ key: 'next_mutation_id', value: 2 }
		]);
		v2.close();

		const store = new DexieStore('v3-test');
		const snap = await store.load();
		expect(snap).toMatchObject({ clientId: 'v2-client', cursor: 0 });
		expect(snap.pending.map((m) => m.id)).toEqual([1]);
		expect(snap.base.players.size).toBe(0);
		expect(snap.base.games.size).toBe(0);
		expect(snap.base.plays.size).toBe(0);
	});
});
