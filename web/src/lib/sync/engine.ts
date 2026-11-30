// The sync engine: the only thing the UI talks to. It owns the base (server
// state as last pulled), the queue of pending mutations and the view (base +
// pending replayed), and runs the push/pull loop.
//
// Everything below this boundary (store, transport, replay) could be swapped
// for PowerSync, Replicache and the like, as long as the engine keeps the same
// surface: `snapshot`, `subscribe`, `mutate`, `sync`, `setOffline`,
// `dismissRejection` and `reset`.

import { apply, MutationError } from './mutators';
import { withCreatedPrograms } from './permissions';
import { applyPull, computeView, TABLES, type View } from './replay';
import { addUnique, type LocalStore } from './store';
import { emptyState } from './types';
import { isUnauthorized, type PokeSource, type Transport } from './transport';
import type { MutationInput, PendingMutation, PullResponse, Rejection, Scope, State } from './types';

const noChanges = () => Object.fromEntries(TABLES.map((t) => [t, []])) as unknown as PullResponse['changes'];

/**
 * `notSetUp`: the server refused this phone's device token (a 401). Pending changes
 * stay queued, and there's no retrying on a timer, since the token won't start
 * working by itself; the next `sync()` (after a token is entered, a poke, a
 * reconnect or the periodic pull) tries again.
 */
export type Phase = 'idle' | 'syncing' | 'retrying' | 'offline' | 'notSetUp';

export interface SyncSnapshot {
	/** What the UI shows: the server's data plus this device's pending changes. */
	view: State;
	clientId: string;
	cursor: number;
	/** The server data id the base was pulled from; null before the first pull. */
	dataId: string | null;
	/** This phone's user's scope, from the last pull; null until one arrives (allows everything). */
	scope: Scope | null;
	lastMutationId: number;
	pending: readonly PendingMutation[];
	/** Pending mutations that no longer apply locally, by id, with the reason. */
	skipped: ReadonlyMap<number, string>;
	/** Server rejections the coach hasn't dismissed. */
	rejections: readonly Rejection[];
	/** True when the "simulate offline" switch is on. */
	offline: boolean;
	phase: Phase;
	lastError: string | null;
	lastSyncedAt: Date | null;
}

export type MutateResult = { ok: true } | { ok: false; reason: string };

/**
 * The most mutations sent in one push. The server refuses more than 500
 * (Courtside.Sync.max_mutations/0); a longer queue goes in several rounds.
 */
export const PUSH_BATCH = 200;

export interface EngineOptions {
	store: LocalStore;
	/**
	 * The device (token) this phone syncs as. Tests may leave it out. See "switching
	 * devices" below.
	 */
	deviceId?: string;
	/**
	 * The device this phone was set up as before, with a transport using its token,
	 * until the switch is settled. `forget` is called once it is.
	 */
	previousDevice?: { id: string; transport: Transport; forget(): Promise<void> };
	transport: Transport;
	pokes?: PokeSource;
	/** How often to pull while the page is visible. */
	pollMs?: number;
	maxBackoffMs?: number;
}

export class SyncEngine {
	private base!: State;
	private viewCache!: View;
	private clientId!: string;
	private cursor = 0;
	private dataId: string | null = null;
	private scope: Scope | null = null;
	private lastMutationId = 0;
	/** The device the client id belongs to (LocalStore.bindDevice). */
	private boundDevice: string | null = null;
	private pending: PendingMutation[] = [];
	private rejections: Rejection[] = [];
	private offline = false;
	private phase: Phase = 'idle';
	private lastError: string | null = null;
	private lastSyncedAt: Date | null = null;

	private current!: SyncSnapshot;
	private listeners = new Set<(s: SyncSnapshot) => void>();

	private looping = false;
	private closed = false;
	private running: Promise<void> = Promise.resolve();
	private again = false;
	private failures = 0;
	private retryTimer: ReturnType<typeof setTimeout> | null = null;
	private mutations: Promise<unknown> = Promise.resolve();
	private teardown: (() => void)[] = [];

	private constructor(private readonly opts: EngineOptions) {}

	/** Loads local state. Call `start()` to begin syncing in the background. */
	static async open(opts: EngineOptions): Promise<SyncEngine> {
		const engine = new SyncEngine(opts);
		await engine.load();
		return engine;
	}

	get snapshot(): SyncSnapshot {
		return this.current;
	}

	subscribe(listener: (s: SyncSnapshot) => void): () => void {
		this.listeners.add(listener);
		listener(this.current);
		return () => this.listeners.delete(listener);
	}

