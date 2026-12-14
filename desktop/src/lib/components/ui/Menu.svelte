<script module lang="ts">
  export type MenuItem =
    | { label: string; action: () => void; danger?: boolean; checked?: boolean; disabled?: boolean }
    | { separator: true }
    | { header: string };
</script>

<script lang="ts">
  import type { Snippet } from 'svelte';
  import { fade } from 'svelte/transition';
  // Menu déroulant léger (positionné en fixe pour échapper aux conteneurs défilants).

  let { items, label, trigger, small = true, buttonClass = 'icon-btn', align = 'end' }: {
    items: MenuItem[];
    label: string;
    trigger: Snippet;
    small?: boolean;
    buttonClass?: string;
    align?: 'start' | 'end';
  } = $props();

  let open = $state(false);
  let button: HTMLButtonElement | undefined = $state();
  let position = $state({ top: 0, left: 0, right: 0 });

  function toggle(event: MouseEvent) {
    event.stopPropagation();
    if (!button) return;
    const rect = button.getBoundingClientRect();
    const below = rect.bottom + 4;
    position = { top: below, left: rect.left, right: window.innerWidth - rect.right };
    open = !open;
  }

  function choose(item: MenuItem) {
    open = false;
    if ('action' in item && !item.disabled) item.action();
  }

  $effect(() => {
    if (!open) return;
    const close = (event: Event) => {
      if (event instanceof KeyboardEvent && event.key !== 'Escape') return;
      open = false;
    };
    const timer = setTimeout(() => {
      window.addEventListener('mousedown', close);
      window.addEventListener('keydown', close);
      window.addEventListener('blur', close);
    });
    return () => {
      clearTimeout(timer);
      window.removeEventListener('mousedown', close);
      window.removeEventListener('keydown', close);
      window.removeEventListener('blur', close);
    };
  });
</script>

<button bind:this={button} class={buttonClass} class:small title={label} aria-label={label} aria-haspopup="menu" aria-expanded={open} onclick={toggle}>
  {@render trigger()}
</button>

{#if open}
  <div
    class="menu floating"
    role="menu"
    tabindex="-1"
    style:top="{position.top}px"
    style:left={align === 'start' ? `${position.left}px` : 'auto'}
    style:right={align === 'end' ? `${position.right}px` : 'auto'}
    transition:fade={{ duration: 100 }}
    onmousedown={(e) => e.stopPropagation()}
  >
    {#each items as item, i (i)}
      {#if 'separator' in item}
        <hr class="divider" />
      {:else if 'header' in item}
        <p class="label head">{item.header}</p>
      {:else}
        <button role="menuitem" class:danger={item.danger} disabled={item.disabled} onclick={() => choose(item)}>
          <span class="check">{item.checked ? '✓' : ''}</span>
          <span class="truncate">{item.label}</span>
        </button>
      {/if}
    {/each}
  </div>
{/if}

<style>
  .menu {
    position: fixed;
    z-index: 90;
    min-width: 200px;
    max-width: 360px;
    max-height: 60vh;
    overflow: auto;
    padding: 4px;
    border-radius: 12px;
    border: 0.5px solid var(--hairline);
    display: flex;
    flex-direction: column;
  }
  .menu button {
    display: flex;
    align-items: center;
    gap: 4px;
    height: 28px;
    padding: 0 12px 0 4px;
    border: none;
    border-radius: 8px;
    background: none;
    text-align: left;
    font-size: 13px;
  }
  .menu button:hover:not(:disabled) {
    background: var(--accent);
    color: #fff;
  }
  .menu button:disabled {
    opacity: 0.4;
  }
  .menu button.danger {
    color: var(--accent);
  }
  .menu button.danger:hover {
    color: #fff;
  }
  .check {
    width: 16px;
    text-align: center;
    font-size: 12px;
  }
  .divider {
    margin: 4px 8px;
  }
  .head {
    margin: 8px 12px 4px;
  }
</style>
