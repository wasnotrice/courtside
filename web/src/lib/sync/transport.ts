// How the engine reaches the server: push/pull over HTTP, pokes over a
// Phoenix channel. Both are interfaces so tests can supply fakes.
//
// A transport is bound to one device token, which it sends with every request
// and socket connection. The server takes the organization from the token.

import { Socket } from 'phoenix';
import type { DeviceResponse, SignInResponse } from './device';
import type { Invite } from './people';
import type {
	AccountDevice,
	AccountResponse,
	HistoryEntry,
	Person,
	ProgramDevice,
	PullResponse,
	PushRequest,
	PushResponse,
	Role
} from './types';

export interface Transport {
	push(request: PushRequest): Promise<PushResponse>;
	pull(clientId: string, cursor: number): Promise<PullResponse>;
}

/** Calls `onPoke` whenever the server says there's something new to pull. */
export interface PokeSource {
	subscribe(onPoke: () => void): () => void;
}

/**
 * Any non-2xx response, including 401 and 403. These are never rejections:
 * the engine keeps every pending change queued and retries.
 */
export class HttpError extends Error {
	constructor(
		readonly status: number,
		message: string
	) {
		super(message);
	}
}

/** The server refused the device token: missing, revoked or expired. */
export const isUnauthorized = (e: unknown) => e instanceof HttpError && e.status === 401;

export interface ServerConfig {
	/** The API's origin, such as https://courtside.example. Empty means this page's origin. */
	baseUrl: string;
	/** The device token (see device.ts). */
	token: string;
	/** The token's organization: the socket topic to join. */
	organizationId: string;
}

export class HttpTransport implements Transport {
	constructor(
		private readonly server: ServerConfig,
		/** Gym wifi tends to hang rather than fail; give up and retry instead. */
		private readonly timeoutMs = 10_000
	) {}

	push(request: PushRequest): Promise<PushResponse> {
		return this.request('/api/push', {
			method: 'POST',
			headers: { 'content-type': 'application/json' },
			body: JSON.stringify(request)
		});
	}

	pull(clientId: string, cursor: number): Promise<PullResponse> {
		const query = new URLSearchParams({ client_id: clientId, cursor: String(cursor) });
		return this.request(`/api/pull?${query}`, { method: 'GET' });
	}

	/** A row's change log, newest first (GET /api/history). Needs a connection. */
	history(table: string, key: string): Promise<{ entries: HistoryEntry[] }> {
		const query = new URLSearchParams({ table, key });
		return this.request(`/api/history?${query}`, { method: 'GET' });
	}

	/** Who this phone's user is, and their devices (GET /api/account). Needs a connection. */
	account(): Promise<AccountResponse> {
		return this.request('/api/account', { method: 'GET' });
	}

	renameDevice(id: string, name: string): Promise<AccountDevice> {
		return this.request(`/api/devices/${encodeURIComponent(id)}`, {
			method: 'PATCH',
			headers: { 'content-type': 'application/json' },
			body: JSON.stringify({ name })
		});
	}

	/** Revokes a device; revoking this phone's own signs it out. */
	async revokeDevice(id: string): Promise<void> {
		await this.request(`/api/devices/${encodeURIComponent(id)}`, { method: 'DELETE' });
	}

	/** A program's people, for its admins. */
	async people(programId: string): Promise<Person[]> {
		return (await this.request<{ people: Person[] }>(`/api/programs/${encodeURIComponent(programId)}/people`, { method: 'GET' })).people;
	}

	/** Invites someone; `emailed` is false when the server can't send email yet. */
	invite(programId: string, invite: Invite): Promise<{ person: Person; emailed: boolean }> {
		return this.json('POST', `/api/programs/${encodeURIComponent(programId)}/people`, invite);
	}

	/** Sets someone's roles in the program; none removes them (and answers null). */
	async setRoles(programId: string, userId: string, roles: Role[]): Promise<Person | null> {
		const person = await this.json<Person | Record<string, never>>(
			'PUT',
			`/api/programs/${encodeURIComponent(programId)}/people/${encodeURIComponent(userId)}`,
			{ roles }
		);
		return 'id' in person ? (person as Person) : null;
	}

	async resendInvite(programId: string, userId: string): Promise<void> {
		await this.request(`/api/programs/${encodeURIComponent(programId)}/people/${encodeURIComponent(userId)}/invite`, { method: 'POST' });
	}

	/** The devices of everyone in a program, for its admins. */
	async programDevices(programId: string): Promise<ProgramDevice[]> {
		return (await this.request<{ devices: ProgramDevice[] }>(`/api/programs/${encodeURIComponent(programId)}/devices`, { method: 'GET' })).devices;
	}

	private json<T>(method: string, path: string, body: unknown): Promise<T> {
		return this.request(path, { method, headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
	}

	private request<T>(path: string, init: RequestInit): Promise<T> {
		return request(this.server.baseUrl, this.server.token, path, init, this.timeoutMs);
	}
}

/** Asks the server to email a sign-in code (POST /api/sign-in/code). No token needed. */
export function requestSignInCode(baseUrl: string, email: string): Promise<unknown> {
	return post(baseUrl, '/api/sign-in/code', { email });
}

/** Trades a sign-in code for a device token (POST /api/sign-in/verify). No token needed. */
export function verifySignInCode(baseUrl: string, email: string, code: string): Promise<SignInResponse> {
	return post(baseUrl, '/api/sign-in/verify', { email, code });
}

function post<T>(baseUrl: string, path: string, body: unknown): Promise<T> {
	return request(baseUrl, null, path, {
		method: 'POST',
		headers: { 'content-type': 'application/json' },
		body: JSON.stringify(body)
	});
}

/** The device a token belongs to (GET /api/device), to learn its organization. */
export function lookUpDevice(baseUrl: string, token: string): Promise<DeviceResponse> {
	return request(baseUrl, token, '/api/device', { method: 'GET' });
}

async function request<T>(baseUrl: string, token: string | null, path: string, init: RequestInit, timeoutMs = 10_000): Promise<T> {
	const response = await fetch(baseUrl + path, {
		...init,
		headers: { ...init.headers, ...(token ? { authorization: `Bearer ${token}` } : {}) },
		signal: AbortSignal.timeout(timeoutMs)
	});
	const body = await response.json().catch(() => ({}));
	if (!response.ok) throw new HttpError(response.status, body.error ?? `HTTP ${response.status}`);
	return body as T;
}

export class PhoenixPokes implements PokeSource {
	constructor(private readonly server: ServerConfig) {}

	subscribe(onPoke: () => void): () => void {
		// https://host -> wss://host/socket; empty -> /socket on this page's origin.
		// The token goes in the WebSocket's protocol header, not the URL, so it stays out of logs.
		const socket = new Socket(this.server.baseUrl.replace(/^http/, 'ws') + '/socket', {
			authToken: this.server.token
		});
		socket.connect();
		const channel = socket.channel(`sync:${this.server.organizationId}`);
		channel.on('poke', onPoke);
		// Pull on every (re)join too: pokes sent while disconnected are lost.
		channel.join().receive('ok', onPoke);
		return () => {
			channel.leave();
			socket.disconnect();
		};
	}
}
