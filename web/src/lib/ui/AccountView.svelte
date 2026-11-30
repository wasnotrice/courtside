<!--
  The account page: who's signed in, their devices (rename this one, sign others out),
  and signing this phone out (docs/games-plan.md, "Screens"). Read from the server, so
  it needs a connection.
-->
<script lang="ts">
	import { signOutWarning } from '$lib/sync/account';
	import type { AccountDevice, AccountResponse } from '$lib/sync/index.svelte';
	import { getApp } from './context.svelte';
	import StatusPill from './StatusPill.svelte';

	const app = getApp();
	const s = $derived(app.sync.snapshot);

	let account = $state<AccountResponse | null>(null);
	let loadError = $state('');
	let renaming = $state(false);
	let name = $state('');
	let err = $state('');
	let busy = $state(false);
	let confirmSignOut = $state(false);
	let confirmRevoke = $state<string | null>(null);

	const thisDevice = $derived(account?.devices.find((d) => d.current));
	const others = $derived(account?.devices.filter((d) => !d.current) ?? []);
	const warning = $derived(signOutWarning(s.pending.length, s.rejections.length));

	async function load() {
		loadError = '';
		try {
			account = await app.sync.account();
		} catch {
			loadError = "Couldn't load your account. It needs a connection.";
		}
	}
	load();

	async function attempt(fn: () => Promise<void>) {
		busy = true;
		err = '';
		try {
			await fn();
		} catch {
			err = "That didn't go through. Check your connection and try again.";
		}
		busy = false;
	}

	const rename = (e: SubmitEvent) => (
		e.preventDefault(),
		attempt(async () => {
			await app.sync.renameDevice(thisDevice!.id, name);
			renaming = false;
			await load();
		})
	);

	const revoke = (d: AccountDevice) =>
		attempt(async () => {
			await app.sync.revokeDevice(d.id);
			confirmRevoke = null;
			app.showToast(`${d.name} is signed out.`);
			await load();
		});

	async function signOut() {
		busy = true;
		err = '';
		const result = await app.sync.signOut();
		busy = false;
		if (result.ok) location.reload();
		else err = result.reason;
	}

	async function syncFirst() {
		busy = true;
		err = '';
		await app.sync.engine.sync();
		busy = false;
		const after = app.sync.snapshot;
		if (after.pending.length) err = `Couldn't sync yet${after.lastError ? `: ${after.lastError}` : ''}. Try again with a connection.`;
	}

	const used = (at: string) => new Date(at).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
</script>

<header class="top">
	<div class="row"><button class="back" onclick={() => (app.more = 'menu')}>‹ More</button><StatusPill /></div>
	<h1>Account</h1>
</header>

<main class="account">
	{#if loadError}
		<div class="note">{loadError} <button class="secondary" onclick={load}>Try again</button></div>
	{:else if !account}
		<p class="muted">Loading…</p>
	{:else}
		{#if account.user}
			<p><b>{account.user.name}</b><br /><span class="muted">{account.user.email}</span></p>
		{:else}
			<p class="muted">This phone was set up with a link, not signed in as anyone.</p>
		{/if}

		<h2>This phone</h2>
		{#if renaming}
			<form class="rename" onsubmit={rename}>
				<label class="field"><span>Name</span><input autocomplete="off" bind:value={name} /></label>
				<div class="toolbar">
					<button class="primary" type="submit" disabled={busy || !name.trim()}>Save</button>
					<button class="secondary" type="button" onclick={() => (renaming = false)}>Cancel</button>
				</div>
			</form>
		{:else if thisDevice}
			<div class="row">
				<span>{thisDevice.name}</span>
				<button class="secondary" onclick={() => ((name = thisDevice.name), (renaming = true))}>Rename</button>
			</div>
		{/if}

		{#if others.length}
			<h2>Your other devices</h2>
			{#each others as d (d.id)}
				<div class="row device">
					<span>{d.name}<br /><span class="muted">Last used {used(d.last_used_at)}</span></span>
					{#if confirmRevoke === d.id}
						<button class="danger" disabled={busy} onclick={() => revoke(d)}>Sign it out</button>
					{:else}
						<button class="secondary" onclick={() => (confirmRevoke = d.id)}>Sign out</button>
					{/if}
				</div>
			{/each}
			<p class="hint">Signing out a lost phone stops it syncing at once.</p>
		{/if}
	{/if}

	{#if err}<p class="err" role="alert">{err}</p>{/if}

	<h2>Sign out</h2>
	{#if s.offline}
		<p class="hint">Signing out needs a connection. Turn off "Simulate offline" first.</p>
	{:else if !confirmSignOut}
		<button class="secondary wide" onclick={() => (confirmSignOut = true)}>Sign out of this phone</button>
	{:else}
		<div class="note">
			<p style="margin:0 0 10px">
				Signing out deletes this phone's Courtside data. Everything that has synced stays on the server.
				{#if warning}<b>{warning}</b>{/if}
			</p>
			<div class="toolbar">
				{#if warning}
					<button class="primary" disabled={busy || s.pending.length === 0} onclick={syncFirst}>Sync first</button>
					<button class="danger" disabled={busy} onclick={signOut}>Sign out anyway</button>
				{:else}
					<button class="danger" disabled={busy} onclick={signOut}>Yes, sign out</button>
				{/if}
				<button class="secondary" onclick={() => (confirmSignOut = false)}>Cancel</button>
			</div>
		</div>
	{/if}
</main>

<style>
	.account {
		display: grid;
		gap: 12px;
	}
	.account h2 {
		margin: 12px 0 0;
		font-size: 15px;
	}
	.account p {
		margin: 0;
	}
	.device {
		padding: 6px 0;
	}
</style>
