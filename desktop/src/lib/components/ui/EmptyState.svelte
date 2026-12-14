<script lang="ts">
  import type { Snippet } from 'svelte';
  let { title, message, icon, actions }: { title: string; message: string; icon?: Snippet; actions?: Snippet } = $props();
</script>

<div class="empty">
  {#if icon}<div class="icon">{@render icon()}</div>{/if}
  <p class="t-title">{title}</p>
  <p class="t-body ink-2 message">{message}</p>
  {#if actions}<div class="actions">{@render actions()}</div>{/if}
</div>

<style>
  .empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 8px;
    padding: 48px 24px;
    margin: auto;
    max-width: 440px;
  }
  .icon {
    display: grid;
    place-items: center;
    width: 48px;
    height: 48px;
    border-radius: 16px;
    background: var(--surface-raised);
    border: 0.5px solid var(--hairline);
    color: var(--ink-secondary);
    margin-bottom: 8px;
  }
  p {
    margin: 0;
  }
  .message {
    line-height: 1.5;
  }
  .actions {
    display: flex;
    gap: 8px;
    margin-top: 12px;
  }
</style>
