// Rendu des notes Obsidian : Markdown (GFM), LaTeX ($…$, $$…$$) via KaTeX, code HPC coloré,
// wikiliens [[note]], images incorporées ![[image.png]] et cases à cocher modifiables.
import { Marked, type Tokens } from 'marked';
import katex from 'katex';
import hljs from 'highlight.js/lib/core';
import c from 'highlight.js/lib/languages/c';
import cpp from 'highlight.js/lib/languages/cpp';
import fortran from 'highlight.js/lib/languages/fortran';
import python from 'highlight.js/lib/languages/python';
import bash from 'highlight.js/lib/languages/bash';
import julia from 'highlight.js/lib/languages/julia';
import makefile from 'highlight.js/lib/languages/makefile';
import cmake from 'highlight.js/lib/languages/cmake';
import x86asm from 'highlight.js/lib/languages/x86asm';
import json from 'highlight.js/lib/languages/json';
import yaml from 'highlight.js/lib/languages/yaml';

hljs.registerLanguage('c', c);
hljs.registerLanguage('cpp', cpp);
hljs.registerLanguage('fortran', fortran);
hljs.registerLanguage('python', python);
hljs.registerLanguage('bash', bash);
hljs.registerLanguage('julia', julia);
hljs.registerLanguage('makefile', makefile);
hljs.registerLanguage('cmake', cmake);
hljs.registerLanguage('x86asm', x86asm);
hljs.registerLanguage('json', json);
hljs.registerLanguage('yaml', yaml);
// Alias des langages courants en CHPS.
hljs.registerAliases(['cuda', 'cu', 'hip', 'opencl', 'cl', 'openmp', 'mpi', 'h', 'hpp', 'cc', 'cxx'], { languageName: 'cpp' });
hljs.registerAliases(['f90', 'f95', 'f03', 'f'], { languageName: 'fortran' });
hljs.registerAliases(['slurm', 'sbatch', 'sh', 'shell', 'zsh', 'console'], { languageName: 'bash' });
hljs.registerAliases(['py'], { languageName: 'python' });
hljs.registerAliases(['asm', 'nasm'], { languageName: 'x86asm' });

const escapeHtml = (text: string) =>
  text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

function tex(source: string, displayMode: boolean): string {
  try {
    return katex.renderToString(source, { displayMode, throwOnError: false, output: 'htmlAndMathml', strict: 'ignore' });
  } catch {
    return `<code>${escapeHtml(source)}</code>`;
  }
}

export interface RenderOptions {
  /** Chemin servi pour une image du Vault (relatif à la racine), ou null. */
  imageSrc: (vaultPath: string) => string | null;
  /** Dossier de la note (pour les images relatives). */
  noteFolder: string;
  attachmentsFolder: string;
  /** true si le wikilien pointe vers une note existante. */
  exists: (target: string) => boolean;
}

function joinPath(folder: string, relative: string): string {
  const parts = folder ? folder.split('/') : [];
  for (const piece of relative.split('/')) {
    if (piece === '..') parts.pop();
    else if (piece && piece !== '.') parts.push(piece);
  }
  return parts.join('/');
}

const IMAGE = /\.(png|jpe?g|gif|webp|svg|bmp|tiff?|heic)$/i;

