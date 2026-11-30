// Keeps the phone's screen on while someone records: practice entry and a live game.
//
// Uses the Screen Wake Lock API, which home-screen web apps on iOS support from 18.4
// (docs/research/pwa-limits.md). The system releases the lock whenever the page is
// hidden, so it's asked for again when the page comes back. WebKit grants it only
// after a tap: when a request is refused, the next tap asks again. Without the API,
// or if it keeps refusing, the app works as before and the screen may sleep.

interface Sentinel {
	release(): Promise<void>;
	addEventListener(type: 'release', fn: () => void): void;
}

export interface AwakeEnv {
	wakeLock?: { request(type: 'screen'): Promise<Sentinel> };
	visible(): boolean;
	/** Listens for an event on the page; returns a function that stops listening. */
	on(event: 'visibilitychange' | 'pointerdown', fn: () => void): () => void;
}

function browser(): AwakeEnv {
	return {
		wakeLock: navigator.wakeLock,
		visible: () => document.visibilityState === 'visible',
		on(event, fn) {
			const target = event === 'pointerdown' ? window : document;
			target.addEventListener(event, fn, { passive: true });
			return () => target.removeEventListener(event, fn);
		}
	};
}

/** Holds a screen wake lock until the returned function is called. */
export function keepScreenAwake(env: AwakeEnv = browser()): () => void {
	const { wakeLock } = env;
	if (!wakeLock) return () => {};

	let held: Sentinel | null = null;
	let asking = false;
	let stopped = false;

	async function ask() {
		if (stopped || held || asking || !env.visible()) return;
		asking = true;
		try {
			const sentinel = await wakeLock!.request('screen');
			if (stopped) return void sentinel.release();
			held = sentinel;
			sentinel.addEventListener('release', () => {
				if (held === sentinel) held = null;
			});
		} catch {
			// Refused (no tap yet, or low power mode): the next tap or return asks again.
		} finally {
			asking = false;
		}
	}

	const unlisten = [env.on('visibilitychange', ask), env.on('pointerdown', ask)];
	void ask();

	return () => {
		stopped = true;
		unlisten.forEach((off) => off());
		void held?.release();
		held = null;
	};
}
