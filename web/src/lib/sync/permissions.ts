// Who may make a change: the same rules and messages as
// server/lib/courtside/sync/permissions.ex, checked against the shared cases in
// spec/mutations/roles.json.
//
// A change is checked against the program of the row it touches: the row as it is now
// if it exists, otherwise the program its arguments name. If the row can't be found,
// nothing is checked here and the mutator's own "no longer exists" refusal applies.

import { MutationError } from './mutators';
import type { MutationInput, Program, Role, Scope, State } from './types';

const COACH: readonly Role[] = ['coach'];
const GAMES: readonly Role[] = ['coach', 'games'];
const PRACTICE: readonly Role[] = ['coach', 'practice'];

/** Throws MutationError if a user with `scope` may not make this change. A null scope may make any. */
export function authorize(state: State, mutation: MutationInput, scope: Scope | null): void {
	if (!scope) return;
	const args = mutation.args as Record<string, unknown>;
	// A string argument by name, or '' when it's missing or not a string.
	const arg = (key: string) => (typeof args[key] === 'string' ? (args[key] as string) : '');

	switch (mutation.name) {
		case 'program.put': {
			const program = state.programs.get(arg('id'));
			if (!program) {
				if (!scope.org_admin) refuse('Only an organization admin can create a program.');
				return;
			}
			return need(scope, program, COACH);
		}
		case 'season.put':
			if (!startsSeasons(scope)) refuse('Only a coach can change seasons.');
			return;
		case 'team.put':
		case 'player.put':
		case 'drill.put': {
			const table = { 'team.put': state.teams, 'player.put': state.players, 'drill.put': state.drills }[mutation.name];
			return need(scope, programOf(state, table.get(arg('id'))?.program_id ?? arg('program_id')), COACH);
		}
		case 'roster.put':
		case 'roster.remove': {
			const team = state.roster_entries.get(arg('id'))?.team_id ?? arg('team_id');
			return need(scope, programOfTeam(state, team), COACH);
		}
		case 'run.create':
		case 'run.set_setup':
		case 'run.delete':
		case 'run.restore':
			return need(scope, programOf(state, state.runs.get(arg('id'))?.program_id ?? arg('program_id')), PRACTICE);
		case 'result.set_value':
		case 'result.set_setup':
		case 'result.clear':
			return need(scope, programOf(state, state.runs.get(arg('drill_run_id'))?.program_id), PRACTICE);
		case 'game.put':
		case 'game.delete':
		case 'game.restore':
			return need(scope, programOfTeam(state, state.games.get(arg('id'))?.team_id ?? arg('team_id')), GAMES);
		case 'play.put':
		case 'play.delete': {
			const game = state.plays.get(arg('id'))?.game_id ?? arg('game_id');
			return need(scope, programOfTeam(state, state.games.get(game)?.team_id), GAMES);
		}
	}
}

/**
 * `scope` plus admin and coach in every program a pending change creates, as the
 * server grants its creator (only an organization admin can create one). The server's
 * scope replaces it at the next pull.
 */
export function withCreatedPrograms(scope: Scope | null, base: State, pending: readonly MutationInput[]): Scope | null {
	if (!scope?.org_admin) return scope;
	const created = pending.flatMap((m) => (m.name === 'program.put' && !base.programs.has(m.args.id) ? [m.args.id] : []));
	if (created.length === 0) return scope;
	const roles = { ...scope.roles };
	for (const id of created) roles[id] = ['admin', 'coach'];
	return { ...scope, roles };
}

/**
 * What a screen offers: changing the program itself (its teams, players, roster and
 * drills), recording games, or recording practice.
 */
export type Area = 'program' | 'games' | 'practice';

const AREA_ROLES: Record<Area, readonly Role[]> = { program: COACH, games: GAMES, practice: PRACTICE };

const ROLE_NAMES: Record<Role, string> = { admin: 'Admin', coach: 'Coach', games: 'Games', practice: 'Practice' };

/** The roles an area needs, as a screen says it: "Coach or Games". */
export const rolesNeeded = (area: Area) => AREA_ROLES[area].map((r) => ROLE_NAMES[r]).join(' or ');

/**
 * Whether `scope` may make the program's changes of this kind, so a screen can hide
 * what would be refused. The same roles `authorize` checks.
 */
export function allows(scope: Scope | null, programId: string, area: Area): boolean {
	return holds(scope, programId, AREA_ROLES[area]);
}

/** Whether `scope` may start or change seasons: an organization admin, or a coach of any program. */
export function startsSeasons(scope: Scope | null): boolean {
	return !scope || scope.org_admin || Object.keys(scope.roles).some((programId) => holds(scope, programId, COACH));
}

/** Whether `scope` may create programs: an organization admin, or no scope yet (see `Scope`). */
export function createsPrograms(scope: Scope | null): boolean {
	return !scope || scope.org_admin;
}

/**
 * Whether `scope` holds any of `roles` in the program. A null scope holds them all, and
 * so does an organization admin: coach everywhere (which includes games and practice).
 */
export function holds(scope: Scope | null, programId: string, roles: readonly Role[]): boolean {
	return !scope || scope.org_admin || (scope.roles[programId] ?? []).some((r) => roles.includes(r));
}

function need(scope: Scope, program: Program | undefined, roles: readonly Role[]) {
	// No program means no row this phone has (a row's program, team or game is always
	// set): the mutator refuses it with its own message.
	if (!program || holds(scope, program.id, roles)) return;
	if (roles === GAMES) refuse(`You can't record games for ${program.name}.`);
	if (roles === PRACTICE) refuse(`You can't record practice for ${program.name}.`);
	refuse(`Only a coach can change ${program.name}.`);
}

const programOf = (state: State, id: string | undefined) => (id ? state.programs.get(id) : undefined);

const programOfTeam = (state: State, teamId: string | undefined) =>
	programOf(state, teamId ? state.teams.get(teamId)?.program_id : undefined);

function refuse(message: string): never {
	throw new MutationError(message);
}
