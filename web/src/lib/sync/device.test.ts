import 'fake-indexeddb/auto';
import { describe, expect, it } from 'vitest';
import { DexieDeviceStore, setUpDevice, tokenFrom, type DeviceInfo, type DeviceStore } from './device';
import { HttpError } from './transport';

class MemoryDeviceStore implements DeviceStore {
	device: DeviceInfo | null = null;
	previous: DeviceInfo | null = null;
	async load() {
		return this.device;
	}
	async save(device: DeviceInfo) {
		this.device = device;
	}
	async loadPrevious() {
		return this.previous;
	}
	async savePrevious(device: DeviceInfo | null) {
		this.previous = device;
	}
}

const ORG = 'c0000000-0000-4000-8000-000000000001';

describe('tokenFrom', () => {
	it('reads the token from a link, a bare fragment or a pasted token', () => {
		expect(tokenFrom('https://courtside.fly.dev/#token=abc_-123')).toBe('abc_-123');
		expect(tokenFrom('#token=abc_-123')).toBe('abc_-123');
		expect(tokenFrom('  abc_-123\n')).toBe('abc_-123');
	});

	it('finds nothing in an empty fragment or other text', () => {
		expect(tokenFrom('')).toBeNull();
		expect(tokenFrom('#')).toBeNull();
		expect(tokenFrom('https://courtside.fly.dev/')).toBeNull();
		expect(tokenFrom('not a token')).toBeNull();
	});
});

describe('setUpDevice', () => {
	it("stores a token the server accepts, with its device's organization", async () => {
		const store = new MemoryDeviceStore();
		const seen: string[] = [];
		const result = await setUpDevice('tok', store, async (token) => {
			seen.push(token);
			return { id: 'd1', name: "Scorer's iPhone", organization_id: ORG };
		});

		const device = { id: 'd1', token: 'tok', organizationId: ORG, name: "Scorer's iPhone" };
		expect(result).toEqual({ ok: true, device });
		expect(seen).toEqual(['tok']);
		expect(await store.load()).toEqual(device);
	});

	it('keeps the stored device when the server refuses the token or can\'t be reached', async () => {
		const store = new MemoryDeviceStore();
		const old = { id: 'd0', token: 'old', organizationId: ORG, name: 'Coach' };
		await store.save(old);

		const refused = await setUpDevice('bad', store, async () => {
			throw new HttpError(401, "This phone isn't set up.");
		});
		expect(refused).toEqual({ ok: false, reason: expect.stringMatching(/doesn't work/) });

		const offline = await setUpDevice('tok', store, async () => {
			throw new TypeError('Failed to fetch');
		});
		expect(offline).toEqual({ ok: false, reason: expect.stringMatching(/connection/) });

		expect(await store.load()).toEqual(old);
	});
});

describe('setting up as another device', () => {
	const device = (id: string): DeviceInfo => ({ id, token: `tok-${id}`, organizationId: ORG, name: id });
	const lookUp = (id: string) => async () => ({ id, name: id, organization_id: ORG });

	it('keeps the device it replaces until the switch is settled', async () => {
		const store = new MemoryDeviceStore();
		await setUpDevice('tok-a', store, lookUp('a'));
		expect(await store.loadPrevious()).toBeNull();

		await setUpDevice('tok-b', store, lookUp('b'));
		expect(await store.load()).toEqual(device('b'));
		expect(await store.loadPrevious()).toEqual(device('a'));
	});

	it('keeps the first unsettled device through more switches, and nothing for the same device', async () => {
		const store = new MemoryDeviceStore();
		await setUpDevice('tok-a', store, lookUp('a'));
		await setUpDevice('tok-b', store, lookUp('b'));
		await setUpDevice('tok-c', store, lookUp('c'));
		expect(await store.loadPrevious()).toEqual(device('a'));

		const fresh = new MemoryDeviceStore();
		await setUpDevice('tok-a', fresh, lookUp('a'));
		await setUpDevice('tok-a', fresh, lookUp('a'));
		expect(await fresh.loadPrevious()).toBeNull();
	});
});

describe('DexieDeviceStore', () => {
	it('keeps the device across opens', async () => {
		const name = `device-test-${crypto.randomUUID()}`;
		expect(await new DexieDeviceStore(name).load()).toBeNull();

		const device = { id: 'd1', token: 'tok', organizationId: ORG, name: 'Coach' };
		await new DexieDeviceStore(name).save(device);
		expect(await new DexieDeviceStore(name).load()).toEqual(device);

		const previous = { ...device, id: 'd0', token: 'old' };
		await new DexieDeviceStore(name).savePrevious(previous);
		expect(await new DexieDeviceStore(name).loadPrevious()).toEqual(previous);
		await new DexieDeviceStore(name).savePrevious(null);
		expect(await new DexieDeviceStore(name).loadPrevious()).toBeNull();
		expect(await new DexieDeviceStore(name).load()).toEqual(device);
	});
});
