<script lang="ts">
	import { start } from '$lib/sync/index.svelte';
	import App from '$lib/ui/App.svelte';
	import SignIn from '$lib/ui/SignIn.svelte';

	const ready = start();
</script>

{#await ready}
	<p class="muted" style="padding-top: 24px">Loading…</p>
{:then startup}
	{#if startup.kind === 'setUp'}
		<main class="wrap-app"><SignIn reason={startup.reason} /></main>
	{:else}
		<App sync={startup.sync} notice={startup.notice} />
	{/if}
{:catch error}
	<div class="note" style="margin-top: 24px">
		Courtside couldn't start: {error.message}
	</div>
{/await}
