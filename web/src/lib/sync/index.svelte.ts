// The UI's entry point to sync. Components read `sync.snapshot` (reactive) and
// call the engine's methods; they never touch the store or transport.

import { DexieDeviceStore, requestCode, setUpDevice, signIn, tokenFrom, type DeviceInfo } from './device';
import { signOut, type SignOutResult } from './account';
import type { Invite } from './people';
import { DexieStore } from './dexie-store';
import { SyncEngine, type SyncSnapshot } from './engine';
import {
	HttpTransport,
	lookUpDevice,
	PhoenixPokes,
	requestSignInCode,
	verifySignInCode,
	type ServerConfig
} from './transport';
import type { AccountDevice, AccountResponse, HistoryEntry, Person, ProgramDevice, Role } from './types';

export type { MutateResult, Phase, SyncSnapshot } from './engine';
export type * from './types';
export { resultKey } from './types';

/**
 * The server, from the build: VITE_COURTSIDE_API. Empty means this page's origin,
 * which in dev is Vite proxying to Phoenix. The organization comes from the
 * device token.
 */
export const baseUrl: string = import.meta.env.VITE_COURTSIDE_API ?? '';

const deviceStore = new DexieDeviceStore();

export type Startup =
	/** `notice`: why a setup link just opened didn't work, if one did. */
	| { kind: 'ready'; sync: Sync; notice: string | null }
	/** No token yet. `reason`: why a setup link didn't work, if one was opened. */
	| { kind: 'setUp'; reason: string | null };

/**
 * Stores the token from a setup link in the address bar (`#token=…`), if there is
 * one, and clears it from the address bar. Then opens sync for the stored device,
 * or asks for a link if there's none.
 */
export async function start(): Promise<Startup> {
	// A setup link opened in a tab already showing the app only changes the fragment,
	// which doesn't reload the page: start over to take it.
	window.addEventListener('hashchange', () => {
		if (/[#&]token=/.test(location.hash)) location.reload();
	});

	let reason: string | null = null;
	const hash = location.hash;
	if (/[#&]token=/.test(hash)) {
		history.replaceState(history.state, '', location.pathname + location.search);
		reason = await enterLink(hash);
	}

	const device = await deviceStore.load();
	if (!device) return { kind: 'setUp', reason };
	return { kind: 'ready', sync: await openSync(device), notice: reason };
}

/**
 * Sets up this phone from a setup link's token: only the dev phone has one (the dev
 * seeds), as sign-in is how a phone gets a token. Returns why it didn't work, or null
 * once the token is stored; reload then, to sync with it.
 */
async function enterLink(text: string): Promise<string | null> {
	const token = tokenFrom(text);
	if (!token) return "That isn't a setup link.";
	const result = await setUpDevice(token, deviceStore, (t) => lookUpDevice(baseUrl, t));
	return result.ok ? null : result.reason;
}

export interface Sync {
	readonly engine: SyncEngine;
	/** This phone's device: its name and organization. Reactive: renaming it updates it. */
	readonly device: DeviceInfo;
	readonly snapshot: SyncSnapshot;
	/**
	 * Whether the browser agreed to keep local data even when the device runs
	 * low on space: true, false, or null if the browser can't say. Without it,
	 * unsynced changes can be evicted. Installing to the home screen makes a yes
	 * likely on iOS.
	 */
	readonly persisted: boolean | null;
	/** A row's change log, newest first, from the server. Fails without a connection. */
	history(table: string, key: string): Promise<HistoryEntry[]>;
	/** Who this phone's user is, and their devices. Needs a connection. */
	account(): Promise<AccountResponse>;
	renameDevice(id: string, name: string): Promise<AccountDevice>;
	revokeDevice(id: string): Promise<void>;
	/** A program's people and devices, for its admins. Need a connection. */
	people(programId: string): Promise<Person[]>;
	invite(programId: string, invite: Invite): Promise<{ person: Person; emailed: boolean }>;
	setRoles(programId: string, userId: string, roles: Role[]): Promise<Person | null>;
	resendInvite(programId: string, userId: string): Promise<void>;
	programDevices(programId: string): Promise<ProgramDevice[]>;
	/**
	 * Revokes this phone's tokens, then deletes this organization's local data (pending
	 * changes included) and the stored tokens. Reload afterward. Needs a connection.
	 */
	signOut(): Promise<SignOutResult>;
}

/** Asks for a sign-in code by email. Returns why it couldn't, or null: check your email. */
export async function askForCode(email: string): Promise<string | null> {
	const result = await requestCode(email, (e) => requestSignInCode(baseUrl, e));
	return result.ok ? null : result.reason;
}

/**
 * Signs this phone in with an emailed code. Returns why it didn't work, or null once
 * the device token is stored; reload then, to sync with it.
 */
export async function enterCode(email: string, code: string): Promise<string | null> {
	const result = await signIn(email, code, deviceStore, (e, c) => verifySignInCode(baseUrl, e, c));
	return result.ok ? null : result.reason;
}

/** Opens the device's local data and starts syncing. Called once, by start(). */
async function openSync(device: DeviceInfo): Promise<Sync> {
	const server: ServerConfig = { baseUrl, token: device.token, organizationId: device.organizationId };
	const transport = new HttpTransport(server);
	const previous = await deviceStore.loadPrevious();
	const store = new DexieStore(server.organizationId);
	const engine = await SyncEngine.open({
		store,
		deviceId: device.id,
		previousDevice: previous
			? {
					id: previous.id,
					transport: new HttpTransport({ baseUrl, token: previous.token, organizationId: previous.organizationId }),
					forget: () => deviceStore.savePrevious(null)
				}
			: undefined,
		transport,
		pokes: new PhoenixPokes(server)
	});

	let current = $state.raw(device);
	let snapshot = $state.raw(engine.snapshot);
	engine.subscribe((s) => (snapshot = s));
	engine.start();

	const persisted = await requestPersistence();

	return {
		engine,
		get device() {
			return current;
		},
		get snapshot() {
			return snapshot;
		},
		persisted,
		history: async (table, key) => (await transport.history(table, key)).entries,
		account: () => transport.account(),
		renameDevice: async (id, name) => {
			const renamed = await transport.renameDevice(id, name);
			// This phone's own name is also stored with its token, for the More tab.
			if (renamed.current) {
				current = { ...current, name: renamed.name };
				await deviceStore.save(current);
			}
			return renamed;
		},
		revokeDevice: (id) => transport.revokeDevice(id),
		people: (programId) => transport.people(programId),
		invite: (programId, invite) => transport.invite(programId, invite),
		setRoles: (programId, userId, roles) => transport.setRoles(programId, userId, roles),
		resendInvite: (programId, userId) => transport.resendInvite(programId, userId),
		programDevices: (programId) => transport.programDevices(programId),
		signOut: async () => {
			if (engine.snapshot.offline) return { ok: false, reason: 'Turn off "Simulate offline" to sign out.' };
			const kept = await deviceStore.loadPrevious();
			return signOut({
				revocations: [
					() => transport.revokeDevice(current.id),
					...(kept
						? [() => new HttpTransport({ baseUrl, token: kept.token, organizationId: kept.organizationId }).revokeDevice(kept.id)]
						: [])
				],
				eraseLocalData: async () => {
					await engine.close();
					await store.reset();
				},
				forgetDevice: () => deviceStore.clear()
			});
		}
	};
}

async function requestPersistence(): Promise<boolean | null> {
	try {
		const storage = navigator.storage;
		if (!storage?.persist) return null;
		return (await storage.persisted()) || (await storage.persist());
	} catch {
		return null;
	}
}
