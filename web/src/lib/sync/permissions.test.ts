import { describe, expect, it } from 'vitest';
import { allows, createsPrograms, rolesNeeded, startsSeasons } from './permissions';
import type { Scope } from './types';

const scope = (roles: Scope['roles'], org_admin = false): Scope => ({ id: 's', org_admin, roles });

describe('what a scope allows in a program', () => {
	it('setup takes Coach; games, Coach or Games; practice, Coach or Practice', () => {
		const coach = scope({ p: ['coach'] });
		const games = scope({ p: ['games'] });
		const practice = scope({ p: ['practice'] });
		const admin = scope({ p: ['admin'] });

		expect([allows(coach, 'p', 'program'), allows(coach, 'p', 'games'), allows(coach, 'p', 'practice')]).toEqual([true, true, true]);
		expect([allows(games, 'p', 'program'), allows(games, 'p', 'games'), allows(games, 'p', 'practice')]).toEqual([false, true, false]);
		expect([allows(practice, 'p', 'program'), allows(practice, 'p', 'games'), allows(practice, 'p', 'practice')]).toEqual([false, false, true]);
		expect([allows(admin, 'p', 'program'), allows(admin, 'p', 'games'), allows(admin, 'p', 'practice')]).toEqual([false, false, false]);
	});

	it('nothing in another program; everything with no scope yet', () => {
		expect(allows(scope({ p: ['coach'] }), 'q', 'games')).toBe(false);
		expect(allows(scope({ p: ['coach'] }), 'q', 'games')).toBe(false);
		expect(allows(null, 'q', 'program')).toBe(true);
	});

	it('an organization admin is a coach in every program, with no roles of their own', () => {
		const orgAdmin = scope({}, true);
		expect([allows(orgAdmin, 'p', 'program'), allows(orgAdmin, 'q', 'games'), allows(orgAdmin, 'p', 'practice')]).toEqual([true, true, true]);
	});

	it('programs are created by organization admins; screens name the roles an area needs', () => {
		expect(createsPrograms(scope({}, true))).toBe(true);
		expect(createsPrograms(scope({ p: ['admin', 'coach'] }))).toBe(false);
		expect(createsPrograms(null)).toBe(true);
		expect(rolesNeeded('games')).toBe('Coach or Games');
		expect(rolesNeeded('program')).toBe('Coach');
	});

	it('seasons are started by a coach of any program', () => {
		expect(startsSeasons(scope({ p: ['games'], q: ['coach'] }))).toBe(true);
		expect(startsSeasons(scope({ p: ['games', 'practice', 'admin'] }))).toBe(false);
		expect(startsSeasons(scope({}, true))).toBe(true);
		expect(startsSeasons(null)).toBe(true);
	});
});
