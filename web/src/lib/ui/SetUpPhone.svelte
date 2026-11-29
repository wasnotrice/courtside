<!--
  Asks for the setup link the coach sent (`https://…/#token=…`). Shown on a phone with
  no device token, and when the server stops accepting this phone's token. On an
  iPhone the home-screen app keeps its own storage, apart from Safari's, so the link
  is pasted here rather than opened.
-->
<script lang="ts">
	import { enterLink } from '$lib/sync/index.svelte';

	let { reason = null, waiting = 0 }: { reason?: string | null; waiting?: number } = $props();

	let link = $state('');
	let busy = $state(false);
	// svelte-ignore state_referenced_locally
	let err = $state(reason);

	async function submit(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		err = await enterLink(link);
		busy = false;
		// Start over with the new token. Queued changes are kept on this device and sync
		// then, as long as the token is for the same organization: each organization's
		// data, queue included, is a separate database.
		if (!err) location.reload();
	}
</script>

<form class="setup" onsubmit={submit}>
	<p class="big">This phone isn't set up</p>
	<p>
		Paste the link the coach sent you.
		{#if waiting}{waiting} {waiting === 1 ? 'change is' : 'changes are'} waiting and will sync once it's set up.{/if}
	</p>
	<label class="field">
		<span>Setup link</span>
		<input autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="https://…/#token=…" bind:value={link} />
	</label>
	{#if err}<p class="err" role="alert">{err}</p>{/if}
	<button class="primary wide" type="submit" disabled={busy || !link.trim()}>{busy ? 'Checking…' : 'Set up this phone'}</button>
</form>

<style>
	.setup {
		display: grid;
		gap: 12px;
		padding: 16px 0;
	}
	.setup p {
		margin: 0;
	}
</style>