	/**
	 * Validates against the current view and queues the mutation. Returns the
	 * reason if it doesn't apply, in which case nothing is queued.
	 */
	mutate(input: MutationInput): Promise<MutateResult> {
		// Serialized, so each mutation is validated against the one before it.
		const result = this.mutations.then(async (): Promise<MutateResult> => {
			try {
				apply(this.viewCache.state, input, this.effectiveScope());
			} catch (e) {
				if (e instanceof MutationError) return { ok: false, reason: e.message };
				throw e;
			}

			const queued = await this.opts.store.enqueue(input);
			this.pending = [...this.pending, queued];
			this.recompute();
			void this.sync();
			return { ok: true };
		});
		this.mutations = result.catch(() => {});
		return result;
	}

	/**
	 * Pushes pending mutations, then pulls. Calls made while a round is running
	 * queue one more round, so push and pull never overlap.
	 */
	sync(): Promise<void> {
		if (this.closed) return this.running;
		this.clearRetry();
		this.again = true;
		if (!this.looping) {
			this.looping = true;
			this.running = this.loop();
		}
		return this.running;
	}

	/** The "simulate offline" switch: no requests go out and pokes are ignored. */
	setOffline(offline: boolean) {
		this.offline = offline;
		this.clearRetry();
		this.phase = offline ? 'offline' : 'idle';
		this.emit();
		if (!offline) void this.sync();
	}

	async dismissRejection(mutationId: number) {
		await this.opts.store.dismissRejection(mutationId);
		this.rejections = this.rejections.filter((r) => r.mutation_id !== mutationId);
		this.emit();
	}

	/** Erases this device's data, pending changes included, and starts over as a new client. */
	async reset() {
		await this.running;
		await this.opts.store.reset();
		await this.load();
		void this.sync();
	}

	/** Syncs now and on pokes, on reconnect and periodically while the page is visible. */
	start() {
		const sync = () => void this.sync();
		if (this.opts.pokes) this.teardown.push(this.opts.pokes.subscribe(sync));

		if (typeof window !== 'undefined') {
			const onOnline = () => {
				this.failures = 0;
				sync();
			};
			const onVisible = () => document.visibilityState === 'visible' && sync();
			const timer = setInterval(onVisible, this.opts.pollMs ?? 30_000);
			window.addEventListener('online', onOnline);
			document.addEventListener('visibilitychange', onVisible);
			this.teardown.push(() => {
				clearInterval(timer);
				window.removeEventListener('online', onOnline);
				document.removeEventListener('visibilitychange', onVisible);
			});
		}

		sync();
	}

	stop() {
		this.clearRetry();
		for (const fn of this.teardown.splice(0)) fn();
	}

	/**
	 * Stops for good: no more rounds, and waits for one already running, so nothing is
	 * written after, for example, its data is deleted on signing out.
	 */
	async close() {
		this.closed = true;
		this.stop();
		await this.running;
	}

	// --- internals -------------------------------------------------------------

	private async load() {
		const { store, deviceId, previousDevice } = this.opts;
		let snap = await store.load();
		if (deviceId && snap.deviceId === null) {
			// The first device to sync claims the client id.
			await store.bindDevice(deviceId, { newClient: false });
			snap = await store.load();
		} else if (deviceId && snap.deviceId === deviceId) {
			await previousDevice?.forget();
		}
		this.boundDevice = snap.deviceId;
		this.clientId = snap.clientId;
		this.cursor = snap.cursor;
		this.dataId = snap.dataId;
		this.scope = snap.scope;
		this.lastMutationId = snap.lastMutationId;
		this.base = snap.base;
		this.pending = snap.pending;
		this.rejections = snap.rejections;
		this.failures = 0;
		this.lastError = null;
		this.lastSyncedAt = null;
		this.recompute();
	}

	private async loop() {
		try {
			// A request made during a round (a new mutation, a poke, coming back
			// online) gets another round right away, even if this one failed.
			while (this.again && !this.offline) {
				this.again = false;
				await this.round();
			}
		} finally {
			// Cleared with no await after the last check, so a sync() call can
			// never join a loop that has already decided to stop.
			this.looping = false;
		}
	}

	// --- switching devices ------------------------------------------------------
	//
	// The server refuses a client id from any device but the one that first pushed
	// with it while that device is active, and frees it once that device is revoked
	// or expired. So a phone set up as another device can't simply carry on with its
	// client id, and starting a new one blindly would resend changes the server
	// already has but hasn't confirmed (a push whose pull never came back).
	//
	// Before its first round as the new device, the engine pulls once as the old
	// device, under the old client id: that confirms what the server has, and the
	// rest is sent under a new client id. If the old device's token is refused, the
	// server has freed the client id, so the phone keeps it. If the server can't be
	// reached, the round fails and is retried, with nothing sent. Without the old
	// device's token there's no way to ask, so it starts a new client id.

