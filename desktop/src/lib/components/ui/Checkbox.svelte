<script lang="ts">
  // Case ronde animée : remplissage à ressort puis tracé de la coche.
  interface Props {
    checked: boolean;
    tint?: string;
    label?: string;
    onclick: () => void;
  }
  let { checked, tint = 'var(--ink)', label, onclick }: Props = $props();
</script>

<button
  class="check"
  class:on={checked}
  style:--tint={tint}
  role="checkbox"
  aria-checked={checked}
  aria-label={label ?? (checked ? 'Terminée' : 'À faire')}
  onclick={(e) => {
    e.stopPropagation();
    onclick();
  }}
>
  <span class="ring"></span>
  <span class="fill"></span>
  <svg viewBox="0 0 16 16" aria-hidden="true"><path d="M4.6 8.6 L7.2 11 L11.5 5.4" /></svg>
</button>

<style>
  .check {
    position: relative;
    width: 16px;
    height: 16px;
    padding: 0;
    border: none;
    background: none;
    flex-shrink: 0;
  }
  .check::before {
    content: '';
    position: absolute;
    inset: -4px;
  }
  .ring,
  .fill {
    position: absolute;
    inset: 0;
    border-radius: 50%;
  }
  .ring {
    border: 1.5px solid var(--ink-tertiary);
    transition: opacity var(--spring-micro), border-color var(--spring-micro);
  }
  .check:hover .ring {
    border-color: var(--ink-secondary);
  }
  .fill {
    background: var(--tint);
    transform: scale(0.4);
    opacity: 0;
    transition: transform var(--spring-micro), opacity var(--spring-micro);
  }
  svg {
    position: absolute;
    inset: 0;
    fill: none;
    stroke: var(--on-ink);
    stroke-width: 1.75;
    stroke-linecap: round;
    stroke-linejoin: round;
    stroke-dasharray: 12;
    stroke-dashoffset: 12;
    transition: stroke-dashoffset 260ms cubic-bezier(0.25, 1, 0.4, 1) 60ms;
  }
  .on .ring {
    opacity: 0;
  }
  .on .fill {
    transform: scale(1);
    opacity: 1;
  }
  .on svg {
    stroke-dashoffset: 0;
  }
</style>
