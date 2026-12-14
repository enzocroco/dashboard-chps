<script lang="ts">
  import type { Snippet } from 'svelte';
  // Carte de tableau de bord : titre, sous-titre, accessoire à droite.
  let { title, subtitle, accessory, children, class: extra = '' }: {
    title?: string;
    subtitle?: string;
    accessory?: Snippet;
    children: Snippet;
    class?: string;
  } = $props();
</script>

<section class="card dash {extra}">
  {#if title || accessory}
    <header>
      <div class="heading">
        {#if title}<h3 class="t-card-title">{title}</h3>{/if}
        {#if subtitle}<p class="t-caption ink-3 num">{subtitle}</p>{/if}
      </div>
      {@render accessory?.()}
    </header>
  {/if}
  {@render children()}
</section>

<style>
  .dash {
    display: flex;
    flex-direction: column;
    gap: var(--space-md);
    padding: var(--space-lg);
    min-width: 0;
  }
  header {
    display: flex;
    align-items: flex-start;
    gap: var(--space-xs);
  }
  .heading {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  h3,
  p {
    margin: 0;
  }
</style>