	private get switching(): boolean {
		return this.opts.deviceId !== undefined && this.boundDevice !== this.opts.deviceId;
	}

	private async settleSwitch() {
		const { store, deviceId, previousDevice } = this.opts;
		let newClient = true;
		if (previousDevice && previousDevice.id === this.boundDevice) {
			try {
				const pull = await previousDevice.transport.pull(this.clientId, this.cursor);
				// Only what it says about this client's changes; rows come with the next pull.
				await this.take({
					...pull,
					cursor: this.cursor,
					data_id: this.dataId ?? pull.data_id,
					scope: this.scope,
					changes: noChanges()
				});
			} catch (e) {
				if (!isUnauthorized(e)) throw e;
				newClient = false;
			}
		}

		await store.bindDevice(deviceId!, { newClient });
		const snap = await store.load();
		this.clientId = snap.clientId;
		this.lastMutationId = snap.lastMutationId;
		this.boundDevice = deviceId!;
		await previousDevice?.forget();
	}

	private async round() {
		this.clearRetry();
		this.phase = 'syncing';
		this.emit();

		try {
			if (this.switching) await this.settleSwitch();

			// The server reports rejections only through pull (see LocalStore.applyPull).
			// A failed push doesn't stop the pull: one-way signal, or a push the
			// server keeps refusing, shouldn't also cut this device off from updates.
			let pushError: unknown = null;
			const batch = this.pending.slice(0, PUSH_BATCH);
			if (batch.length > 0) {
				await this.opts.transport
					.push({ client_id: this.clientId, mutations: batch })
					.catch((e) => (pushError = e));
			}

			let pull = await this.opts.transport.pull(this.clientId, this.cursor);

			// The server's data was recreated or restored: its versions no longer
			// line up with this cursor. Or the user's scope changed, so rows of a newly
			// granted program wouldn't arrive. Start the base over, keeping the queue.
			const restored = (this.dataId !== null && pull.data_id !== this.dataId) || pull.cursor < this.cursor;
			const rescoped = this.cursor > 0 && (pull.scope?.id ?? null) !== (this.scope?.id ?? null);
			if (restored || rescoped) {
				await this.opts.store.restartBase();
				this.base = emptyState();
				this.cursor = 0;
				pull = await this.opts.transport.pull(this.clientId, 0);
			}

			await this.take(pull);
			this.lastSyncedAt = new Date();
			if (pushError) throw pushError;
			// A full batch went out and more are queued: go again for the rest.
			if (batch.length === PUSH_BATCH && this.pending.length > 0) this.again = true;

			this.failures = 0;
			this.lastError = null;
			this.phase = 'idle';
		} catch (e) {
			this.failures++;
			this.lastError = e instanceof Error ? e.message : String(e);
			if (this.offline) this.phase = 'offline';
			else if (isUnauthorized(e)) this.phase = 'notSetUp';
			else {
				this.phase = 'retrying';
				this.scheduleRetry();
			}
		}

		this.recompute();
	}

	/** Saves a pull and takes it into memory. */
	private async take(pull: PullResponse) {
		await this.opts.store.applyPull(pull);
		this.base = applyPull(this.base, pull.changes);
		this.cursor = pull.cursor;
		this.dataId = pull.data_id;
		this.lastMutationId = pull.last_mutation_id;
		this.scope = pull.scope ?? null;
		this.pending = this.pending.filter((m) => m.id > pull.last_mutation_id);
		const rejections = [...this.rejections];
		addUnique(rejections, pull.rejections);
		this.rejections = rejections;
	}

	/** The scope from the last pull, plus the roles this phone's own new programs grant it. */
	private effectiveScope(): Scope | null {
		return withCreatedPrograms(this.scope, this.base, this.pending);
	}

	private scheduleRetry() {
		const delay = Math.min(this.opts.maxBackoffMs ?? 30_000, 1000 * 2 ** (this.failures - 1));
		this.retryTimer = setTimeout(() => {
			this.retryTimer = null;
			void this.sync();
		}, delay);
	}

	private clearRetry() {
		if (this.retryTimer) clearTimeout(this.retryTimer);
		this.retryTimer = null;
	}

	private recompute() {
		this.viewCache = computeView(this.base, this.pending, this.effectiveScope());
		this.emit();
	}

	private emit() {
		this.current = {
			view: this.viewCache.state,
			clientId: this.clientId,
			cursor: this.cursor,
			dataId: this.dataId,
			scope: this.scope,
			lastMutationId: this.lastMutationId,
			pending: this.pending,
			skipped: this.viewCache.skipped,
			rejections: this.rejections,
			offline: this.offline,
			phase: this.phase,
			lastError: this.lastError,
			lastSyncedAt: this.lastSyncedAt
		};
		for (const listener of this.listeners) listener(this.current);
	}
}
