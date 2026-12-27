// Find in page. Runs in an isolated WKContentWorld ("zerosoft-find"): page
// scripts cannot see these functions, the query, the ranges or the handler.
// Nothing here writes to the page: no selection change, no DOM/CSS change, no
// highlight registry entry, no focus. Highlights are drawn by the browser in
// a native overlay from the rectangles posted to the "zsFind" handler, which
// exists in this world only. The one visible effect is scrolling a match into
// view when it is off screen (every browser's find does that).
//
// Hidden text (display:none, visibility:hidden, opacity:0, hidden=until-found,
// <script>, <style>, <template>...) is never matched, so find never reveals
// it and never fires `beforematch`.
(() => {
  if (globalThis.zsFind) return true;
  const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'TEXTAREA', 'SELECT', 'OPTION', 'IFRAME', 'OBJECT', 'HEAD', 'TITLE']);
  const MAX_MATCHES = 1000;
  const MAX_TEXT = 2000000; // UTF-16 units of page text indexed at most
  const SEP = '\u0001';     // between blocks: never part of a match

  let ranges = [];
  let clipsOf = []; // per range: its clipping ancestors
  let current = -1;
  let generation = 0;
  let pending = false;
  let timer = 0;
  let listening = false;
  // The folded page text is kept between keystrokes and rebuilt only after
  // the DOM changed (observer in this world; the page can't see it).
  let index = null;
  let observer = null;

  // Units dropped from both the page text and the query: combining
  // diacritics (so decomposed "ne\u0301e" matches "née"), soft hyphen and
  // zero-width characters (news sites put them inside words).
  function dropped(code) {
    return (code >= 0x0300 && code <= 0x036F) || code === 0x00AD || code === 0x200B || code === 0x200C || code === 0x200D || code === 0xFEFF;
  }
  // Case and accent folding with one output unit per input unit, so folded
  // offsets map straight back to the text node. Only Latin/Greek/Cyrillic
  // accents are removed (base + U+0300–036F); Hangul, Indic and Thai
  // characters are kept as they are.
  function foldChar(c) {
    if (c === ' ' || c === '\n' || c === '\t' || c === '\r' || c === '\u00a0' || c === '\f') return ' ';
    let l = c.toLowerCase();
    if (l.length !== 1) l = c;
    if (l.charCodeAt(0) < 0x80) return l;
    const d = l.normalize('NFD');
    if (d.length > 1 && d.charCodeAt(0) < 0xD800) {
      for (let i = 1; i < d.length; i++) {
        const k = d.charCodeAt(i);
        if (k < 0x0300 || k > 0x036F) return l;
      }
      // Lowercase again: Turkish İ lowercases to two units, so it reaches
      // here as 'İ' → 'I' + U+0307 and must still fold to 'i'.
      const base = d[0].toLowerCase();
      return base.length === 1 ? base : d[0];
    }
    return l;
  }
  function foldQuery(q) {
    let out = '';
    for (let i = 0; i < q.length; i++) {
      const c = q[i];
      if (dropped(q.charCodeAt(i))) continue;
      const f = foldChar(c);
      if (f === ' ' && out.endsWith(' ')) continue;
      out += f;
    }
    return out;
  }

  const visCache = new Map();
  const chainCache = new Map();
  // hidden=until-found lays out as content-visibility:hidden, which
  // checkVisibility doesn't cover in every WebKit: checked up the chain.
  function hiddenChain(el) {
    if (!el) return false;
    if (chainCache.has(el)) return chainCache.get(el);
    const parent = el.parentElement || (el.parentNode && el.parentNode.host) || null;
    const v = el.hasAttribute('hidden') || getComputedStyle(el).contentVisibility === 'hidden' || hiddenChain(parent);
    chainCache.set(el, v);
    return v;
  }
  function visible(el) {
    if (visCache.has(el)) return visCache.get(el);
    let ok;
    if (typeof el.checkVisibility === 'function') {
      ok = el.checkVisibility({ visibilityProperty: true, opacityProperty: true });
    } else {
      const s = getComputedStyle(el);
      ok = s.display !== 'none' && s.visibility !== 'hidden' && s.visibility !== 'collapse' && parseFloat(s.opacity) !== 0;
    }
    ok = ok && !hiddenChain(el);
    visCache.set(el, ok);
    return ok;
  }
  // Nearest ancestor that starts a new line or box: text on either side of
  // it never forms one match. inline-block counts (adjacent buttons).
  const blockCache = new Map();
  function block(el) {
    for (let e = el; e; e = e.parentElement || (e.parentNode && e.parentNode.host) || null) {
      if (blockCache.has(e)) return blockCache.get(e);
      const d = getComputedStyle(e).display;
      if (d !== 'inline' && d !== 'contents') { blockCache.set(e, e); return e; }
    }
    return document.documentElement;
  }
  function clearCaches() { visCache.clear(); chainCache.clear(); blockCache.clear(); }

  // Visible text nodes in document order, entering open shadow roots.
  // `br` marks a line break before the next text node.
  function collect(root, out) {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
      acceptNode(n) {
        if (n.nodeType === 1) {
          if (SKIP.has(n.tagName) || n.matches('svg title, svg desc')) return NodeFilter.FILTER_REJECT;
          return NodeFilter.FILTER_ACCEPT;
        }
        const p = n.parentElement;
        if (!p || !n.nodeValue) return NodeFilter.FILTER_SKIP;
        return visible(p) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP;
      }
    });
    for (let n = walker.nextNode(); n && out.total < MAX_TEXT; n = walker.nextNode()) {
      if (n.nodeType === 1) {
        if (n.tagName === 'BR') out.items.push(null);
        if (n.shadowRoot) { out.roots.push(n.shadowRoot); collect(n.shadowRoot, out); }
        continue;
      }
      out.items.push(n);
      out.total += n.nodeValue.length + 1;
    }
  }

  function build() {
    clearCaches();
    const out = { items: [], total: 0, roots: [] };
    collect(document.body, out);
    const truncated = out.total >= MAX_TEXT;
    const size = Math.min(out.total + out.items.length, MAX_TEXT + 2);
    const nodes = [], nodeOf = new Int32Array(size), offOf = new Int32Array(size);
    const parts = [];
    let len = 0, last = '', lastBlock = null, pendingBreak = false;
    for (const n of out.items) {
      if (len >= size - 1) break;
      if (n === null) { pendingBreak = true; continue; }
      const b = block(n.parentElement);
      if (lastBlock !== null && b !== lastBlock) { parts.push(SEP); nodeOf[len] = -1; len++; last = SEP; }
      else if (pendingBreak && last !== ' ') { parts.push(' '); nodeOf[len] = -1; len++; last = ' '; }
      pendingBreak = false;
      lastBlock = b;
      const k = nodes.push(n) - 1;
      const v = n.nodeValue;
      for (let i = 0; i < v.length && len < size - 1; i++) {
        if (dropped(v.charCodeAt(i))) continue;
        const f = foldChar(v[i]);
        if (f === ' ' && (last === ' ' || last === SEP)) continue; // collapse runs of whitespace
        parts.push(f); nodeOf[len] = k; offOf[len] = i; len++; last = f;
      }
    }
    return { text: parts.join(''), nodes, nodeOf, offOf, truncated, roots: out.roots };
  }

  // A match boundary that is a synthetic space (line break) maps to the
  // nearest real character inside the match.
  function boundary(ix, at, end, forward) {
    let p = at;
    while (ix.nodeOf[p] < 0 && p !== end) p += forward ? 1 : -1;
    return ix.nodeOf[p] < 0 ? -1 : p;
  }

  // Ancestors that clip their content (overflow other than visible): a match
  // scrolled out of sight inside one must not be highlighted over whatever
  // is drawn there instead.
  const clipCache = new Map();
  function clippers(el) {
    if (!el) return [];
    if (clipCache.has(el)) return clipCache.get(el);
    const parent = el.parentElement || (el.parentNode && el.parentNode.host) || null;
    let list = clippers(parent);
    if (el !== document.body && el !== document.documentElement) {
      const s = getComputedStyle(el);
      // overflow doesn't apply to inline or display:contents boxes (their
      // client size is 0, which would hide every match inside them).
      if ((s.overflowX !== 'visible' || s.overflowY !== 'visible') && s.display !== 'inline' && s.display !== 'contents') {
        list = list.concat([el]);
      }
    }
    clipCache.set(el, list);
    return list;
  }

  function visibleNow(el) {
    visCache.delete(el);
    for (let e = el; e; e = e.parentElement || (e.parentNode && e.parentNode.host) || null) chainCache.delete(e);
    return !!el && visible(el);
  }

  // Visible area of a match in document coordinates, after its clipping
  // ancestors: screen-reader-only text (1px clip boxes) and text pushed off
  // the page (left:-9999px) can't be seen, so it isn't a match.
  // Boxes you can scroll (auto/scroll/overlay) don't count here: a match
  // scrolled out of sight inside one is still reachable.
  function onPage(r, clips) {
    const box = clipBox(clips.filter(el => {
      const s = getComputedStyle(el);
      return !/(auto|scroll|overlay)/.test(s.overflowX + s.overflowY);
    }));
    let area = 0;
    for (const c of r.getClientRects()) {
      const left = Math.max(c.left, box.L), top = Math.max(c.top, box.T);
      const w = Math.min(c.right, box.R) - left, h = Math.min(c.bottom, box.B) - top;
      if (w <= 0 || h <= 0) continue;
      if (left + w + scrollX <= 0 || top + h + scrollY <= 0) continue; // before the page's start
      area += w * h;
    }
    return area >= 4;
  }
  function clipBox(clips) {
    let L = -Infinity, T = -Infinity, R = Infinity, B = Infinity;
    for (const el of clips) {
      const b = el.getBoundingClientRect();
      const l = b.left + el.clientLeft, t = b.top + el.clientTop;
      L = Math.max(L, l); T = Math.max(T, t);
      R = Math.min(R, l + el.clientWidth); B = Math.min(B, t + el.clientHeight);
    }
    return { L, T, R, B };
  }

  function search(query, gen) {
    generation = gen;
    ranges = []; clipsOf = []; current = -1;
    clipCache.clear();
    const q = foldQuery(String(query).slice(0, 256));
    if (!q.trim() || !document.body) { stop(); return { count: 0, capped: false }; }
    if (!index) index = build();
    const ix = index;
    let capped = ix.truncated;
    for (let at = ix.text.indexOf(q); at !== -1; at = ix.text.indexOf(q, at + q.length)) {
      if (ranges.length >= MAX_MATCHES) { capped = true; break; }
      const s = boundary(ix, at, at + q.length - 1, true), e = boundary(ix, at + q.length - 1, at, false);
      if (s < 0 || e < 0) continue;
      const r = document.createRange();
      try {
        r.setStart(ix.nodes[ix.nodeOf[s]], ix.offOf[s]);
        r.setEnd(ix.nodes[ix.nodeOf[e]], ix.offOf[e] + 1);
      } catch (err) { continue; }
      // Visibility can change without a DOM mutation (a CSS animation to
      // opacity 0, a hover menu, a media query): check it again, uncached,
      // for the elements this match actually touches.
      if (!visibleNow(r.startContainer.parentElement) || !visibleNow(r.endContainer.parentElement)) continue;
      const clips = clippers(r.startContainer.parentElement);
      if (!onPage(r, clips)) continue;
      ranges.push(r);
      clipsOf.push(clips);
    }
    if (ranges.length) current = 0;
    listen(true);
    watchRoots(ix.roots);
    return { count: ranges.length, capped };
  }

  // Rects in visual-viewport pixels times the pinch scale; Swift scales them
  // by viewWidth / innerWidth (page zoom). innerWidth includes the
  // scrollbar like the web view's bounds, so a page's scrollbar styling
  // can't shift the highlights.
  function rectsOf(r, clips, out, vv) {
    // Visible area: the intersection of every clipping ancestor's inner box.
    const { L, T, R, B } = clipBox(clips);
    for (const c of r.getClientRects()) {
      const left = Math.max(c.left, L), top = Math.max(c.top, T);
      const w = Math.min(c.right, R) - left, h = Math.min(c.bottom, B) - top;
      if (w <= 0 || h <= 0) continue;
      const x = left - vv.offsetLeft, y = top - vv.offsetTop;
      if (x + w < 0 || y + h < 0 || x > vv.width || y > vv.height) continue;
      out.push([x * vv.scale, y * vv.scale, w * vv.scale, h * vv.scale]);
    }
  }
  function post(cur, others) {
    const h = globalThis.webkit && webkit.messageHandlers && webkit.messageHandlers.zsFind;
    if (h) h.postMessage({ current: cur, others, viewportWidth: innerWidth, generation });
  }
  function report() {
    pending = false;
    const vv = window.visualViewport || { offsetLeft: 0, offsetTop: 0, width: innerWidth, height: innerHeight, scale: 1 };
    const cur = [], others = [];
    ranges.forEach((r, i) => rectsOf(r, clipsOf[i] || [], i === current ? cur : others, vv));
    post(cur, others);
  }
  function schedule() {
    if (pending) return;
    pending = true;
    requestAnimationFrame(report);
  }
  function dirty() { index = null; }
  function resized() { index = null; schedule(); } // media queries can show or hide text
  const OBSERVE = { subtree: true, childList: true, characterData: true, attributes: true };
  // A MutationObserver on the document doesn't see inside shadow roots:
  // each indexed root is observed too.
  function watchRoots(roots) {
    if (!observer) return;
    for (const root of roots || []) observer.observe(root, OBSERVE);
  }
  function listen(on) {
    if (on === listening) return;
    listening = on;
    const opts = { capture: true, passive: true };
    if (on) {
      document.addEventListener('scroll', schedule, opts);
      window.addEventListener('resize', resized, opts);
      window.addEventListener('pagehide', stop, opts); // back/forward cache: no stale reports on return
      timer = setInterval(schedule, 500); // layout changes (late images, fonts)
      observer = new MutationObserver(dirty);
      observer.observe(document, OBSERVE);
    } else {
      document.removeEventListener('scroll', schedule, opts);
      window.removeEventListener('resize', resized, opts);
      window.removeEventListener('pagehide', stop, opts);
      clearInterval(timer);
      if (observer) observer.disconnect();
      observer = null;
    }
  }

  function scrollableAncestors(node) {
    // Up to the document's own scroller (window.scrollBy handles that one).
    // A <body> that scrolls itself (html{overflow:hidden}) is an ordinary
    // box here. Steps out of shadow roots to their host.
    const list = [];
    const root = document.scrollingElement || document.documentElement;
    for (let e = node.parentElement || (node.parentNode && node.parentNode.host) || null;
         e && e !== root && e !== document.documentElement;
         e = e.parentElement || (e.parentNode && e.parentNode.host) || null) {
      const s = getComputedStyle(e);
      if (/(auto|scroll|overlay)/.test(s.overflowY + s.overflowX) &&
          (e.scrollHeight > e.clientHeight || e.scrollWidth > e.clientWidth)) list.push(e);
    }
    return list; // innermost first
  }

  // Makes match i current; scrolls only if it isn't fully on screen.
  function show(i) {
    if (!ranges.length) { report(); return false; }
    current = ((i % ranges.length) + ranges.length) % ranges.length;
    const r = ranges[current];
    // Inner scroll boxes first, innermost out, then the window: each one
    // centers the match within itself if it's outside.
    for (const box of scrollableAncestors(r.startContainer)) {
      const b = r.getBoundingClientRect(), c = box.getBoundingClientRect();
      const top = c.top + box.clientTop, left = c.left + box.clientLeft;
      if (b.top < top || b.bottom > top + box.clientHeight) box.scrollTop += b.top - top - (box.clientHeight - b.height) / 2;
      if (b.left < left || b.right > left + box.clientWidth) box.scrollLeft += b.left - left - (box.clientWidth - b.width) / 2;
    }
    const a = r.getBoundingClientRect();
    if (a.top < 0 || a.bottom > innerHeight || a.left < 0 || a.right > innerWidth) {
      const dy = (a.top < 0 || a.bottom > innerHeight) ? a.top - (innerHeight - a.height) / 2 : 0;
      const dx = (a.left < 0 || a.right > innerWidth) ? a.left - (innerWidth - a.width) / 2 : 0;
      window.scrollBy(dx, dy);
    }
    report();
    return true;
  }

  function stop() {
    listen(false);
    ranges = []; clipsOf = []; current = -1; index = null;
    clearCaches(); clipCache.clear();
    post([], []);
  }

  globalThis.zsFind = { search, show, stop, report };
  return true;
})();