export function renderMarkdown(source: string, options: RenderOptions): string {
  let taskIndex = 0;
  const marked = new Marked({ gfm: true, breaks: false });

  marked.use({
    extensions: [
      {
        name: 'mathBlock',
        level: 'block',
        start: (src: string) => src.indexOf('$$'),
        tokenizer(src: string) {
          const match = /^\$\$([\s\S]+?)\$\$[ \t]*(?:\n|$)/.exec(src);
          if (match) return { type: 'mathBlock', raw: match[0], text: match[1].trim() };
        },
        renderer: (token) => `<div class="math-block">${tex((token as unknown as { text: string }).text, true)}</div>`
      },
      {
        name: 'mathInline',
        level: 'inline',
        start: (src: string) => src.indexOf('$'),
        tokenizer(src: string) {
          const display = /^\$\$([^$]+?)\$\$/.exec(src);
          if (display) return { type: 'mathInline', raw: display[0], text: display[1].trim(), display: true };
          // `$` suivi d'un non-espace et fermé avant un non-chiffre : évite les montants (« 5 $ et 10 $ »).
          const inline = /^\$(?!\s)((?:\\\$|[^$\n])+?)(?<!\s)\$(?!\d)/.exec(src);
          if (inline) return { type: 'mathInline', raw: inline[0], text: inline[1], display: false };
        },
        renderer: (token) => {
          const t = token as unknown as { text: string; display: boolean };
          return tex(t.text, t.display);
        }
      },
      {
        name: 'wikilink',
        level: 'inline',
        start: (src: string) => {
          const index = src.search(/!?\[\[/);
          return index < 0 ? undefined : index;
        },
        tokenizer(src: string) {
          const match = /^(!?)\[\[([^\]|#^]+)(#[^\]|]*)?(?:\|([^\]]*))?\]\]/.exec(src);
          if (match) return { type: 'wikilink', raw: match[0], embed: match[1] === '!', target: match[2].trim(), label: match[4]?.trim() ?? '' };
        },
        renderer: (token) => {
          const t = token as unknown as { embed: boolean; target: string; label: string };
          if (t.embed && IMAGE.test(t.target)) {
            const candidates = t.target.includes('/') ? [t.target] : [joinPath(options.attachmentsFolder, t.target), joinPath(options.noteFolder, t.target), t.target];
            const src = options.imageSrc(candidates[0]);
            const fallbacks = candidates.slice(1).map((p) => options.imageSrc(p)).filter(Boolean).join('|');
            return src
              ? `<img src="${escapeHtml(src)}" data-fallbacks="${escapeHtml(fallbacks)}" alt="${escapeHtml(t.label || t.target)}" loading="lazy">`
              : '';
          }
          const missing = options.exists(t.target) ? '' : ' missing';
          return `<a class="wikilink${missing}" data-wikilink="${escapeHtml(t.target)}">${escapeHtml(t.label || t.target)}</a>`;
        }
      },
      {
        name: 'tag',
        level: 'inline',
        start: (src: string) => {
          const match = /(^|\s)#[\p{L}_]/u.exec(src);
          return match ? match.index + match[1].length : undefined;
        },
        tokenizer(src: string) {
          const match = /^#([\p{L}_][\p{L}\d_/-]*)/u.exec(src);
          if (match) return { type: 'tag', raw: match[0], text: match[1] };
        },
        renderer: (token) => `<span class="tag">#${escapeHtml((token as unknown as { text: string }).text)}</span>`
      }
    ],
    renderer: {
      code({ text, lang }: Tokens.Code) {
        const language = (lang ?? '').trim().split(/\s+/)[0].toLowerCase();
        if (language === 'math' || language === 'latex' || language === 'tex') return `<div class="math-block">${tex(text, true)}</div>`;
        const known = language && hljs.getLanguage(language);
        const body = known ? hljs.highlight(text, { language, ignoreIllegals: true }).value : escapeHtml(text);
        const label = language ? `<span class="code-lang">${escapeHtml(language)}</span>` : '';
        return `<pre class="code">${label}<code class="hljs">${body}</code></pre>`;
      },
      checkbox({ checked }: Tokens.Checkbox) {
        return `<input type="checkbox" data-task="${taskIndex++}"${checked ? ' checked' : ''}> `;
      },
      link({ href, title, tokens }: Tokens.Link) {
        const text = this.parser.parseInline(tokens);
        return `<a href="${escapeHtml(href)}" data-external="1"${title ? ` title="${escapeHtml(title)}"` : ''}>${text}</a>`;
      },
      image({ href, text }: Tokens.Image) {
        let src = href;
        if (!/^(https?:|data:)/i.test(href)) {
          const path = joinPath(options.noteFolder, decodeURI(href));
          src = options.imageSrc(path) ?? '';
        }
        return src ? `<img src="${escapeHtml(src)}" alt="${escapeHtml(text)}" loading="lazy">` : '';
      }
    }
  });

  const body = stripFrontmatter(source);
  return sanitize(marked.parse(body, { async: false }) as string);
}

export function stripFrontmatter(source: string): string {
  return source.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '');
}

/** Retire scripts, cadres et attributs d'événements que pourrait contenir du HTML brut dans une note. */
function sanitize(html: string): string {
  const doc = new DOMParser().parseFromString(`<body>${html}</body>`, 'text/html');
  doc.querySelectorAll('script, iframe, object, embed, style, link, meta, base, form').forEach((el) => el.remove());
  doc.querySelectorAll('*').forEach((el) => {
    for (const attr of [...el.attributes]) {
      const name = attr.name.toLowerCase();
      const value = attr.value.trim().toLowerCase();
      if (name.startsWith('on')) el.removeAttribute(attr.name);
      else if ((name === 'href' || name === 'src' || name === 'xlink:href') && value.startsWith('javascript:')) el.removeAttribute(attr.name);
    }
  });
  return doc.body.innerHTML;
}

/** Bascule la n-ième case à cocher du document (hors blocs de code), comme le rendu l'a numérotée. */
export function toggleTask(source: string, index: number): string {
  const lines = source.split('\n');
  let inFence = false;
  let count = 0;
  const offset = source.length - stripFrontmatter(source).length;
  let position = 0;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const start = position;
    position += line.length + 1;
    if (start < offset) continue;
    if (/^\s*(```|~~~)/.test(line)) inFence = !inFence;
    if (inFence) continue;
    const match = /^(\s*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\])/.exec(line);
    if (!match) continue;
    if (count++ === index) {
      lines[i] = match[1] + (match[2] === ' ' ? 'x' : ' ') + match[3] + line.slice(match[0].length);
      return lines.join('\n');
    }
  }
  return source;
}
