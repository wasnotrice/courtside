// The signed-in user's account: signing this phone out (docs/games-plan.md, "Screens").
// Signing out revokes this phone's tokens on the server, then deletes this
// organization's local data and the stored token. It needs a connection: offline, a
// token couldn't be revoked and would stay usable by whoever has the phone.

import { isUnauthorized } from './transport';

export type SignOutResult = { ok: true } | { ok: false; reason: string };

export interface SignOutSteps {
	/**
	 * Revokes each device token this phone holds: its own, and any kept from a switch
	 * to another device (which may be another user's, or a pilot device's).
	 */
	revocations: (() => Promise<void>)[];
	/** Deletes this organization's local data, pending changes included. */
	eraseLocalData(): Promise<void>;
	/** Deletes the stored device tokens. */
	forgetDevice(): Promise<void>;
}

export async function signOut(steps: SignOutSteps): Promise<SignOutResult> {
	for (const revoke of steps.revocations) {
		try {
			await revoke();
		} catch (e) {
			// Already refused: that token is dead, so there's nothing to revoke.
			if (!isUnauthorized(e)) return { ok: false, reason: "You need a connection to sign out. Try again when you're online." };
		}
	}
	try {
		await steps.eraseLocalData();
		await steps.forgetDevice();
	} catch {
		return { ok: false, reason: "This phone is signed out on the server, but its data couldn't be deleted. Reload to finish." };
	}
	return { ok: true };
}

/** What signing out now would lose, or null if there's nothing. */
export function signOutWarning(pending: number, rejections: number): string | null {
	const parts: string[] = [];
	if (pending) parts.push(pending === 1 ? "1 change hasn't synced" : `${pending} changes haven't synced`);
	if (rejections) parts.push(`${rejections} refused ${rejections === 1 ? 'change' : 'changes'} still ${rejections === 1 ? 'needs' : 'need'} a look`);
	if (parts.length === 0) return null;
	return `${parts.join(', and ')}. Signing out deletes ${pending + rejections === 1 ? 'it' : 'them'} from this phone.`;
}
