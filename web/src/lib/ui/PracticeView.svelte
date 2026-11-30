<script lang="ts">
	import { lostChanges } from '$lib/sync/restore';
	import LostNotes from './LostNotes.svelte';
	import { getApp } from './context.svelte';
	import {
		addDays,
		dayLabel,
		drillsByUse,
		KINDS,
		readSetup,
		results,
		rosterOf,
		runsOn,
		seasonFor,
		seasonOf,
		setupText,
		summary,
		todayISO
	} from './domain';
	import ScopeBar from './ScopeBar.svelte';
	import Sheet from './Sheet.svelte';
	import SetupField from './SetupField.svelte';
	import StatusPill from './StatusPill.svelte';
	import Tabs from './Tabs.svelte';
	import type { Kind } from '$lib/sync/types';

	const app = getApp();
	const view = $derived(app.view);
	const today = todayISO();
	let picker: HTMLInputElement;

	// The phone's date picker can clear the date; that means today.
	function chooseDate(value: string) {
		app.date = value || today;
	}
	const program = $derived(app.program!);
	const runs = $derived(runsOn(view, app.date).filter((r) => r.program_id === program.id));
	// Everyone on the program's rosters for the season this date falls in.
	const total = $derived(rosterOf(view, program.id, seasonOf(view, app.date)?.id).length);
	const drills = $derived(drillsByUse(view).filter((d) => d.program_id === program.id && !d.archived));
	// Results into a deleted drill run get a note of their own, to restore it.
	const lostRuns = $derived(lostChanges(app.sync.snapshot.rejections, view).filter((l) => l.kind === 'run'));
	const rejected = $derived(app.sync.snapshot.rejections.length - lostRuns.reduce((n, l) => n + l.rejections.length, 0));

	// The "Add a drill" sheet.
	let adding = $state(false);
	let pick = $state<string | null>(null);
	let creating = $state(false);
	let name = $state('');
	let kind = $state<Kind>('makes');
	let setup = $state('');
	let err = $state('');

	function openAdd() {
		adding = true;
		pick = null;
		creating = false;
		err = '';
	}

	function choose(drillId: string) {
		pick = drillId;
		setup = String(view.drills.get(drillId)?.default_setup ?? '');
		err = '';
	}

	function newDrill() {
		creating = true;
		name = '';
		kind = 'makes';
		setup = '50';
		err = '';
	}

	function setKind(k: Kind) {
		kind = k;
		setup = k === 'makes' ? '50' : k === 'count' ? '60' : '';
	}

	async function start(drillId: string, k: Kind, draftSetup: string, create?: { name: string }) {
		const res = readSetup(k, draftSetup);
		if ('err' in res) return (err = res.err);

		// The first practice of a school year starts its season, even offline; only a
		// coach can, so anyone else is told to ask one.
		const season = seasonFor(view, app.date, app.scope);
		if ('reason' in season) return (err = season.reason);

		const runId = crypto.randomUUID();
		const ok = await app.mutate(
			...season.changes,
			...(create
				? [
						{
							name: 'drill.put' as const,
							args: { id: drillId, program_id: program.id, name: create.name, kind: k, default_setup: res.v, archived: false }
						}
					]
				: []),
			{ name: 'run.create', args: { id: runId, program_id: program.id, date: app.date, drill_id: drillId, setup: res.v } }
		);
		if (!ok) return;
		adding = false;
		app.openRun(runId);
	}

	function createAndStart() {
		if (!name.trim()) return (err = 'Give the drill a name.');
		void start(crypto.randomUUID(), kind, setup, { name: name.trim() });
	}
</script>

