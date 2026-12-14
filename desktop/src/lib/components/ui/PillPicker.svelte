<script lang="ts" generics="T">
  // Sélecteur en pilules : l'indicateur glisse d'une option à l'autre (équivalent du matchedGeometryEffect).
  interface Props {
    options: T[];
    value: T;
    label?: (option: T) => string;
    small?: boolean;
    onchange?: (value: T) => void;
  }
  let { options, value = $bindable(), label = (o) => String(o), small = false, onchange }: Props = $props();

  let buttons: HTMLButtonElement[] = $state([]);
  let indicator = $state({ left: 0, width: 0, ready: false });

  $effect(() => {
    const index = options.indexOf(value);
    const target = buttons[index];
    if (!target) return;
    const update = () => (indicator = { left: target.offsetLeft, width: target.offsetWidth, ready: true });
    update();
    const observer = new ResizeObserver(update);
    observer.observe(target);
    return () => observer.disconnect();
  });

  function select(option: T) {
    value = option;
    onchange?.(option);
  }
</script>

<div class="pills" class:small role="tablist">
  {#if indicator.ready && options.includes(value)}
    <span class="indicator" style:transform="translateX({indicator.left - 4}px)" style:width="{indicator.width}px"></span>
  {/if}
  {#each options as option, index (index)}
    <button
      bind:this={buttons[index]}
      role="tab"
      aria-selected={option === value}
      class:selected={option === value}
      onclick={() => select(option)}
    >
      {label(option)}
    </button>
  {/each}
</div>

<style>
  .pills {
    position: relative;
    display: inline-flex;
    gap: 4px;
    padding: 4px;
    border-radius: 999px;
    background: var(--surface-sunken);
    flex-shrink: 0;
  }
  .indicator {
    position: absolute;
    top: 4px;
    left: 4px;
    height: 28px;
    border-radius: 999px;
    background: var(--ink);
    transition: transform var(--spring-panel), width var(--spring-panel);
  }
  .small .indicator {
    height: 24px;
  }
  button {
    position: relative;
    height: 28px;
    padding: 0 12px;
    border: none;
    border-radius: 999px;
    background: transparent;
    color: var(--ink-secondary);
    font-size: 13px;
    font-weight: 500;
    font-variant-numeric: tabular-nums;
    white-space: nowrap;
    transition: color var(--spring-micro), background-color var(--spring-micro);
  }
  .small button {
    height: 24px;
    padding: 0 8px;
    font-size: 12px;
  }
  button:hover:not(.selected) {
    color: var(--ink);
    background: var(--hover-fill);
  }
  button.selected {
    color: var(--on-ink);
  }
</style>
