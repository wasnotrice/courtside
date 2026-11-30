<!-- "&nbsp;(2)" after a label, when this phone has rejections it hasn't dismissed. -->
<script lang="ts">
	import { getApp } from './context.svelte';

	const app = getApp();
	const count = $derived(app.sync.snapshot.rejections.length);
</script>

{#if count}&nbsp;({count}){/if}
