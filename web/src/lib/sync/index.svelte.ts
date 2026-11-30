// The UI's entry point to sync. Components read `sync.snapshot` (reactive) and
// call the engine's methods; they never touch the store or transport.

import { DexieDeviceStore, requestCode, setUpDevice, signIn, tokenFrom, type DeviceInfo } from './device';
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
import type { HistoryEntry } from './types';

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
 * Sets up this phone from a pasted link or token. Returns why it didn't work, or
 * null once the token is stored; reload then, to sync with it.
 */
export async function enterLink(text: string): Promise<string | null> {
	const token = tokenFrom(text);
	if (!token) return "That isn't a setup link. Paste the whole link the coach sent.";
	const result = await setUpDevice(token, deviceStore, (t) => lookUpDevice(baseUrl, t));
	return result.ok ? null : result.reason;
}

export interface Sync {
	readonly engine: SyncEngine;
	/** This phone's device: its name and organization. */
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
	const engine = await SyncEngine.open({
		store: new DexieStore(server.organizationId),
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

	let snapshot = $state.raw(engine.snapshot);
	engine.subscribe((s) => (snapshot = s));
	engine.start();

	const persisted = await requestPersistence();

	return {
		engine,
		device,
		get snapshot() {
			return snapshot;
		},
		persisted,
		history: async (table, key) => (await transport.history(table, key)).entries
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
