<!--
  Creating a program, with its varsity team (only an organization admin can). Whoever
  creates it becomes its admin and coach. Used by the first-run setup and Programs.
-->
<script lang="ts">
	import { DEFAULT_RULES } from '$lib/sync/basketball';
	import { getApp } from './context.svelte';
	import { draftOf, readRules, sameRules } from './games';
	import RulesEditor from './RulesEditor.svelte';

	let { name: initial = "Girls' basketball", oncreated }: { name?: string; oncreated?: (id: string) => void } = $props();

	const app = getApp();
	// svelte-ignore state_referenced_locally
	let name = $state(initial);
	let rules = $state(draftOf(DEFAULT_RULES));
	let err = $state('');

	async function create() {
		const read = readRules(rules);
		if ('err' in read) return (err = read.err);
		const id = crypto.randomUUID();
		const ok = await app.mutate(
			{ name: 'program.put', args: { id, name: name.trim(), sport: 'basketball' } },
			{
				name: 'team.put',
				args: {
					id: crypto.randomUUID(),
					program_id: id,
					name: 'Varsity',
					...(sameRules(read.rules, DEFAULT_RULES) ? {} : { default_rules: read.rules })
				}
			}
		);
		if (ok) {
			app.chooseProgram(id);
			oncreated?.(id);
		}
	}
</script>

<label class="field"><span>Program name</span><input autocomplete="off" bind:value={name} /></label>
<RulesEditor bind:draft={rules} />
<p class="hint">The rules varsity games start with. Each team can have its own.</p>
{#if err}<p class="err" role="alert">{err}</p>{/if}
<button class="primary wide" onclick={create}>Create program</button>
