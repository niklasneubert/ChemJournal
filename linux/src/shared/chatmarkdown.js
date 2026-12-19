// Markdown-Renderer für den KI-Chat (Teilt dieselben Sicherheits- & Darstellungsregeln wie macOS 1.6.1):
// - Schützt LaTeX/mhchem-Formeln
// - Rendert lokale Bilder als sichere Data-URIs (vor Emphasis-Regeln -> Unterstriche bleiben heil)
// - Begrenzt lange Zeilen/JSON/Pfade via CSS overflow-wrap: anywhere
(function (g) {
  'use strict';
  const node = typeof module === 'object' && module.exports;

  const esc = s => String(s ?? '')
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

  function formatInline(s) {
    let out = esc(s);
    out = out.replace(/\[([^\]]+)\]\(((?:https?|mailto):[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>');
    out = out.replace(/\*\*(?=\S)(.+?)(?<=\S)\*\*/g, '<strong>$1</strong>');
    out = out.replace(/(?<![\w])__(?=\S)(.+?)(?<=\S)__(?![\w])/g, '<strong>$1</strong>');
    out = out.replace(/(?<![*\w])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?![*\w])/g, '<em>$1</em>');
    out = out.replace(/(?<![\w])_(?=[^\s_])(.+?)(?<=[^\s_])_(?![\w])/g, '<em>$1</em>');
    out = out.replace(/~~(?=\S)(.+?)(?<=\S)~~/g, '<del>$1</del>');
    return out;
  }

  function renderMarkdown(source, resolveMedia) {
    const math = [];
    const media = [];
    const MATH_OPEN = '\uE000', MATH_CLOSE = '\uE001';
    const MEDIA_OPEN = '\uE002', MEDIA_CLOSE = '\uE003';
    const stash = (arr, open, close, val) => { const tok = open + arr.length + close; arr.push(val); return tok; };

    let text = String(source ?? '').replace(/\r\n/g, '\n');
    // Schütze $$...$$, \[...\], \(...\), \ce{...}, $...$ außerhalb von Codeblöcken
    const lines = text.split('\n');
    let inFence = false, fence = '';
    for (let i = 0; i < lines.length; i++) {
      const trimmed = lines[i].trim();
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        const m = trimmed.slice(0, 3);
        if (!inFence) { inFence = true; fence = m; }
        else if (m === fence) { inFence = false; fence = ''; }
        continue;
      }
      if (inFence) continue;
      const parts = lines[i].split('`');
      for (let p = 0; p < parts.length; p += 2) {
        let seg = parts[p];
        if (typeof resolveMedia === 'function') {
          seg = seg.replace(/!\[([^\]]*)\]\((?:<([^>\n]+)>|([^)\n]+))\)/g, (full, alt, angle, plain) => {
            const target = (angle || plain || '').trim();
            const hit = resolveMedia(target);
            if (!hit || !hit.dataURI) return full;
            const eAlt = esc(alt);
            const ePath = esc(hit.path || target);
            const cap = alt ? `<figcaption>${eAlt}</figcaption>` : '';
            return stash(media, MEDIA_OPEN, MEDIA_CLOSE, `<figure class="chat-figure"><img class="chat-image" src="${hit.dataURI}" alt="${eAlt}" data-path="${ePath}" title="Zum Öffnen klicken">${cap}</figure>`);
          });
          seg = seg.replace(/\[([^\]]+)\]\((file:\/\/[^)\s]+)\)/g, (full, label, url) => {
            const hit = resolveMedia(url);
            if (!hit) return full;
            return stash(media, MEDIA_OPEN, MEDIA_CLOSE, `<a class="local-file" href="#" data-path="${esc(hit.path || url)}">${esc(label)}</a>`);
          });
        }
        seg = seg.replace(/\$\$[\s\S]*?\$\$|\\\[[\s\S]*?\\\]|\\\([\s\S]*?\\\)|\\ce\{[^{}]+\}|\$[^\s$][^$\n]*[^\s$]\$|\$[^\s$]\$/g,
          m => stash(math, MATH_OPEN, MATH_CLOSE, m));
        parts[p] = seg;
      }
      lines[i] = parts.join('`');
    }

    // Blöcke parsen
    let out = '', para = [], i = 0;
    const inline = line => {
      const segs = line.split('`');
      let res = '';
      for (let k = 0; k < segs.length; k++) {
        if (k % 2 === 1 && k < segs.length - 1) res += `<code>${esc(segs[k])}</code>`;
        else { if (k % 2 === 1) res += '`'; res += formatInline(segs[k]); }
      }
      return res;
    };
    const flush = () => { if (para.length) { out += `<p>${para.map(inline).join('<br>')}</p>`; para = []; } };
    while (i < lines.length) {
      const line = lines[i], trimmed = line.trim();
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        flush();
        const mk = trimmed.slice(0, 3);
        const code = [];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith(mk)) { code.push(lines[i]); i++; }
        i++;
        out += `<pre><code>${esc(code.join('\n'))}</code></pre>`;
        continue;
      }
      if (!trimmed) { flush(); i++; continue; }
      const hm = trimmed.match(/^(#{1,6})\s+(.+)$/);
      if (hm) { flush(); out += `<h${hm[1].length}>${inline(hm[2])}</h${hm[1].length}>`; i++; continue; }
      if (/^([-*_])(\s*\1){2,}$/.test(trimmed)) { flush(); out += '<hr>'; i++; continue; }
      if (trimmed.startsWith('>')) {
        flush();
        const q = [];
        while (i < lines.length && lines[i].trim().startsWith('>')) { q.push(lines[i].trim().slice(1).replace(/^ /, '')); i++; }
        out += `<blockquote>${q.map(inline).join('<br>')}</blockquote>`;
        continue;
      }
      if (/^\s*[-*+•]\s+/.test(line)) {
        flush();
        out += '<ul>';
        while (i < lines.length && /^\s*[-*+•]\s+/.test(lines[i])) {
          out += `<li>${inline(lines[i].replace(/^\s*[-*+•]\s+/, ''))}</li>`;
          i++;
        }
        out += '</ul>';
        continue;
      }
      if (/^\s*\d+[.)]\s+/.test(line)) {
        flush();
        out += '<ol>';
        while (i < lines.length && /^\s*\d+[.)]\s+/.test(lines[i])) {
          out += `<li>${inline(lines[i].replace(/^\s*\d+[.)]\s+/, ''))}</li>`;
          i++;
        }
        out += '</ol>';
        continue;
      }
      para.push(trimmed);
      i++;
    }
    flush();

    for (let k = math.length - 1; k >= 0; k--) out = out.replaceAll(MATH_OPEN + k + MATH_CLOSE, esc(math[k]));
    for (let k = media.length - 1; k >= 0; k--) out = out.replaceAll(MEDIA_OPEN + k + MEDIA_CLOSE, media[k]);
    return out;
  }

  /** Reine Tastenlogik für das Chat-Eingabefeld (`Shift+Enter` = Zeilenumbruch, `Enter`/`Ctrl+Enter` = Senden). */
  function resolveComposerKey({ key, shiftKey, altKey, ctrlKey, metaKey, isComposing }) {
    if (isComposing) return 'pass';
    if (key === 'Enter') {
      if (shiftKey || altKey) return 'newline';
      if ((!ctrlKey && !metaKey) || ctrlKey || metaKey) return 'send';
    }
    return 'pass';
  }

  const api = { ChatMarkdown: { render: renderMarkdown, esc, resolveComposerKey } };
  if (node) module.exports = api;
  else Object.assign((g.CJ = g.CJ || {}), api);
})(typeof globalThis !== 'undefined' ? globalThis : this);
