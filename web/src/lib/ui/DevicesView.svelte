<!--
  The devices of everyone in a program, for its admins, to sign out a lost phone
  (docs/games-plan.md, "Screens"). Read from the server: needs a connection.
-->
<script lang="ts">
	import type { ProgramDevice } from '$lib/sync/index.svelte';
	import { administers, OFFLINE, shortDate } from '$lib/sync/people';
	import { getApp } from './context.svelte';
	import StatusPill from './StatusPill.svelte';

	const app = getApp();
	const program = $derived(app.program);
	const allowed = $derived(program ? administers(app.sync.snapshot.scope, program.id) : false);

	let devices = $state<ProgramDevice[] | null>(null);
	let loadError = $state('');
	let err = $state('');
	/** The device whose Sign out is waiting to be confirmed. */
	let confirming = $state<string | null>(null);
	let busy = $state(false);

	async function load() {
		if (!program || !allowed) return;
		loadError = '';
		try {
			devices = await app.sync.programDevices(program.id);
		} catch {
			loadError = "Couldn't load the devices. It needs a connection.";
		}
	}
	$effect(() => {
		void program?.id;
		load();
	});

	async function revoke(d: ProgramDevice) {
		busy = true;
		err = '';
		try {
			await app.sync.revokeDevice(d.id);
			app.showToast(`${d.name} is signed out.`);
			confirming = null;
			await load();
		} catch {
			err = OFFLINE;
		}
		busy = false;
	}

	const mine = (d: ProgramDevice) => d.id === app.sync.device.id;
</script>

<header class="top">
	<div class="row"><button class="back" onclick={() => (app.more = 'menu')}>‹ More</button><StatusPill /></div>
	<h1>Devices</h1>
	{#if program}<p class="muted" style="margin:0">{program.name}</p>{/if}
</header>

<main class="devices">
	{#if !program}
		<p class="muted">Choose a program first.</p>
	{:else if !allowed}
		<p class="muted">Only an admin of {program.name} can see its devices.</p>
	{:else if loadError}
		<div class="note">{loadError} <button class="secondary" onclick={load}>Try again</button></div>
	{:else if !devices}
		<p class="muted">Loading…</p>
	{:else if devices.length === 0}
		<p class="muted">Nobody in {program.name} has signed in on a device yet.</p>
	{:else}
		{#each devices as d (d.id)}
			<div class="row device">
				<span>
					{d.name}{#if mine(d)} <span class="muted">(this phone)</span>{/if}<br />
					<span class="muted">{d.user.name} · last used {shortDate(d.last_used_at)}</span>
				</span>
				{#if mine(d)}
					<span></span>
				{:else if confirming === d.id}
					<button class="danger" disabled={busy} onclick={() => revoke(d)}>Sign it out</button>
				{:else}
					<button class="secondary" onclick={() => (confirming = d.id)}>Sign out</button>
				{/if}
			</div>
		{/each}
		<p class="hint">Signing out a device stops it syncing at once. To sign out this phone, use Account.</p>
	{/if}
	{#if err}<p class="err" role="alert">{err}</p>{/if}
</main>

<style>
	.devices {
		display: grid;
		gap: 10px;
	}
	.device {
		padding: 6px 0;
	}
</style>
