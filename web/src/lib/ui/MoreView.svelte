<!-- The More tab: the account page, People and Devices for admins, Programs for organization admins, and the sync inspector. -->
<script lang="ts">
	import { administersAny } from '$lib/sync/people';
	import { createsPrograms } from '$lib/sync/permissions';
	import AccountView from './AccountView.svelte';
	import DevicesView from './DevicesView.svelte';
	import PeopleView from './PeopleView.svelte';
	import ProgramsView from './ProgramsView.svelte';
	import { getApp } from './context.svelte';
	import RejectionCount from './RejectionCount.svelte';
	import StatusPill from './StatusPill.svelte';
	import SyncInspector from './SyncInspector.svelte';
	import Tabs from './Tabs.svelte';

	const app = getApp();
	const admin = $derived(administersAny(app.scope));
	const orgAdmin = $derived(createsPrograms(app.scope));
</script>

{#if app.more === 'account'}
	<AccountView />
{:else if app.more === 'people'}
	<PeopleView />
{:else if app.more === 'devices'}
	<DevicesView />
{:else if app.more === 'programs'}
	<ProgramsView />
{:else if app.more === 'sync'}
	<SyncInspector />
{:else}
	<header class="top"><div class="row"><h1>More</h1><StatusPill /></div></header>
	<main class="more">
		<button class="card" onclick={() => (app.more = 'account')}>
			<b>Account</b>
			<span class="muted">{app.sync.device.name}</span>
		</button>
		{#if admin}
			<button class="card" onclick={() => (app.more = 'people')}>
				<b>People</b>
				<span class="muted">Invite people and choose what they can do</span>
			</button>
			<button class="card" onclick={() => (app.more = 'devices')}>
				<b>Devices</b>
				<span class="muted">Everyone's phones, to sign out a lost one</span>
			</button>
		{/if}
		{#if orgAdmin}
			<button class="card" onclick={() => (app.more = 'programs')}>
				<b>Programs</b>
				<span class="muted">Switch programs, or create one</span>
			</button>
		{/if}
		<button class="card" onclick={() => (app.more = 'sync')}>
			<b>Sync<RejectionCount /></b>
			<span class="muted">Pending changes, rejections and storage</span>
		</button>
	</main>
{/if}
<!-- On every More screen, so there's always a way out. -->
<Tabs />

<style>
	.more {
		display: grid;
		gap: 10px;
	}
</style>
