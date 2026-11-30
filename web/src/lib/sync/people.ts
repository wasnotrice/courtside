// A program's people, for its admins (docs/games-plan.md, "Screens"): who may manage
// them, and the invite form's checks. The server decides for real
// (Courtside.Accounts.administered_program/2); this only shapes the screens.

import type { Role, Scope } from './types';

/** The roles, in the order the screens list them, with what each lets a person do. */
export const ROLES: readonly { role: Role; label: string; does: string }[] = [
	{ role: 'coach', label: 'Coach', does: 'Everything in the program' },
	{ role: 'games', label: 'Games', does: 'Records and edits games' },
	{ role: 'practice', label: 'Practice', does: 'Records drill results' },
	{ role: 'admin', label: 'Admin', does: 'Invites people and manages devices' }
];

/**
 * Whether a user with `scope` manages the program's people: its admins and organization
 * admins. With no scope yet (null; see `Scope`) the phone allows it and the server decides.
 */
export function administers(scope: Scope | null, programId: string): boolean {
	return !scope || scope.org_admin || (scope.roles[programId] ?? []).includes('admin');
}

/** Whether the user manages people in any program, which shows People and Devices. */
export function administersAny(scope: Scope | null): boolean {
	return !scope || scope.org_admin || Object.values(scope.roles).some((roles) => roles.includes('admin'));
}

/** Someone an admin invites to a program. */
export interface Invite {
	name: string;
	email: string;
	roles: Role[];
}

/** What a screen says when a call to the server fails without the server's reason. */
export const OFFLINE = "That didn't go through. Check your connection and try again.";

/** "Dec 6", for when a device was last used or an invite expires. */
export const shortDate = (at: string) => new Date(at).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });

const EMAIL = /^[^\s@]+@[^\s@]+$/;

/** What's wrong with an invite before it's sent, or null. */
export function inviteProblem({ name, email, roles }: Invite): string | null {
	if (!name.trim()) return 'Enter their name.';
	if (!EMAIL.test(email.trim())) return 'Enter their email address.';
	if (roles.length === 0) return 'Choose at least one role.';
	return null;
}
