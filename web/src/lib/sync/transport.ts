// How the engine reaches the server: push/pull over HTTP, pokes over a
// Phoenix channel. Both are interfaces so tests can supply fakes.
//
// A transport is bound to one device token, which it sends with every request
// and socket connection. The server takes the organization from the token.

import { Socket } from 'phoenix';
import type { DeviceResponse } from './device';
import type { HistoryEntry, PullResponse, PushRequest, PushResponse } from './types';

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

	private request<T>(path: string, init: RequestInit): Promise<T> {
		return request(this.server.baseUrl, this.server.token, path, init, this.timeoutMs);
	}
}

/** The device a token belongs to (GET /api/device), to learn its organization. */
export function lookUpDevice(baseUrl: string, token: string): Promise<DeviceResponse> {
	return request(baseUrl, token, '/api/device', { method: 'GET' });
}

async function request<T>(baseUrl: string, token: string, path: string, init: RequestInit, timeoutMs = 10_000): Promise<T> {
	const response = await fetch(baseUrl + path, {
		...init,
		headers: { ...init.headers, authorization: `Bearer ${token}` },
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
