<script lang="ts">
  import { tintSoft, tintVar, type CourseTint } from '$lib/model';
  let { code, tint }: { code: string; tint: CourseTint | null } = $props();
</script>

<span class="code t-code-small" style:color={tintVar(tint)} style:background={tintSoft(tint)}>{code}</span>

<style>
  .code {
    display: inline-flex;
    align-items: center;
    height: 20px;
    padding: 0 6px;
    border-radius: var(--radius-badge);
    font-weight: 600;
    white-space: nowrap;
    flex-shrink: 0;
  }
</style>
