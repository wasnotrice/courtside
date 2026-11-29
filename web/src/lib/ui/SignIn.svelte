<!--
  Signs this phone in: an email address, then the six-digit code the server emails
  (docs/games-plan.md, "Signing in"). Shown on a phone with no device token, and when
  the server stops accepting this phone's token. A setup link (`bin/device`) is behind
  "Have a setup link?": on an iPhone the home-screen app keeps its own storage, apart
  from Safari's, so the link is pasted here rather than opened.
-->
<script lang="ts">
	import { askForCode, enterCode, enterLink } from '$lib/sync/index.svelte';

	let { reason = null, waiting = 0 }: { reason?: string | null; waiting?: number } = $props();

	type Step = 'email' | 'code' | 'link';
	let step = $state<Step>('email');
	let email = $state('');
	let code = $state('');
	let link = $state('');
	let busy = $state(false);
	// svelte-ignore state_referenced_locally
	let err = $state(reason);

	async function run(fn: () => Promise<string | null>, next?: Step) {
		busy = true;
		err = await fn();
		busy = false;
		if (err) return;
		// Signed in: start over with the new token. Queued changes are kept on this
		// device and sync then, as long as it's the same organization: each
		// organization's data, queue included, is a separate database.
		if (!next) location.reload();
		else step = next;
	}

	const submitEmail = (e: SubmitEvent) => (e.preventDefault(), run(() => askForCode(email), 'code'));
	const submitCode = (e: SubmitEvent) => (e.preventDefault(), run(() => enterCode(email, code)));
	const submitLink = (e: SubmitEvent) => (e.preventDefault(), run(() => enterLink(link)));

	function go(to: Step) {
		step = to;
		err = null;
		code = '';
	}
</script>

<div class="signin">
	<p class="big">Sign in</p>
	{#if waiting}
		<p>{waiting} {waiting === 1 ? 'change is' : 'changes are'} waiting and will sync once you're signed in.</p>
	{/if}

	{#if step === 'email'}
		<form onsubmit={submitEmail}>
			<label class="field">
				<span>Email</span>
				<input type="email" autocomplete="email" autocapitalize="off" spellcheck="false" bind:value={email} />
			</label>
			{#if err}<p class="err" role="alert">{err}</p>{/if}
			<button class="primary wide" type="submit" disabled={busy || !email.trim()}>{busy ? 'Sending…' : 'Email me a code'}</button>
		</form>
		<button class="link" onclick={() => go('link')}>Have a setup link?</button>
	{:else if step === 'code'}
		<form onsubmit={submitCode}>
			<p>If {email.trim()} can use Courtside, a six-digit code is on its way. It works for 10 minutes.</p>
			<label class="field">
				<span>Code</span>
				<input inputmode="numeric" autocomplete="one-time-code" maxlength="6" bind:value={code} />
			</label>
			{#if err}<p class="err" role="alert">{err}</p>{/if}
			<button class="primary wide" type="submit" disabled={busy || code.trim().length < 6}>{busy ? 'Checking…' : 'Sign in'}</button>
		</form>
		<button class="link" onclick={() => go('email')}>Use another email, or send a new code</button>
	{:else}
		<form onsubmit={submitLink}>
			<p>Paste the setup link you were sent.</p>
			<label class="field">
				<span>Setup link</span>
				<input autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="https://…/#token=…" bind:value={link} />
			</label>
			{#if err}<p class="err" role="alert">{err}</p>{/if}
			<button class="primary wide" type="submit" disabled={busy || !link.trim()}>{busy ? 'Checking…' : 'Set up this phone'}</button>
		</form>
		<button class="link" onclick={() => go('email')}>Sign in with email instead</button>
	{/if}
</div>

<style>
	.signin,
	form {
		display: grid;
		gap: 12px;
	}
	.signin {
		padding: 16px 0;
	}
	.signin p {
		margin: 0;
	}
	.link {
		background: none;
		border: 0;
		color: var(--accent);
		padding: 4px 0;
		justify-self: start;
		font-weight: 500;
	}
</style>
