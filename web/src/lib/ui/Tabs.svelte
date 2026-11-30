<script lang="ts">
	import { getApp, type Tab } from './context.svelte';
	import RejectionCount from './RejectionCount.svelte';

	const app = getApp();
	const tabs: [Tab, string][] = [
		['today', 'Practice'],
		['games', 'Games'],
		['roster', 'Roster'],
		['history', 'History'],
		['more', 'More']
	];
</script>

<nav class="tabs" aria-label="Sections">
	<div>
		{#each tabs as [id, label] (id)}
			<button class="tab" aria-current={app.tab === id ? 'page' : undefined} onclick={() => app.go(id)}>
				{label}{#if id === 'more'}<RejectionCount />{/if}
			</button>
		{/each}
	</div>
</nav>
