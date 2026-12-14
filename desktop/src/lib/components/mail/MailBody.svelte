<script lang="ts">
  // Corps HTML d'un message, rendu sans JavaScript (iframe sandbox sans `allow-scripts`).
  // Les images internes à Roundcube arrivent déjà intégrées (data:) depuis Rust ; une politique CSP bloque
  // tout contenu distant tant que l'utilisateur ne l'a pas autorisé. Les liens s'ouvrent dans le navigateur,
  // les `mailto:` dans la rédaction.
  import { openUrl } from '@tauri-apps/plugin-opener';

  let { html, allowRemote, onmailto }: { html: string; allowRemote: boolean; onmailto: (address: string) => void } = $props();
  let frame: HTMLIFrameElement | undefined = $state();

  const source = $derived.by(() => {
    const images = allowRemote ? 'data: https:' : 'data:';
    const policy = `default-src 'none'; img-src ${images}; style-src 'unsafe-inline'${allowRemote ? ' https:' : ''}; font-src data:${allowRemote ? ' https:' : ''}; media-src 'none'; frame-src 'none'; form-action 'none'`;
    return `<!doctype html><html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="${policy}">
<style>
html { color-scheme: light; }
body { margin: 0; padding: 24px; background: #FFFFFF; color: #241C16;
  font: 13px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", "Noto Sans", Ubuntu, sans-serif; overflow-wrap: anywhere; }
img { max-width: 100%; height: auto; }
table { max-width: 100%; }
a { color: #C4531F; cursor: pointer; }
blockquote { margin: 8px 0 8px 4px; padding: 0 0 0 12px; border-left: 2px solid #E4D9CB; color: #5C5048; }
pre, div.pre { white-space: pre-wrap; font: 12px/1.5 ui-monospace, "Cascadia Code", "JetBrains Mono", Consolas, monospace; margin: 0; }
#remote-objects-message, .voice { display: none !important; }
</style></head><body>${html}</body></html>`;
  });

  // Le document de l'iframe est de même origine (allow-same-origin) mais n'exécute aucun script :
  // c'est l'app qui intercepte les clics sur les liens.
  function onload() {
    const doc = frame?.contentDocument;
    if (!doc) return;
    doc.addEventListener('click', (event) => {
      const link = (event.target as Element | null)?.closest?.('a[href]') as HTMLAnchorElement | null;
      if (!link) return;
      event.preventDefault();
      const href = link.getAttribute('href') ?? '';
      if (/^mailto:/i.test(href)) {
        const address = href.slice(7).split('?')[0];
        let decoded = address;
        try {
          decoded = decodeURIComponent(address);
        } catch {
          // Adresse mal encodée : gardée telle quelle.
        }
        onmailto(decoded);
      } else if (/^https?:\/\//i.test(href)) {
        void openUrl(href);
      }
    });
  }
</script>

<iframe bind:this={frame} title="Contenu du message" sandbox="allow-same-origin" srcdoc={source} {onload}></iframe>

<style>
  iframe {
    display: block;
    width: 100%;
    height: 100%;
    border: none;
    background: #ffffff;
  }
</style>
