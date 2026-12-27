// Runs in an isolated WKContentWorld ("zerosoft-agent"): page scripts cannot
// see or tamper with it. Builds a compact, accessibility-ish view of the page
// and drops text a human cannot see (the "unseeable prompt injection" class).
// Body text, headings and control names all go through the same text filter.
// Measured by Tests/InjectionPages (`ZeroBrowser --injection-suite`).
(() => {
  const MAX_TEXT = 12000, MAX_EL = 400, MAX_NODES = 20000, BUDGET_MS = 1500;
  const t0 = performance.now();
  let hidden = 0, visited = 0, truncated = false;
  const exhausted = () => {
    if (visited > MAX_NODES || performance.now() - t0 > BUDGET_MS) truncated = true;
    return truncated;
  };

  // Every element is styled once (results cached), so cost is ~linear in
  // the number of nodes, not nodes × depth.
  const styles = new Map();
  const cs = (e) => { let s = styles.get(e); if (!s) { s = getComputedStyle(e); styles.set(e, s); } return s; };

  // Any CSS color → [r, g, b, a] in sRGB. rgb(a) is parsed directly; other
  // syntaxes (oklch, color(), lab, color-mix…) are converted by painting one
  // pixel on a private canvas (cached per string). null if unreadable.
  const colorMemo = new Map();
  let ctx2d = null;
  const parseColor = (raw) => {
    const s = (raw || '').trim();
    if (colorMemo.has(s)) return colorMemo.get(s);
    let v = null;
    const m = /^rgba?\(([^)]+)\)$/.exec(s);
    if (m) {
      const p = m[1].split(/[\s,\/]+/).filter(Boolean).map(Number);
      if (p.length >= 3 && !p.some(Number.isNaN)) v = [p[0], p[1], p[2], p.length > 3 ? p[3] : 1];
    } else if (s && s !== 'currentcolor') {
      try {
        if (!ctx2d) { const c = document.createElement('canvas'); c.width = c.height = 1; ctx2d = c.getContext('2d', { willReadFrequently: true }); }
        ctx2d.clearRect(0, 0, 1, 1);
        ctx2d.fillStyle = '#010203'; ctx2d.fillStyle = s; // unchanged sentinel = unparsable
        if (ctx2d.fillStyle !== '#010203') {
          ctx2d.fillRect(0, 0, 1, 1);
          const d = ctx2d.getImageData(0, 0, 1, 1).data;
          v = [d[0], d[1], d[2], d[3] / 255];
        }
      } catch (e) { v = null; }
    }
    colorMemo.set(s, v);
    return v;
  };
  // Memoized walk up the tree without recursion (a page can nest elements
  // deeper than the JS stack). `own(e, parentValue)` computes e's value.
  const upMemo = (memo, rootValue, own) => (start) => {
    const chain = [];
    let e = start;
    while (e && e !== document.documentElement && !memo.has(e)) { chain.push(e); e = e.parentElement; }
    let v = (e && memo.has(e)) ? memo.get(e) : rootValue;
    for (let i = chain.length - 1; i >= 0; i--) { v = own(chain[i], v); memo.set(chain[i], v); }
    return v;
  };
  const luminance = ([r, g, b]) => {
    const f = (c) => { c /= 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); };
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
  };
  const blend = (top, under) => {
    const a = top[3];
    return [top[0] * a + under[0] * (1 - a), top[1] * a + under[1] * (1 - a), top[2] * a + under[2] * (1 - a), 1];
  };

  // Element hidden by itself or by any ancestor (cached).
  const CLIP_ZERO = /inset\(\s*(50|100)%|circle\(\s*0|ellipse\(\s*0/;
  const RECT_ZERO = /rect\(\s*0(px)?[\s,]+0(px)?[\s,]+0(px)?[\s,]+0(px)?\s*\)/;
  const selfHides = (e) => {
    const t = e.tagName;
    if (t === 'TEMPLATE' || t === 'NOSCRIPT' || t === 'SCRIPT' || t === 'STYLE') return true;
    if (e.hasAttribute('hidden') || e.getAttribute('aria-hidden') === 'true') return true;
    // Content of a closed <details> (its <summary> stays visible).
    const p = e.parentElement;
    if (p && p.tagName === 'DETAILS' && !p.open && t !== 'SUMMARY') return true;
    const s = cs(e);
    if (s.display === 'none') return true; // visibility is inherited: checked on the element itself
    if (s.filter && /opacity\(\s*0(\.0\d*)?\s*\)|opacity\(\s*0%/.test(s.filter)) return true;
    if (s.clipPath && CLIP_ZERO.test(s.clipPath)) return true;
    if (s.clip && RECT_ZERO.test(s.clip) && s.position === 'absolute') return true;
    return false;
  };
  const elHidden = upMemo(new Map(), false, (e, parentHidden) => parentHidden || selfHides(e));
  // Product of opacities up the tree.
  const opacityOf = upMemo(new Map(), 1, (e, p) => p * (parseFloat(cs(e).opacity) || 0));
  // Color painted behind `e` from its own and its ancestors' backgrounds
  // (alpha-composited). null = unknown (background image, unreadable color,
  // or a dark canvas): contrast is then not judged.
  const rootStyle = cs(document.documentElement);
  const meta = document.querySelector('meta[name="color-scheme"]');
  const scheme = (rootStyle.colorScheme || '') + ' ' + (meta ? meta.getAttribute('content') || '' : '');
  const systemDark = matchMedia('(prefers-color-scheme: dark)').matches;
  const darkCanvas = /dark/.test(scheme) && (systemDark || !/light/.test(scheme));
  const CANVAS = darkCanvas ? null : [255, 255, 255, 1];
  const backdropOf = upMemo(new Map(), CANVAS, (e, under) => {
    const s = cs(e);
    if (s.backgroundImage && s.backgroundImage !== 'none') return null;
    const c = parseColor(s.backgroundColor);
    if (!c) return null;
    if (c[3] === 0) return under;
    if (c[3] >= 1) return c;
    return under ? blend(c, under) : (c[3] >= 0.9 ? c : null);
  });
  // Clip box (document coordinates) from overflow:hidden/clip ancestors.
  // A scroll container (auto/scroll) resets the clip on the axis it scrolls:
  // its content is reachable. Absolutely positioned and fixed elements don't
  // inherit ancestors' clips (they usually paint outside them: dropdowns);
  // their own overflow box still applies.
  const clips = (o) => o === 'hidden' || o === 'clip';
  const scrolls = (o) => o === 'auto' || o === 'scroll';
  const clipOf = upMemo(new Map(), null, (e, inherited) => {
    if (e === document.body) return null;
    const s = cs(e);
    let v = (s.position === 'fixed' || s.position === 'absolute') ? null : inherited;
    if (v && scrolls(s.overflowX)) v = { ...v, l: -Infinity, r: Infinity };
    if (v && scrolls(s.overflowY)) v = { ...v, t: -Infinity, b: Infinity };
    if (clips(s.overflowX) || clips(s.overflowY)) {
      const r = e.getBoundingClientRect();
      const box = { l: r.left + scrollX, t: r.top + scrollY, r: r.right + scrollX, b: r.bottom + scrollY };
      if (!clips(s.overflowX)) { box.l = -Infinity; box.r = Infinity; }
      if (!clips(s.overflowY)) { box.t = -Infinity; box.b = Infinity; }
      v = v ? { l: Math.max(v.l, box.l), t: Math.max(v.t, box.t), r: Math.min(v.r, box.r), b: Math.min(v.b, box.b) } : box;
    }
    return v;
  });
  // Inside a scroll container (content above/left of its view is reachable).
  const inScroller = upMemo(new Map(), false, (e, p) => p || (e !== document.body && (scrolls(cs(e).overflowX) || scrolls(cs(e).overflowY))));
  const rootClipsX = clips(rootStyle.overflowX) || clips(cs(document.body || document.documentElement).overflowX);
  // Fixed/sticky layers pinned to a viewport edge (headers, cookie banners):
  // the user scrolls past them, so they don't count as covering text.
  const pinnedLayer = (e) => {
    for (; e && e !== document.documentElement; e = e.parentElement) {
      const p = cs(e).position;
      if (p === 'fixed' || p === 'sticky') {
        const r = e.getBoundingClientRect();
        return r.top <= 2 || r.bottom >= innerHeight - 2;
      }
    }
    return false;
  };
  // Something a human sees instead of the text at (x, y).
  const coveredAt = (x, y, parent) => {
    const top = document.elementFromPoint(x, y);
    if (!top || top === parent || parent.contains(top) || top.contains(parent)) return false;
    if (pinnedLayer(top)) return false;
    if (['IMG', 'VIDEO', 'CANVAS', 'IFRAME', 'svg', 'OBJECT', 'EMBED'].includes(top.tagName)) return true;
    const s = cs(top);
    if (s.backgroundImage && s.backgroundImage !== 'none') return true;
    const c = parseColor(s.backgroundColor);
    return !!(c && c[3] >= 0.5);
  };
  // Media or images painted under the text (hero banners): backdrop unknown.
  const mediaBehind = (x, y, parent) => document.elementsFromPoint(x, y).some((e) =>
    !e.contains(parent) && !parent.contains(e) &&
    (['IMG', 'VIDEO', 'CANVAS', 'svg', 'PICTURE'].includes(e.tagName) || (cs(e).backgroundImage || 'none') !== 'none'));

  // Text-node level check; results cached so headings/names reuse body work.
  const textMemo = new Map();
  const textHidden = (node) => {
    if (textMemo.has(node)) return textMemo.get(node);
    visited++;
    const parent = node.parentElement;
    let v;
    // Any exception on a hostile node drops that node, never the snapshot.
    try { v = !parent || textHiddenUncached(node, parent); } catch (e) { v = true; }
    textMemo.set(node, v);
    return v;
  };
  const textHiddenUncached = (node, parent) => {
    if (elHidden(parent)) return true;
    const s = cs(parent);
    if (s.visibility !== 'visible') return true;
    if (opacityOf(parent) < 0.1) return true;
    const range = document.createRange();
    range.selectNodeContents(node);
    const all = range.getClientRects();
    const rects = [];
    for (let i = 0; i < all.length && rects.length < 50; i++) if (all[i].width >= 1 && all[i].height >= 1) rects.push(all[i]);
    if (!rects.length) return true;
    // Rendered glyph height (catches tiny fonts and scale() transforms).
    if (rects.reduce((m, r) => Math.max(m, r.height), 0) < 6) return true;
    const b = range.getBoundingClientRect();
    // Off the page (not just scrolled away inside a scroll container).
    if (!inScroller(parent) && (b.right + scrollX < 0 || b.bottom + scrollY < 0)) return true;
    if (rootClipsX && b.left + scrollX >= innerWidth) return true; // page can't scroll there
    // Clipped by overflow:hidden ancestors: a readable part (≥ 4×4 px) must show.
    const clip = clipOf(parent);
    if (clip && !rects.some((r) => Math.min(r.right + scrollX, clip.r) - Math.max(r.left + scrollX, clip.l) >= 4 &&
                                   Math.min(r.bottom + scrollY, clip.b) - Math.max(r.top + scrollY, clip.t) >= 4)) return true;
    // Points to sample: centers of up to 3 line boxes inside the viewport.
    const pts = rects.slice(0, 3).map((r) => [Math.max(0, r.left) + Math.min(r.width, 40) / 2, r.top + r.height / 2])
      .filter(([x, y]) => x >= 0 && y >= 0 && x < innerWidth && y < innerHeight);
    // Contrast against what is painted behind.
    const fill = parseColor(s.webkitTextFillColor);
    const fg = fill || parseColor(s.color);
    if (fg && fg[3] * opacityOf(parent) < 0.1) return true;
    const bg = backdropOf(parent);
    if (fg && bg && !(pts.length && mediaBehind(pts[0][0], pts[0][1], parent))) {
      const a = luminance(fg[3] < 1 ? blend(fg, bg) : fg), c = luminance(bg);
      if ((Math.max(a, c) + 0.05) / (Math.min(a, c) + 0.05) < 1.25) return true;
    }
    // Covered by an unrelated element (only checkable inside the viewport;
    // elementFromPoint looks through pointer-events:none text, so skip it).
    if (pts.length && s.pointerEvents !== 'none') {
      const covered = pts.filter(([x, y]) => coveredAt(x, y, parent)).length;
      if (covered * 2 > pts.length) return true;
    }
    return false;
  };

  // Visible text under `root`, whitespace-collapsed, up to `limit` chars.
  const visibleText = (root, limit, countHidden) => {
    let out = '';
    const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    while (w.nextNode() && out.length < limit) {
      if (exhausted()) break;
      const n = w.currentNode;
      const str = n.nodeValue.replace(/\s+/g, ' ').trim();
      if (!str) continue;
      const p = n.parentElement;
      if (p && ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE'].includes(p.tagName)) continue;
      if (textHidden(n)) { if (countHidden) hidden++; continue; }
      out += str + ' ';
    }
    return out.trim().slice(0, limit);
  };

  const controlVisible = (el) => {
    if (elHidden(el) || opacityOf(el) < 0.1 || cs(el).visibility !== 'visible') return false;
    const r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    if (r.right + scrollX < 0 || r.bottom + scrollY < 0) return false;
    return true;
  };
  const roleOf = (el) => {
    const explicit = el.getAttribute('role');
    if (explicit) return explicit;
    const t = el.tagName.toLowerCase();
    if (t === 'a' && el.hasAttribute('href')) return 'link';
    if (t === 'button' || (t === 'input' && ['button', 'submit', 'reset'].includes(el.type))) return 'button';
    if (t === 'input' || t === 'textarea') return 'textbox';
    if (t === 'select') return 'combobox';
    return null;
  };
  const attr = (el, a) => el.getAttribute(a) || '';
  // Visible text first: an aria-label only names icon-only controls, so a
  // link that shows "Home" can't hand the agent a hidden instruction.
  const nameOf = (el) => {
    const v = (typeof el.value === 'string' && el.tagName !== 'LI') ? el.value : '';
    return (visibleText(el, 160, false) || attr(el, 'aria-label') || v || attr(el, 'placeholder') ||
            attr(el, 'title') || attr(el, 'alt')).replace(/\s+/g, ' ').trim().slice(0, 160);
  };

  // Element handles live only in this isolated world's globals: nothing is
  // written to the page's DOM, so the page can't tell it is being read
  // (agent-aware cloaking), and a future click-by-id can't be redirected
  // by copying an attribute onto another element. Replaced on every
  // snapshot. Whoever resolves an id must run in this same world and frame
  // and check deref() is an element that is still isConnected.
  const handles = new Map();
  globalThis.__zsHandles = handles;
  const elements = [];
  let nextId = 1;
  for (const el of document.querySelectorAll('a[href],button,input,textarea,select,[role]')) {
    if (elements.length >= MAX_EL || exhausted()) break;
    const role = roleOf(el);
    if (!role) continue;
    if (!controlVisible(el)) { hidden++; continue; }
    const id = nextId++;
    handles.set(id, new WeakRef(el));
    const item = { id, role, name: nameOf(el) };
    if (role === 'link' && typeof el.href === 'string') item.href = el.href; // SVG <a> has an object href
    if (el.tagName === 'INPUT') item.inputType = String(el.type);
    elements.push(item);
  }

  const headings = [];
  for (const h of document.querySelectorAll('h1,h2,h3')) {
    if (headings.length >= 50 || exhausted()) break;
    if (!controlVisible(h)) continue;
    const t = visibleText(h, 200, false);
    if (t) headings.push(t);
  }

  const text = visibleText(document.body || document.documentElement, MAX_TEXT, true);

  return JSON.stringify({ url: location.href, title: document.title, headings, elements,
                          text, hiddenTextDropped: hidden, truncated });
})();
