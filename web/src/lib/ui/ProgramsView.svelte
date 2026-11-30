<!-- The organization's programs, for organization admins: switch between them, or create one. -->
<script lang="ts">
	import { getApp } from './context.svelte';
	import ProgramForm from './ProgramForm.svelte';
	import StatusPill from './StatusPill.svelte';

	const app = getApp();
	let creating = $state(false);
</script>

<header class="top">
	<div class="row"><button class="back" onclick={() => (app.more = 'menu')}>‹ More</button><StatusPill /></div>
	<h1>Programs</h1>
</header>

<main class="programs">
	{#each app.programs as p (p.id)}
		<button class="card" onclick={() => (app.chooseProgram(p.id), app.showToast(`Switched to ${p.name}.`))}>
			<b>{p.name}</b>
			<span class="muted">{p.id === app.program?.id ? 'Showing now' : 'Switch to it'}</span>
		</button>
	{/each}

	{#if creating}
		<h2>New program</h2>
		<ProgramForm name="" oncreated={() => ((creating = false), app.showToast('Program created.'))} />
		<button class="secondary wide" onclick={() => (creating = false)}>Cancel</button>
	{:else}
		<button class="primary wide" onclick={() => (creating = true)}>+ New program</button>
	{/if}
	<p class="hint">You're an admin of every program. Whoever creates one is also its coach.</p>
</main>

<style>
	.programs {
		display: grid;
		gap: 10px;
	}
	h2 {
		margin: 8px 0 0;
		font-size: 15px;
	}
</style>
