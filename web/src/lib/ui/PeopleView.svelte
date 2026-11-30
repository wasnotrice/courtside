<!--
  A program's people, for its admins: who has which roles, inviting someone (by email,
  with how to get the app), changing or removing their roles, and resending an invite
  (docs/games-plan.md, "People and roles"). Read from the server: needs a connection.
-->
<script lang="ts">
	import type { Person, Role } from '$lib/sync/index.svelte';
	import { administers, inviteProblem, OFFLINE, ROLES, shortDate } from '$lib/sync/people';
	import { HttpError } from '$lib/sync/transport';
	import { getApp } from './context.svelte';
	import RoleChecks from './RoleChecks.svelte';
	import StatusPill from './StatusPill.svelte';

	const app = getApp();
	const program = $derived(app.program);
	const allowed = $derived(program ? administers(app.sync.snapshot.scope, program.id) : false);

	let people = $state<Person[] | null>(null);
	let loadError = $state('');
	let err = $state('');
	let busy = $state(false);

	let inviting = $state(false);
	let name = $state('');
	let email = $state('');
	let roles = $state<Role[]>(['games']);

	let editing = $state<string | null>(null);
	let editRoles = $state<Role[]>([]);

	async function load() {
		if (!program || !allowed) return;
		loadError = '';
		try {
			people = await app.sync.people(program.id);
		} catch {
			loadError = "Couldn't load the people in this program. It needs a connection.";
		}
	}
	$effect(() => {
		void program?.id;
		load();
	});

	async function attempt(fn: () => Promise<void>) {
		busy = true;
		err = '';
		try {
			await fn();
		} catch (e) {
			// The server's refusals say what's wrong; anything else is the connection.
			err = e instanceof HttpError ? e.message : OFFLINE;
		}
		busy = false;
	}

	function invite(e: SubmitEvent) {
		e.preventDefault();
		const problem = inviteProblem({ name, email, roles });
		if (problem) return (err = problem);
		attempt(async () => {
			const result = await app.sync.invite(program!.id, { name: name.trim(), email: email.trim(), roles });
			app.showToast(
				result.emailed
					? `Invited ${result.person.name}. They'll get an email.`
					: `Added ${result.person.name}. Email isn't set up yet, so tell them to sign in with ${result.person.email}.`
			);
			inviting = false;
			name = email = '';
			roles = ['games'];
			await load();
		});
	}

	const saveRoles = (p: Person) =>
		attempt(async () => {
			const updated = await app.sync.setRoles(program!.id, p.id, editRoles);
			app.showToast(updated ? `Saved ${p.name}'s roles.` : `Removed ${p.name} from ${program!.name}.`);
			editing = null;
			await load();
		});

	const resend = (p: Person) =>
		attempt(async () => {
			await app.sync.resendInvite(program!.id, p.id);
			app.showToast(`Sent ${p.name} the invite again.`);
			await load();
		});

	const label = (role: Role) => ROLES.find((r) => r.role === role)?.label ?? role;

	function status(p: Person) {
		if (p.status === 'signed_in') return '';
		if (p.status === 'invited') return `Invited, expires ${shortDate(p.invite_expires_at!)}`;
		return 'Invite expired';
	}
</script>

<header class="top">
	<div class="row"><button class="back" onclick={() => (app.more = 'menu')}>‹ More</button><StatusPill /></div>
	<h1>People</h1>
	{#if program}<p class="muted" style="margin:0">{program.name}</p>{/if}
</header>

<main class="people">
	{#if !program}
		<p class="muted">Choose a program first.</p>
	{:else if !allowed}
		<p class="muted">Only an admin of {program.name} can manage its people.</p>
	{:else if loadError}
		<div class="note">{loadError} <button class="secondary" onclick={load}>Try again</button></div>
	{:else if !people}
		<p class="muted">Loading…</p>
	{:else}
		{#each people as p (p.id)}
			<div class="person">
				<div class="row">
					<span>
						<b>{p.name}</b><br />
						<span class="muted">{p.roles.map(label).join(', ')}{#if status(p)} · {status(p)}{/if}</span>
					</span>
					{#if editing !== p.id}
						<button class="secondary" onclick={() => ((editing = p.id), (editRoles = [...p.roles]), (err = ''))}>Edit</button>
					{/if}
				</div>
				{#if editing === p.id}
					<RoleChecks bind:roles={editRoles} legend={p.email} />
					<div class="toolbar">
						{#if editRoles.length}
							<button class="primary" disabled={busy} onclick={() => saveRoles(p)}>Save</button>
						{:else}
							<button class="danger" disabled={busy} onclick={() => saveRoles(p)}>Remove from {program.name}</button>
						{/if}
						{#if p.status !== 'signed_in'}
							<button class="secondary" disabled={busy} onclick={() => resend(p)}>Resend invite</button>
						{/if}
						<button class="secondary" onclick={() => (editing = null)}>Cancel</button>
					</div>
				{/if}
			</div>
		{/each}

		{#if inviting}
			<form class="invite" onsubmit={invite}>
				<h2>Invite someone</h2>
				<label class="field"><span>Name</span><input autocomplete="off" bind:value={name} /></label>
				<label class="field">
					<span>Email</span>
					<input type="email" autocomplete="off" autocapitalize="off" spellcheck="false" bind:value={email} />
				</label>
				<RoleChecks bind:roles legend="What they can do in {program.name}" />
				<p class="hint">They'll get an email saying how to get Courtside and sign in with this address. It works for 7 days.</p>
				<div class="toolbar">
					<button class="primary" type="submit" disabled={busy}>Invite</button>
					<button class="secondary" type="button" onclick={() => ((inviting = false), (err = ''))}>Cancel</button>
				</div>
			</form>
		{:else}
			<button class="primary wide" onclick={() => ((inviting = true), (err = ''))}>Invite someone</button>
		{/if}
	{/if}

	{#if err}<p class="err" role="alert">{err}</p>{/if}
</main>

<style>
	.people,
	.invite {
		display: grid;
		gap: 12px;
	}
	.person {
		display: grid;
		gap: 10px;
		padding: 8px 0;
		border-bottom: 1px solid var(--line);
	}
	h2 {
		margin: 8px 0 0;
		font-size: 15px;
	}
</style>
