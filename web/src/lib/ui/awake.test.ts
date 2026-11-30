import { describe, expect, it } from 'vitest';
import { keepScreenAwake, type AwakeEnv } from './awake';

/** A page with a fake wake lock: `refuse` makes requests fail, as iOS does without a tap. */
function page({ refuse = false } = {}) {
	const listeners = new Map<string, Set<() => void>>();
	const held: { released: boolean; onrelease?: () => void }[] = [];
	const state = { visible: true, refuse, requests: 0 };

	const env: AwakeEnv = {
		wakeLock: {
			async request() {
				state.requests++;
				if (state.refuse) throw new DOMException('Not allowed', 'NotAllowedError');
				const sentinel = {
					released: false,
					onrelease: undefined as (() => void) | undefined,
					async release() {
						sentinel.released = true;
						sentinel.onrelease?.();
					},
					addEventListener(_type: 'release', fn: () => void) {
						sentinel.onrelease = fn;
					}
				};
				held.push(sentinel);
				return sentinel;
			}
		},
		visible: () => state.visible,
		on(event, fn) {
			const set = listeners.get(event) ?? new Set();
			set.add(fn);
			listeners.set(event, set);
			return () => set.delete(fn);
		}
	};

	const fire = (event: string) => listeners.get(event)?.forEach((fn) => fn());
	const tick = () => new Promise((r) => setTimeout(r, 0));
	const holding = () => held.filter((s) => !s.released).length;

	return {
		env,
		state,
		holding,
		tick,
		/** The phone locks: the system releases the lock. */
		async lock() {
			state.visible = false;
			held.forEach((s) => !s.released && ((s.released = true), s.onrelease?.()));
			fire('visibilitychange');
			await tick();
		},
		async unlock() {
			state.visible = true;
			fire('visibilitychange');
			await tick();
		},
		async tap() {
			fire('pointerdown');
			await tick();
		},
		listeners: () => [...listeners.values()].reduce((n, s) => n + s.size, 0)
	};
}

describe('keeping the screen awake', () => {
	it('holds the lock while the screen is open, and lets go when it closes', async () => {
		const p = page();
		const stop = keepScreenAwake(p.env);
		await p.tick();
		expect(p.holding()).toBe(1);

		stop();
		await p.tick();
		expect(p.holding()).toBe(0);
		expect(p.listeners()).toBe(0);
	});

	it('asks again when the phone comes back from the lock screen', async () => {
		const p = page();
		keepScreenAwake(p.env);
		await p.tick();
		await p.lock();
		expect(p.holding()).toBe(0);

		await p.unlock();
		expect(p.holding()).toBe(1);
	});

	it('when refused for want of a tap, asks again on the next tap', async () => {
		const p = page({ refuse: true });
		keepScreenAwake(p.env);
		await p.tick();
		expect(p.holding()).toBe(0);

		p.state.refuse = false;
		await p.tap();
		expect(p.holding()).toBe(1);

		// Holding it, taps don't ask again.
		await p.tap();
		expect(p.state.requests).toBe(2);
	});

	it("doesn't ask after the screen has closed", async () => {
		const p = page();
		const stop = keepScreenAwake(p.env);
		await p.tick();
		stop();
		await p.unlock();
		await p.tap();
		expect(p.state.requests).toBe(1);
	});

	it('does nothing where the wake lock is missing', async () => {
		const p = page();
		const stop = keepScreenAwake({ ...p.env, wakeLock: undefined });
		await p.tap();
		stop();
		expect(p.state.requests).toBe(0);
	});
});
