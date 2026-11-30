import { describe, expect, it } from 'vitest';
import { signOut, signOutWarning } from './account';
import { HttpError } from './transport';

const offline = async () => {
	throw new TypeError('Failed to fetch');
};
const refused = async () => {
	throw new HttpError(401, "This phone isn't set up.");
};

function steps(...revocations: (() => Promise<void>)[]) {
	const calls: string[] = [];
	return {
		calls,
		steps: {
			revocations: revocations.map((revoke, i) => async () => {
				calls.push(`revoke ${i}`);
				await revoke();
			}),
			eraseLocalData: async () => void calls.push('erase'),
			forgetDevice: async () => void calls.push('forget')
		}
	};
}

describe('signing out', () => {
	it("revokes this phone's devices on the server, then erases its data and its token", async () => {
		const { calls, steps: s } = steps(async () => {}, async () => {});
		expect(await signOut(s)).toEqual({ ok: true });
		expect(calls).toEqual(['revoke 0', 'revoke 1', 'erase', 'forget']);
	});

	it('needs a connection for every device, and erases nothing without one', async () => {
		const { calls, steps: s } = steps(async () => {}, offline);
		expect(await signOut(s)).toEqual({ ok: false, reason: expect.stringMatching(/connection/) });
		expect(calls).toEqual(['revoke 0', 'revoke 1']);
	});

	it('goes ahead past a device the server already refuses', async () => {
		const { calls, steps: s } = steps(refused, refused);
		expect(await signOut(s)).toEqual({ ok: true });
		expect(calls).toEqual(['revoke 0', 'revoke 1', 'erase', 'forget']);
	});

	it('reports a failure to erase instead of throwing', async () => {
		const { steps: s } = steps(async () => {});
		s.eraseLocalData = async () => {
			throw new Error('IndexedDB is closed');
		};
		expect(await signOut(s)).toEqual({ ok: false, reason: expect.stringMatching(/signed out on the server/) });
	});

	it("warns about changes that would be lost, and rejections the phone hasn't dismissed", () => {
		expect(signOutWarning(0, 0)).toBeNull();
		expect(signOutWarning(1, 0)).toMatch(/^1 change hasn't synced/);
		expect(signOutWarning(3, 0)).toMatch(/^3 changes haven't synced/);
		expect(signOutWarning(0, 2)).toMatch(/2 refused changes/);
		expect(signOutWarning(2, 1)).toMatch(/^2 changes haven't synced.*1 refused change\b/);
	});
});
