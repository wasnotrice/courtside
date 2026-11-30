<!--
  Shown when this phone's user has no program yet. An organization admin creates the
  first one; anyone else is waiting to be added to one.
-->
<script lang="ts">
	import { createsPrograms } from '$lib/sync/permissions';
	import { getApp } from './context.svelte';
	import ProgramForm from './ProgramForm.svelte';

	const app = getApp();
	const creates = $derived(createsPrograms(app.scope));
</script>

<header class="top"><div class="row"><h1>Courtside</h1></div></header>
<main>
	{#if creates}
		<div class="empty">
			<p class="big">Set up your program</p>
			<p>A program is one sport for one gender, such as girls' basketball. It starts with a varsity team; add JV from the roster.</p>
		</div>
		<ProgramForm />
	{:else}
		<div class="empty">
			<p class="big">You're not in a program yet</p>
			<p>Ask an admin to add you to one. It shows up here as soon as they do.</p>
		</div>
	{/if}
</main>
