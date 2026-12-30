// Runs in the isolated agent world ("zerosoft-agent"): page scripts can't see
// or change it, and nothing is written to the page. Reader view input: the
// page's *visible* blocks (paragraphs, headings, list items, code, images)
// and the chain of elements each sits in. Text a human can't see on the page
// (display:none, transparent, tiny, same color as the background, off-screen,
// clipped or covered) goes through visible.js, the agent snapshot's filter,
// and never reaches Reader. BrowserCore/Reader.swift picks the article.
(() => {
  const MAX_NODES = 40000, BUDGET_MS = 3000, MAX_BLOCKS = 4000, MAX_CHARS = 400000, MAX_DEPTH = 300;
  /*@zs-visible@*/

  const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'svg', 'SVG', 'IFRAME', 'CANVAS', 'BUTTON', 'SELECT',
                        'INPUT', 'TEXTAREA', 'OBJECT', 'EMBED', 'VIDEO', 'AUDIO', 'MAP', 'DIALOG', 'SOURCE', 'HEAD', 'LINK', 'META']);
  // Elements that start a new block (a <div> holding one of these isn't a paragraph).
  const BLOCKISH = new Set(['P', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'PRE', 'LI', 'DT', 'DD', 'FIGCAPTION', 'BLOCKQUOTE',
                            'TD', 'TH', 'DIV', 'SECTION', 'ARTICLE', 'MAIN', 'ASIDE', 'NAV', 'HEADER', 'FOOTER', 'UL', 'OL',
                            'DL', 'TABLE', 'TBODY', 'THEAD', 'TFOOT', 'TR', 'FIGURE', 'FORM', 'HR', 'DETAILS', 'ADDRESS',
                            'PICTURE', 'CENTER', 'FIELDSET', 'MENU', 'HGROUP']);
  const KIND = { H1: 'h1', H2: 'h2', H3: 'h3', H4: 'h4', H5: 'h5', H6: 'h6', PRE: 'pre', LI: 'li', DT: 'dt', DD: 'dd',
                 FIGCAPTION: 'cap', TD: 'td', TH: 'td' };
  const kindOf = (tag) => KIND[tag] || 'p';
  const MAX_URL = 2048;
  // Slices can split a surrogate pair; a lone half would make the JSON unreadable.
  const wf = (s) => (typeof s.toWellFormed === 'function' ? s.toWellFormed() : s.replace(/[\uD800-\uDFFF]/g, '\uFFFD'));

  const nodes = [], ids = new Map();
  const idOf = (start) => {
    const chain = [];
    let e = start;
    while (e && !ids.has(e) && e !== document.documentElement) { chain.push(e); e = e.parentElement; }
    let p = (e && ids.has(e)) ? ids.get(e) : -1;
    for (let i = chain.length - 1; i >= 0; i--) {
      const el = chain[i];
      const cls = (typeof el.className === 'string' ? el.className : '') + ' ' + (el.id || '');
      const n = { p, t: wf(el.tagName.toLowerCase().slice(0, 40)), c: wf(cls.toLowerCase().trim().slice(0, 160)) };
      const role = el.getAttribute('role');
      if (role) n.r = wf(role.toLowerCase().slice(0, 40));
      chars += 40;
      p = nodes.length;
      nodes.push(n);
      ids.set(el, p);
    }
    return p;
  };

  const blocks = [];
  let chars = 0;
  // Where the first text was lost (a block index): Reader says it may not
  // show everything only when the article runs up to that point.
  let stop = -1;
  const cut = () => { truncated = true; if (stop < 0) stop = blocks.length; };
  const full = () => exhausted() || blocks.length >= MAX_BLOCKS || chars >= MAX_CHARS;
  const web = (u) => {
    try {
      const x = new URL(u, document.baseURI);
      return /^https?:$/.test(x.protocol) && x.href.length <= MAX_URL ? wf(x.href) : null;
    } catch (e) { return null; }
  };
  const linkOf = (el) => { const a = el && el.closest('a[href]'); return a ? web(a.getAttribute('href')) : null; };

  // An image as big on the page as it is in Reader: its rendered box (not
  // its file's size), on the page and not clipped away by its ancestors.
  const image = (img) => {
    if (full()) { cut(); return; }
    if (elHidden(img) || opacityOf(img) < 0.1 || cs(img).visibility !== 'visible') return;
    const r = img.getBoundingClientRect();
    if (r.right + scrollX < 0 || r.bottom + scrollY < 0) return;
    let w = r.width, h = r.height;
    const clip = clipOf(img);
    if (clip) {
      w = Math.min(r.right + scrollX, clip.r) - Math.max(r.left + scrollX, clip.l);
      h = Math.min(r.bottom + scrollY, clip.b) - Math.max(r.top + scrollY, clip.t);
    }
    if (w < 100 || h < 60) return;
    let src = img.currentSrc || img.src;
    // Lazy images show a data: placeholder until scrolled to.
    if (!src || src.startsWith('data:')) src = img.getAttribute('data-src') || img.getAttribute('data-original') || src;
    src = web(src);
    if (!src) return;
    const alt = wf((img.getAttribute('alt') || '').slice(0, 300));
    chars += src.length + alt.length;
    blocks.push({ k: 'img', n: idOf(img), src, alt, w, h });
  };

  // One block from `list` (child nodes of `owner`): its visible text in runs
  // (a run per link), then the images inside it.
  // `cell`: a whole <td>/<th> (no block inside). Sent even with no text, so
  // the values after it stay under their headers, with its colspan. A cell
  // hidden on the page never gets here (its row comes up short instead).
  const emit = (owner, list, kind, cell) => {
    const pre = kind === 'pre';
    const runs = [], imgs = [];
    const push = (t, h) => {
      if (!t) return;
      if (chars + t.length > MAX_CHARS) cut();
      if (chars >= MAX_CHARS) return;
      t = wf(t.slice(0, MAX_CHARS - chars));
      if (h) chars += h.length;
      const last = runs[runs.length - 1];
      if (last && last.h === h) last.t += t; else runs.push(h ? { t, h } : { t });
      chars += t.length;
    };
    const visit = (root) => {
      if (root.nodeType === 3) {
        const raw = root.nodeValue;
        if (!raw || !raw.trim()) { if (raw && runs.length) push(pre ? raw : ' ', linkOf(root.parentElement)); return; }
        if (textHidden(root)) { hidden++; return; }
        push(pre ? raw : raw.replace(/\s+/g, ' '), linkOf(root.parentElement));
        return;
      }
      if (root.nodeType !== 1) return;
      const w = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
        acceptNode: (n) => {
          if (n.nodeType === 1) return (SKIP.has(n.tagName) || elHidden(n)) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
          return NodeFilter.FILTER_ACCEPT;
        }
      });
      // The root itself first.
      if (SKIP.has(root.tagName) || elHidden(root)) return;
      if (root.tagName === 'IMG') { imgs.push(root); return; }
      if (root.tagName === 'BR') { push('\n', null); return; }
      while (w.nextNode()) {
        if (exhausted()) return;
        const n = w.currentNode;
        if (n.nodeType === 1) {
          if (n.tagName === 'IMG') imgs.push(n);
          else if (n.tagName === 'BR') push('\n', null);
          continue;
        }
        visited++;
        const raw = n.nodeValue;
        if (!raw) continue;
        if (!raw.trim()) { if (runs.length) push(pre ? raw : ' ', linkOf(n.parentElement)); continue; }
        if (textHidden(n)) { hidden++; continue; }
        push(pre ? raw : raw.replace(/\s+/g, ' '), linkOf(n.parentElement));
      }
    };
    for (const c of list) { if (full()) { cut(); break; } visit(c); }
    const hasText = runs.some((r) => r.t.trim());
    if (hasText || (cell && !full())) {
      const b = { k: kind, n: idOf(owner), r: hasText ? runs : [] };
      // Every block of a cell carries its spans, also a cell split around a
      // block child. rowspan="0" (to the end of the group) is sent too.
      if (owner.tagName === 'TD' || owner.tagName === 'TH') {
        const s = owner.colSpan, rs = owner.rowSpan;
        if (s !== 1) b.s = Math.min(s, 1000);
        if (rs !== 1) b.rs = Math.min(rs, 1000);
      }
      blocks.push(b);
    }
    for (const i of imgs) { if (full()) break; image(i); }
  };

  const walk = (e, depth) => {
    const tag = e.tagName;
    if (SKIP.has(tag)) return; // a trailing <script> isn't text lost
    // Out of room: Reader may show only the start.
    if (full()) { cut(); return; }
    if (depth > MAX_DEPTH) { cut(); return; }
    if (elHidden(e)) { if (e.textContent.trim()) hidden++; return; }
    if (tag === 'IMG') { image(e); return; }
    if (tag === 'BR' || tag === 'HR') return;
    if (tag === 'PRE') { emit(e, e.childNodes, 'pre'); return; }
    const kids = Array.from(e.childNodes);
    if (!kids.some((c) => c.nodeType === 1 && BLOCKISH.has(c.tagName))) { emit(e, kids, kindOf(tag), tag === 'TD' || tag === 'TH'); return; }
    // Mixed content: inline runs between block children are blocks of their own.
    let pending = [];
    const flush = () => { if (pending.length) emit(e, pending, kindOf(tag)); pending = []; };
    for (const c of kids) {
      if (c.nodeType === 1 && BLOCKISH.has(c.tagName)) { flush(); walk(c, depth + 1); }
      else if (c.nodeType === 1 || c.nodeType === 3) pending.push(c);
    }
    flush();
  };
  if (document.body) walk(document.body, 0);
  // Out of time or nodes (visible.js): text was lost after the last block.
  if (truncated && stop < 0) stop = blocks.length;

  // No <meta> author or site name: the user never saw them on the page, so
  // they can't speak in Reader's header (the byline comes from the text).
  const attr = (v, n) => (v ? wf(String(v).slice(0, n)) : null);
  return JSON.stringify({
    url: wf(location.href.slice(0, MAX_URL)), title: wf(document.title.slice(0, 500)),
    lang: attr(document.documentElement.lang, 40), dir: attr(document.documentElement.dir, 10),
    nodes, blocks, hiddenTextDropped: hidden, truncated, stop: truncated ? stop : null
  });
})();
