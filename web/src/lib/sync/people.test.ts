import { describe, expect, it } from 'vitest';
import { administers, administersAny, inviteProblem } from './people';
import type { Scope } from './types';

const scope = (roles: Scope['roles'], org_admin = false): Scope => ({ id: 's', org_admin, roles });

describe('who manages people', () => {
	it('admins of a program, organization admins, and a phone with no scope yet', () => {
		expect(administers(scope({ p1: ['admin'] }), 'p1')).toBe(true);
		expect(administers(scope({ p1: ['coach', 'games'] }), 'p1')).toBe(false);
		expect(administers(scope({ p1: ['admin'] }), 'p2')).toBe(false);
		expect(administers(scope({}, true), 'p2')).toBe(true);
		expect(administers(null, 'p1')).toBe(true);
	});

	it('shows People and Devices to anyone who administers some program', () => {
		expect(administersAny(scope({ p1: ['coach'], p2: ['admin'] }))).toBe(true);
		expect(administersAny(scope({ p1: ['coach'] }))).toBe(false);
		expect(administersAny(scope({}, true))).toBe(true);
		expect(administersAny(null)).toBe(true);
	});
});

describe('the invite form', () => {
	it('needs a name, an email address and a role', () => {
		const maria = { name: 'Maria', email: 'maria@example.com', roles: ['games' as const] };
		expect(inviteProblem(maria)).toBeNull();
		expect(inviteProblem({ ...maria, name: ' ' })).toBe('Enter their name.');
		expect(inviteProblem({ ...maria, email: 'maria' })).toBe('Enter their email address.');
		expect(inviteProblem({ ...maria, roles: [] })).toBe('Choose at least one role.');
	});
});
