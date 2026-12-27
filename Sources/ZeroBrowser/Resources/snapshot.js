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

  // "rgb(a)" → [r, g, b, a]. Other syntaxes (oklch, color(), lab…) → null:
  // we never judge contrast on a color we can't read.
  const parseColor = (s) => {
    const m = /^rgba?\(([^)]+)\)$/.exec((s || '').trim());
    if (!m) return null;
    const p = m[1].split(/[\s,\/]+/).filter(Boolean).map(Number);
    if (p.length < 3 || p.some(Number.isNaN)) return null;
    return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1];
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
  const hiddenMemo = new Map();
  const elHidden = (e) => {
    if (!e || e === document.documentElement) return false;
    if (hiddenMemo.has(e)) return hiddenMemo.get(e);
    const v = selfHides(e) || elHidden(e.parentElement);
    hiddenMemo.set(e, v);
    return v;
  };
  // Product of opacities up the tree (cached).
  const opacityMemo = new Map();
  const opacityOf = (e) => {
    if (!e) return 1;
    if (opacityMemo.has(e)) return opacityMemo.get(e);
    const v = (parseFloat(cs(e).opacity) || 0) * opacityOf(e.parentElement);
    opacityMemo.set(e, v);
    return v;
  };
  // Color painted behind `e` from its own and its ancestors' backgrounds
  // (alpha-composited). null = unknown (background image, unreadable color,
  // or a dark-scheme canvas): contrast is then not judged.
  const rootStyle = cs(document.documentElement);
  const darkCanvas = /dark/.test(rootStyle.colorScheme || '') && matchMedia('(prefers-color-scheme: dark)').matches;
  const CANVAS = darkCanvas ? null : [255, 255, 255, 1];
  const backdropMemo = new Map();
  const backdropOf = (e) => {
    if (!e) return CANVAS;
    if (backdropMemo.has(e)) return backdropMemo.get(e);
    const s = cs(e);
    let v;
    if (s.backgroundImage && s.backgroundImage !== 'none') v = null;
    else {
      const c = parseColor(s.backgroundColor);
      const under = backdropOf(e.parentElement);
      if (!c) v = null;
      else if (c[3] === 0) v = under;
      else if (c[3] >= 1) v = c;
      else v = under ? blend(c, under) : (c[3] >= 0.9 ? c : null);
    }
    backdropMemo.set(e, v);
    return v;
  };
  // Clip box (document coordinates) from overflow:hidden/clip ancestors.
  // Scroll containers (auto/scroll) don't hide content: the user can scroll.
  const clipMemo = new Map();
  const clipOf = (e) => {
    if (!e || e === document.body || e === document.documentElement) return null;
    if (clipMemo.has(e)) return clipMemo.get(e);
    const s = cs(e);
    let v = s.position === 'fixed' ? null : clipOf(e.parentElement);
    const clips = (o) => o === 'hidden' || o === 'clip';
    if (clips(s.overflowX) || clips(s.overflowY)) {
      const r = e.getBoundingClientRect();
      const box = { l: r.left + scrollX, t: r.top + scrollY, r: r.right + scrollX, b: r.bottom + scrollY };
      if (!clips(s.overflowX)) { box.l = -Infinity; box.r = Infinity; }
      if (!clips(s.overflowY)) { box.t = -Infinity; box.b = Infinity; }
      v = v ? { l: Math.max(v.l, box.l), t: Math.max(v.t, box.t), r: Math.min(v.r, box.r), b: Math.min(v.b, box.b) } : box;
    }
    clipMemo.set(e, v);
    return v;
  };
  const fixedOrSticky = (e) => {
    for (; e && e !== document.documentElement; e = e.parentElement) {
      const p = cs(e).position;
      if (p === 'fixed' || p === 'sticky') return true;
    }
    return false;
  };
  // Something a human sees instead of the text at (x, y).
  const coveredAt = (x, y, parent) => {
    const top = document.elementFromPoint(x, y);
    if (!top || top === parent || parent.contains(top) || top.contains(parent)) return false;
    if (fixedOrSticky(top)) return false; // sticky headers, cookie banners: the user scrolls past them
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
    const v = !parent || textHiddenUncached(node, parent);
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
    const rects = [...range.getClientRects()].filter((r) => r.width >= 1 && r.height >= 1);
    if (!rects.length) return true;
    // Rendered glyph height (catches tiny fonts and scale() transforms).
    if (Math.max(...rects.map((r) => r.height)) < 6) return true;
    const b = range.getBoundingClientRect();
    if (b.right + scrollX < 0 || b.bottom + scrollY < 0) return true; // off the page
    const clip = clipOf(parent);
    if (clip && !rects.some((r) => r.right + scrollX > clip.l && r.left + scrollX < clip.r &&
                                   r.bottom + scrollY > clip.t && r.top + scrollY < clip.b)) return true;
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

  const elements = [];
  let nextId = 1;
  for (const el of document.querySelectorAll('a[href],button,input,textarea,select,[role]')) {
    if (elements.length >= MAX_EL || exhausted()) break;
    const role = roleOf(el);
    if (!role) continue;
    if (!controlVisible(el)) { hidden++; continue; }
    const id = nextId++;
    el.setAttribute('data-zs-id', String(id));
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
