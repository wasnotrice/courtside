<!-- The More tab: the account page and the sync inspector (later, People, Devices and Programs). -->
<script lang="ts">
	import AccountView from './AccountView.svelte';
	import { getApp } from './context.svelte';
	import RejectionCount from './RejectionCount.svelte';
	import StatusPill from './StatusPill.svelte';
	import SyncInspector from './SyncInspector.svelte';

	const app = getApp();
</script>

{#if app.more === 'account'}
	<AccountView />
{:else if app.more === 'sync'}
	<SyncInspector />
{:else}
	<header class="top"><div class="row"><h1>More</h1><StatusPill /></div></header>
	<main class="more">
		<button class="card" onclick={() => (app.more = 'account')}>
			<b>Account</b>
			<span class="muted">{app.sync.device.name}</span>
		</button>
		<button class="card" onclick={() => (app.more = 'sync')}>
			<b>Sync<RejectionCount /></b>
			<span class="muted">Pending changes, rejections and storage</span>
		</button>
	</main>
{/if}

<style>
	.more {
		display: grid;
		gap: 10px;
	}
</style>
