<!-- Checkboxes for a person's roles in a program, with what each lets them do. -->
<script lang="ts">
	import type { Role } from '$lib/sync/index.svelte';
	import { ROLES } from '$lib/sync/people';

	let { roles = $bindable(), legend }: { roles: Role[]; legend: string } = $props();

	const toggle = (role: Role) => (roles = roles.includes(role) ? roles.filter((r) => r !== role) : [...roles, role]);
</script>

<fieldset class="roles">
	<legend class="muted">{legend}</legend>
	{#each ROLES as r (r.role)}
		<label class="check">
			<input type="checkbox" checked={roles.includes(r.role)} onchange={() => toggle(r.role)} />
			<span><b>{r.label}</b> <span class="muted">{r.does}</span></span>
		</label>
	{/each}
</fieldset>

<style>
	.roles {
		border: 0;
		padding: 0;
		margin: 0;
		display: grid;
		gap: 8px;
	}
</style>
