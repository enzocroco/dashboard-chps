<script lang="ts">
  // Aperçu rapide (équivalent de QuickLook) : PDF via pdf.js, images en natif. Espace ou Échap ferme.
  import * as pdfjs from 'pdfjs-dist';
  import workerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';
  import X from '@lucide/svelte/icons/x';
  import ZoomIn from '@lucide/svelte/icons/zoom-in';
  import ZoomOut from '@lucide/svelte/icons/zoom-out';
  import ExternalLink from '@lucide/svelte/icons/external-link';
  import FolderOpen from '@lucide/svelte/icons/folder-open';
  import Sheet from '$lib/components/ui/Sheet.svelte';
  import CourseCode from '$lib/components/ui/CourseCode.svelte';
  import { bytes } from '$lib/dates';
  import { errorMessage } from '$lib/api';
  import { courseById, db } from '$lib/stores/db.svelte';
  import { library } from '$lib/stores/library.svelte';
  import { router } from '$lib/stores/router.svelte';

  pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;

  let { fileId }: { fileId: string } = $props();
  const file = db.files.find((f) => f.id === fileId) ?? null;
  const course = courseById(file?.courseId);

  let src: string | null = $state(null);
  let error: string | null = $state(null);
  let pageCount = $state(0);
  let zoom = $state(1);
  let pages: HTMLDivElement | undefined = $state();
  let documentProxy: pdfjs.PDFDocumentProxy | null = null;
  const close = () => (router.preview = null);

  $effect(() => {
    if (!file) return;
    let cancelled = false;
    let task: pdfjs.PDFDocumentLoadingTask | null = null;
    (async () => {
      try {
        src = await library.src(file);
        if (file.kind !== 'pdf') return;
        task = pdfjs.getDocument({ url: src });
        const pdf = await task.promise;
        if (cancelled) return;
        documentProxy = pdf;
        pageCount = pdf.numPages;
        if (file.pageCount !== pdf.numPages) file.pageCount = pdf.numPages;
      } catch (e) {
        error = errorMessage(e);
      }
    })();
    return () => {
      cancelled = true;
      void task?.destroy();
      documentProxy = null;
    };
  });

  /** Rendu paresseux : une page n'est dessinée qu'à l'approche de la zone visible, et redessinée au zoom. */
  function page(node: HTMLCanvasElement, params: { number: number; zoom: number }) {
    let { number } = params;
    let rendered = -1;
    let task: pdfjs.RenderTask | null = null;
    const render = async () => {
      if (!documentProxy || rendered === zoom) return;
      const target = zoom;
      rendered = target;
      const pdfPage = await documentProxy.getPage(number);
      const ratio = window.devicePixelRatio || 1;
      const width = Math.min((pages?.clientWidth ?? 800) - 48, 1100) * target;
      const base = pdfPage.getViewport({ scale: 1 });
      const viewport = pdfPage.getViewport({ scale: (width / base.width) * ratio });
      node.width = viewport.width;
      node.height = viewport.height;
      node.style.width = `${viewport.width / ratio}px`;
      node.style.height = `${viewport.height / ratio}px`;
      task?.cancel();
      task = pdfPage.render({ canvas: node, viewport });
      await task.promise.catch(() => (rendered = -1));
    };
    const observer = new IntersectionObserver((entries) => entries[0].isIntersecting && void render(), { root: pages, rootMargin: '800px 0px' });
    observer.observe(node);
    return {
      update(next: { number: number; zoom: number }) {
        number = next.number;
        rendered = -1;
        observer.unobserve(node);
        observer.observe(node);
      },
      destroy() {
        observer.disconnect();
        task?.cancel();
      }
    };
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key === ' ' && !(event.target as HTMLElement).closest('input, textarea')) {
      event.preventDefault();
      close();
    } else if ((event.ctrlKey || event.metaKey) && (event.key === '+' || event.key === '=')) {
      event.preventDefault();
      zoom = Math.min(zoom + 0.25, 3);
    } else if ((event.ctrlKey || event.metaKey) && event.key === '-') {
      event.preventDefault();
      zoom = Math.max(zoom - 0.25, 0.5);
    }
  }
</script>

<svelte:window {onkeydown} />

<Sheet label={file?.fileName ?? 'Aperçu'} width={1040} onclose={close}>
  <div class="sheet-head">
    {#if course}<CourseCode code={course.code} tint={course.tint} />{/if}
    <div class="heading">
      <h2 class="t-card-title truncate">{file?.fileName ?? 'Fichier introuvable'}</h2>
      {#if file}
        <span class="t-caption ink-3 num">
          {file.category} · {bytes(file.byteSize)}{pageCount ? ` · ${pageCount} page${pageCount > 1 ? 's' : ''}` : ''}
        </span>
      {/if}
    </div>
    {#if file?.kind === 'pdf'}
      <button class="icon-btn" title="Zoom arrière" aria-label="Zoom arrière" onclick={() => (zoom = Math.max(zoom - 0.25, 0.5))}><ZoomOut size={15} /></button>
      <span class="t-caption num ink-2 zoom">{Math.round(zoom * 100)} %</span>
      <button class="icon-btn" title="Zoom avant" aria-label="Zoom avant" onclick={() => (zoom = Math.min(zoom + 0.25, 3))}><ZoomIn size={15} /></button>
    {/if}
    {#if file}
      <button class="btn secondary small" onclick={() => library.reveal(file)}><FolderOpen size={13} /> Afficher</button>
      <button class="btn secondary small" onclick={() => library.openExternally(file)}><ExternalLink size={13} /> Ouvrir</button>
    {/if}
    <button class="icon-btn" title="Fermer (Espace)" aria-label="Fermer" onclick={close}><X size={15} /></button>
  </div>
  <div class="viewer" bind:this={pages}>
    {#if !file}
      <p class="t-body ink-2">Ce fichier n'existe plus dans la bibliothèque.</p>
    {:else if error}
      <p class="t-body accent">Aperçu impossible : {error}</p>
    {:else if file.kind === 'image' && src}
      <img {src} alt={file.fileName} />
    {:else if file.kind === 'pdf' && pageCount}
      {#each Array.from({ length: pageCount }, (_, i) => i + 1) as number (number)}
        <canvas use:page={{ number, zoom }} aria-label="Page {number}"></canvas>
      {/each}
    {:else}
      <p class="t-body ink-3">Chargement…</p>
    {/if}
  </div>
</Sheet>

<style>
  .heading {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  .zoom {
    min-width: 44px;
    text-align: center;
  }
  .viewer {
    height: min(78vh, 900px);
    overflow: auto;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--space-md);
    padding: var(--space-xl);
    background: var(--surface-sunken);
    border-top: 0.5px solid var(--hairline);
  }
  canvas {
    background: #fff;
    border-radius: 4px;
    box-shadow: 0 1px 4px rgb(0 0 0 / 0.12);
    flex-shrink: 0;
  }
  img {
    max-width: 100%;
    max-height: 100%;
    object-fit: contain;
    border-radius: var(--radius-row);
  }
</style>
