// This phone's device token: how it proves to the server which organization it
// syncs with (docs/games-plan.md, "Device tokens, then sign-in"). The coach sends
// a link, https://<app>/#token=…; opening it once stores the token here. The
// token is in the fragment, which browsers never send, so it stays out of logs.
//
// The organization comes from the server (GET /api/device) when the token is
// stored, and is kept with it, so later starts work offline.

import Dexie, { type EntityTable } from 'dexie';
import { HttpError, isUnauthorized } from './transport';

export interface DeviceInfo {
	/** The device's id on the server; a new token means a new device. */
	id: string;
	token: string;
	organizationId: string;
	/** What the coach called this phone, such as "Scorer iPhone". */
	name: string;
}

/** Where the token lives: IndexedDB on the web, the keychain in the Tauri app later. */
export interface DeviceStore {
	load(): Promise<DeviceInfo | null>;
	save(device: DeviceInfo): Promise<void>;
	/**
	 * The device this phone was set up as before, kept until the switch is settled:
	 * the engine checks with the server, as that device, which queued changes it
	 * already has (SyncEngine, "switching devices"). Null when there's none.
	 */
	loadPrevious(): Promise<DeviceInfo | null>;
	savePrevious(device: DeviceInfo | null): Promise<void>;
	/** Forgets the device and any kept from a switch: this phone is signed out. */
	clear(): Promise<void>;
}

/** What GET /api/device answers for a token. */
export interface DeviceResponse {
	id: string;
	name: string;
	organization_id: string;
}

const TOKEN_PATTERN = /^[A-Za-z0-9_-]{8,}$/;

/**
 * The token in a setup link (`…#token=…`), a bare fragment, or a token pasted on
 * its own; null if there isn't one.
 */
export function tokenFrom(text: string): string | null {
	const trimmed = text.trim();
	const hash = trimmed.indexOf('#');
	if (hash >= 0) {
		const token = new URLSearchParams(trimmed.slice(hash + 1)).get('token');
		return token && TOKEN_PATTERN.test(token) ? token : null;
	}
	return TOKEN_PATTERN.test(trimmed) ? trimmed : null;
}

export type SetUpResult = { ok: true; device: DeviceInfo } | { ok: false; reason: string };

/**
 * Checks `token` with the server and, if it's accepted, stores it with its
 * device's organization. A refused or unchecked token leaves the stored device
 * as it was.
 */
export async function setUpDevice(
	token: string,
	store: DeviceStore,
	lookUp: (token: string) => Promise<DeviceResponse>
): Promise<SetUpResult> {
	let response: DeviceResponse;
	try {
		response = await lookUp(token);
	} catch (e) {
		if (isUnauthorized(e)) {
			return { ok: false, reason: "That link doesn't work. It may have been revoked; ask the coach for a new one." };
		}
		return { ok: false, reason: "Couldn't check the link. Open it again with a connection." };
	}

	const device = deviceInfo(token, response);
	await storeDevice(store, device);
	return { ok: true, device };
}

const deviceInfo = (token: string, d: DeviceResponse): DeviceInfo => ({
	id: d.id,
	token,
	organizationId: d.organization_id,
	name: d.name
});

/** What POST /api/sign-in/verify answers for a good code. */
export interface SignInResponse {
	token: string;
	device: DeviceResponse;
}

const EMAIL = /^[^\s@]+@[^\s@]+$/;
const OFFLINE = "Couldn't reach Courtside. Check your connection and try again.";

/**
 * Asks the server to email a sign-in code. It answers the same whether or not the
 * address can sign in, so success only means "check your email".
 */
export async function requestCode(
	email: string,
	send: (email: string) => Promise<unknown>
): Promise<{ ok: true } | { ok: false; reason: string }> {
	const address = email.trim();
	if (!EMAIL.test(address)) return { ok: false, reason: 'Enter your email address.' };
	try {
		await send(address);
		return { ok: true };
	} catch (e) {
		if (e instanceof HttpError && e.status === 503) {
			return { ok: false, reason: "Signing in by email isn't set up yet. Ask an admin for a setup link." };
		}
		return { ok: false, reason: OFFLINE };
	}
}

/**
 * Trades an emailed code for a device token and stores it with its device and
 * organization, as a setup link does: the device it replaces is kept until the switch
 * is settled, so the queue isn't sent twice (SyncEngine, "switching devices").
 */
export async function signIn(
	email: string,
	code: string,
	store: DeviceStore,
	verify: (email: string, code: string) => Promise<SignInResponse>
): Promise<SetUpResult> {
	let response: SignInResponse;
	try {
		response = await verify(email.trim(), code.trim());
	} catch (e) {
		if (isUnauthorized(e)) return { ok: false, reason: (e as Error).message };
		return { ok: false, reason: OFFLINE };
	}

	const device = deviceInfo(response.token, response.device);
	await storeDevice(store, device);
	return { ok: true, device };
}

/** Saves the device, keeping the one it replaces if that switch isn't settled yet. */
async function storeDevice(store: DeviceStore, device: DeviceInfo) {
	const replaced = await store.load();
	// Keep the first device whose switch isn't settled: the queue's client id is its.
	if (replaced && replaced.id !== device.id && !(await store.loadPrevious())) {
		await store.savePrevious(replaced);
	}
	await store.save(device);
}

/** The device token in its own IndexedDB database, apart from any organization's data. */
export class DexieDeviceStore implements DeviceStore {
	private readonly db: Dexie & { device: EntityTable<DeviceInfo & { key: 'this' | 'previous' }, 'key'> };

	constructor(name = 'courtside-device') {
		this.db = new Dexie(name) as typeof this.db;
		this.db.version(1).stores({ device: 'key' });
	}

	load(): Promise<DeviceInfo | null> {
		return this.get('this');
	}

	async save(device: DeviceInfo): Promise<void> {
		await this.db.device.put({ key: 'this', ...device });
	}

	loadPrevious(): Promise<DeviceInfo | null> {
		return this.get('previous');
	}

	async savePrevious(device: DeviceInfo | null): Promise<void> {
		if (device) await this.db.device.put({ key: 'previous', ...device });
		else await this.db.device.delete('previous');
	}

	async clear(): Promise<void> {
		await this.db.device.clear();
	}

	private async get(key: 'this' | 'previous'): Promise<DeviceInfo | null> {
		const row = await this.db.device.get(key);
		if (!row) return null;
		const { id, token, organizationId, name } = row;
		return { id, token, organizationId, name };
	}
}
