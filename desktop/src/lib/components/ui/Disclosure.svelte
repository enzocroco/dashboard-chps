<script lang="ts">
  import ChevronDown from '@lucide/svelte/icons/chevron-down';
  let { title, count, expanded = $bindable(true) }: { title: string; count: number; expanded?: boolean } = $props();
</script>

<button class="disclosure" aria-expanded={expanded} onclick={() => (expanded = !expanded)}>
  <span class="chevron" class:collapsed={!expanded}><ChevronDown size={12} strokeWidth={2.5} /></span>
  <span class="t-body-em">{title}</span>
  <span class="badge num">{count}</span>
</button>

<style>
  .disclosure {
    display: flex;
    align-items: center;
    gap: 8px;
    width: 100%;
    height: 28px;
    padding: 0;
    border: none;
    background: none;
    color: var(--ink-secondary);
    transition: color var(--spring-micro);
  }
  .disclosure:hover {
    color: var(--ink);
  }
  .chevron {
    display: grid;
    place-items: center;
    width: 16px;
    transition: transform var(--spring-micro);
  }
  .chevron.collapsed {
    transform: rotate(-90deg);
  }
</style>
