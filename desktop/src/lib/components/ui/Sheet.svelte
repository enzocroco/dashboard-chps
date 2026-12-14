<script lang="ts">
  import type { Snippet } from 'svelte';
  import { fade, scale } from 'svelte/transition';
  import { cubicOut, backOut } from 'svelte/easing';
  // Feuille modale centrée (équivalent des .sheet macOS). Échap ferme, le focus est piégé.
  let { width = 560, onclose, children, label }: { width?: number; onclose: () => void; children: Snippet; label: string } = $props();
  let panel: HTMLDivElement | undefined = $state();

  $effect(() => {
    const previous = document.activeElement as HTMLElement | null;
    queueMicrotask(() => {
      const target = panel?.querySelector<HTMLElement>('[autofocus], input, textarea, select, button:not(.icon-btn)');
      (target ?? panel)?.focus();
    });
    return () => previous?.focus?.();
  });

  function onkeydown(event: KeyboardEvent) {
    if (event.key === 'Escape') {
      event.stopPropagation();
      onclose();
    }
    if (event.key === 'Tab' && panel) {
      const focusable = [...panel.querySelectorAll<HTMLElement>('button, input, textarea, select, a[href], [tabindex]:not([tabindex="-1"])')].filter(
        (el) => !el.hasAttribute('disabled') && el.offsetParent !== null
      );
      if (!focusable.length) return;
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        last.focus();
        event.preventDefault();
      } else if (!event.shiftKey && document.activeElement === last) {
        first.focus();
        event.preventDefault();
      }
    }
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="backdrop" transition:fade={{ duration: 160, easing: cubicOut }} onmousedown={(e) => e.target === e.currentTarget && onclose()} {onkeydown}>
  <div
    bind:this={panel}
    class="sheet floating"
    style:width="min({width}px, calc(100vw - 48px))"
    role="dialog"
    aria-modal="true"
    aria-label={label}
    tabindex="-1"
    transition:scale={{ start: 0.96, duration: 300, easing: backOut, opacity: 0 }}
  >
    {@render children()}
  </div>
</div>

<style>
  .backdrop {
    position: fixed;
    inset: 0;
    z-index: 50;
    display: grid;
    place-items: center;
    padding: 24px;
    background: rgb(20 16 12 / 0.28);
  }
  .sheet {
    max-height: calc(100vh - 48px);
    display: flex;
    flex-direction: column;
    overflow: hidden;
    background: var(--surface);
    border: 0.5px solid var(--hairline);
    outline: none;
  }
</style>
