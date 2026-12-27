// Find in page. Runs in an isolated WKContentWorld ("zerosoft-find"): page
// scripts cannot see these functions, the query, or the ranges. Nothing here
// writes to the page: no selection change, no DOM/CSS change, no highlight
// registry entry, no focus. Highlights are drawn by the browser in a native
// overlay from the rectangles posted to the "zsFind" handler, which exists in
// this world only. The one visible effect is scrolling a match into view when
// it is off screen (every browser's find does that).
//
// Hidden text (display:none, visibility:hidden, opacity:0, hidden=until-found,
// <script>, <style>, <template>...) is never matched, so find never reveals
// it and never fires `beforematch`.
(() => {
  if (globalThis.zsFind) return true;
  const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'TEXTAREA', 'SELECT', 'OPTION', 'IFRAME', 'OBJECT', 'HEAD', 'TITLE']);
  const MAX_MATCHES = 1000;
  const MAX_TEXT = 4000000; // UTF-16 units scanned at most
  const SEP = '\u0001';     // between blocks: never part of a match

  let ranges = [];
  let current = -1;
  let pending = false;
  let timer = 0;
  let listening = false;

  // Case and accent folding that keeps one output unit per input unit, so
  // folded offsets map straight back to the text node.
  function foldChar(c) {
    if (c === ' ' || c === '\n' || c === '\t' || c === '\r' || c === '\u00a0' || c === '\f') return ' ';
    let l = c.toLowerCase();
    if (l.length !== 1) l = c;
    if (l.charCodeAt(0) < 0x80) return l;
    const d = l.normalize('NFD');
    return d.length > 0 && d.charCodeAt(0) < 0xD800 ? d[0] : l;
  }
  function foldQuery(q) {
    let out = '';
    for (const ch of q.normalize('NFC')) {
      if (ch.length !== 1) { out += ch; continue; }
      if (/\p{M}/u.test(ch)) continue;
      const f = foldChar(ch);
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
    const v = el.hasAttribute('hidden') || getComputedStyle(el).contentVisibility === 'hidden' || hiddenChain(el.parentElement);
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
  const blockCache = new Map();
  function block(el) {
    for (let e = el; e; e = e.parentElement) {
      if (blockCache.has(e)) return blockCache.get(e);
      const d = getComputedStyle(e).display;
      if (!d.startsWith('inline') && d !== 'contents') { blockCache.set(e, e); return e; }
    }
    return document.documentElement;
  }
  function clearCaches() { visCache.clear(); chainCache.clear(); blockCache.clear(); }

  function search(query) {
    ranges = []; current = -1;
    clearCaches();
    const q = foldQuery(String(query).slice(0, 256));
    if (!q.trim() || !document.body) { listen(false); return { count: 0, capped: false }; }
    // One folded string for the whole page plus, per unit, the text node
    // index and offset it came from.
    const nodes = [], breaks = [];
    let total = 0, lastBlock = null;
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode(n) {
        const p = n.parentElement;
        if (!p || SKIP.has(p.tagName) || p.closest('svg title, svg desc')) return NodeFilter.FILTER_REJECT;
        if (!n.nodeValue) return NodeFilter.FILTER_REJECT;
        return visible(p) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
      }
    });
    for (let n = walker.nextNode(); n && total < MAX_TEXT; n = walker.nextNode()) {
      const b = block(n.parentElement);
      breaks.push(lastBlock !== null && b !== lastBlock);
      lastBlock = b;
      nodes.push(n);
      total += n.nodeValue.length + 1;
    }
    total = Math.min(total, MAX_TEXT + 1);
    const nodeOf = new Int32Array(total), offOf = new Int32Array(total);
    const parts = [];
    let len = 0, last = '';
    for (let k = 0; k < nodes.length && len < total; k++) {
      if (breaks[k]) { parts.push(SEP); nodeOf[len] = -1; len++; last = SEP; }
      const v = nodes[k].nodeValue;
      for (let i = 0; i < v.length && len < total; i++) {
        const f = foldChar(v[i]);
        if (f === ' ' && last === ' ') continue; // collapse runs of whitespace
        parts.push(f); nodeOf[len] = k; offOf[len] = i; len++; last = f;
      }
    }
    const text = parts.join('');
    let capped = false;
    for (let at = text.indexOf(q); at !== -1; at = text.indexOf(q, at + q.length)) {
      if (ranges.length >= MAX_MATCHES) { capped = true; break; }
      const end = at + q.length - 1;
      if (nodeOf[at] < 0 || nodeOf[end] < 0) continue;
      const r = document.createRange();
      try {
        r.setStart(nodes[nodeOf[at]], offOf[at]);
        r.setEnd(nodes[nodeOf[end]], offOf[end] + 1);
      } catch (e) { continue; }
      if (r.getClientRects().length === 0) continue; // not rendered (zero size, collapsed)
      ranges.push(r);
    }
    if (ranges.length) current = 0;
    listen(true);
    return { count: ranges.length, capped };
  }

  function rectsOf(r, out, vv) {
    for (const c of r.getClientRects()) {
      if (c.width <= 0 || c.height <= 0) continue;
      const x = c.left - vv.offsetLeft, y = c.top - vv.offsetTop;
      if (x + c.width < 0 || y + c.height < 0 || x > vv.width || y > vv.height) continue;
      out.push([x, y, c.width, c.height]);
    }
  }
  function report() {
    pending = false;
    const vv = window.visualViewport || { offsetLeft: 0, offsetTop: 0, width: innerWidth, height: innerHeight };
    const cur = [], others = [];
    ranges.forEach((r, i) => rectsOf(r, i === current ? cur : others, vv));
    const h = globalThis.webkit && webkit.messageHandlers && webkit.messageHandlers.zsFind;
    if (h) h.postMessage({ current: cur, others, viewportWidth: vv.width });
  }
  function schedule() {
    if (pending) return;
    pending = true;
    requestAnimationFrame(report);
  }
  function listen(on) {
    if (on === listening) return;
    listening = on;
    const opts = { capture: true, passive: true };
    if (on) {
      document.addEventListener('scroll', schedule, opts);
      window.addEventListener('resize', schedule, opts);
      timer = setInterval(schedule, 500); // layout changes (late images, fonts)
    } else {
      document.removeEventListener('scroll', schedule, opts);
      window.removeEventListener('resize', schedule, opts);
      clearInterval(timer);
    }
  }

  function scrollableAncestors(node) {
    const list = [];
    for (let e = node.parentElement; e && e !== document.body && e !== document.documentElement; e = e.parentElement) {
      const s = getComputedStyle(e);
      if (/(auto|scroll|overlay)/.test(s.overflowY + s.overflowX) &&
          (e.scrollHeight > e.clientHeight || e.scrollWidth > e.clientWidth)) list.push(e);
    }
    return list;
  }

  // Makes match i current; scrolls only if it isn't fully on screen.
  function show(i) {
    if (!ranges.length) { report(); return false; }
    current = ((i % ranges.length) + ranges.length) % ranges.length;
    const r = ranges[current];
    const b = r.getBoundingClientRect();
    let needs = b.top < 0 || b.left < 0 || b.bottom > innerHeight || b.right > innerWidth;
    for (const box of scrollableAncestors(r.startContainer)) {
      const c = box.getBoundingClientRect();
      if (b.top < c.top || b.bottom > c.bottom || b.left < c.left || b.right > c.right) needs = true;
    }
    if (needs) {
      const el = r.startContainer.parentElement;
      if (el) el.scrollIntoView({ block: 'center', inline: 'nearest' });
      // A tall element can still leave the match off screen: center it.
      const a = r.getBoundingClientRect();
      if (a.top < 0 || a.bottom > innerHeight) window.scrollBy(0, a.top - (innerHeight - a.height) / 2);
    }
    report();
    return true;
  }

  function stop() {
    listen(false);
    ranges = []; current = -1;
    clearCaches();
    const h = globalThis.webkit && webkit.messageHandlers && webkit.messageHandlers.zsFind;
    if (h) h.postMessage({ current: [], others: [], viewportWidth: innerWidth });
  }

  globalThis.zsFind = { search, show, stop, report };
  return true;
})();