<header class="top">
	<div class="row"><h1>Practice</h1><StatusPill /></div>
	<!-- The date new drills go on. Tapping the middle opens the phone's date picker. -->
	<div class="daystep" class:other={app.date !== today}>
		<button aria-label="Previous day" onclick={() => (app.date = addDays(app.date, -1))}>‹</button>
		<label>
			<span class="sr">Practice date</span>
			<span aria-hidden="true">{dayLabel(app.date, today)}</span>
			<input
				type="date"
				bind:this={picker}
				value={app.date}
				onchange={(e) => chooseDate(e.currentTarget.value)}
				onclick={() => {
					try {
						picker.showPicker();
					} catch {
						// Older browsers open it on their own.
					}
				}}
			/>
		</label>
		<button aria-label="Next day" onclick={() => (app.date = addDays(app.date, 1))}>›</button>
	</div>
	{#if app.date !== today}
		<button class="link back" onclick={() => (app.date = today)}>Back to today</button>
	{/if}
	<ScopeBar />
</header>

<main>
	<LostNotes kind="run" />
	{#if rejected}
		<button class="note banner" onclick={() => app.openMore('sync')}>
			{rejected} change{rejected === 1 ? ' was' : 's were'} not saved. Review in Sync.
		</button>
	{/if}
	{#if !total}
		<div class="note">
			No players on a roster for this season yet. <button class="link" onclick={() => app.go('roster')}>Go to Roster</button>
		</div>
	{/if}

	{#if runs.length}
		<ul class="runs">
			{#each runs as run (run.id)}
				{@const d = view.drills.get(run.drill_id)}
				{#if d}
					<li>
						<button class="card" onclick={() => app.openRun(run.id)}>
							<span class="cname">{d.name}</span><span class="tag k-{d.kind}">{KINDS[d.kind].name}</span>
							<span class="cmeta">{setupText(d.kind, run.setup)} · {results(view, run.id).size} of {total} entered</span>
							<span class="csum">{summary(view, d, run)}</span>
						</button>
					</li>
				{/if}
			{/each}
		</ul>
	{:else}
		<div class="empty">
			<p class="big">No drills logged for this practice</p>
			<p>Add a drill, then enter each player's number as they report it.</p>
		</div>
	{/if}

	{#if app.can('practice')}
		<button class="primary wide" onclick={openAdd}>+ Add a drill</button>
	{/if}
</main>
<Tabs />

{#if adding}
	<Sheet onclose={() => (adding = false)}>
		{#if creating}
			<h2>New drill</h2>
			<label class="field"><span>Name</span><input autocomplete="off" bind:value={name} placeholder="Mikan drill" /></label>
			<div class="field">
				<span>What you record</span>
				<div class="seg">
					{#each Object.entries(KINDS) as [k, K] (k)}
						<button class:on={kind === k} onclick={() => setKind(k as Kind)}>{K.name}</button>
					{/each}
				</div>
				<p class="hint">{KINDS[kind].hint}</p>
			</div>
			{#key kind}
				<SetupField {kind} label={'Default ' + KINDS[kind].setupField.toLowerCase()} bind:value={setup} />
			{/key}
			{#if err}<p class="err" role="alert">{err}</p>{/if}
			<button class="primary wide" onclick={createAndStart}>Create and start</button>
		{:else}
			<h2>Add a drill</h2>
			<ul class="dlist">
				{#each drills as d (d.id)}
					{#if pick === d.id}
						<li class="pick">
							<div class="row"><b>{d.name}</b><span class="tag k-{d.kind}">{KINDS[d.kind].name}</span></div>
							<SetupField kind={d.kind} label={'For today: ' + KINDS[d.kind].setupField.toLowerCase()} bind:value={setup} />
							{#if err}<p class="err" role="alert">{err}</p>{/if}
							<button class="primary wide" onclick={() => start(d.id, d.kind, setup)}>Start</button>
						</li>
					{:else}
						<li>
							<button class="drow" onclick={() => choose(d.id)}>
								<span>{d.name}</span><span class="tag k-{d.kind}">{KINDS[d.kind].name}</span>
								<span class="muted">{setupText(d.kind, d.default_setup)}</span>
							</button>
						</li>
					{/if}
				{/each}
			</ul>
			{#if app.can('program')}
				<button class="secondary wide" onclick={newDrill}>+ New drill</button>
			{/if}
		{/if}
	</Sheet>
{/if}
