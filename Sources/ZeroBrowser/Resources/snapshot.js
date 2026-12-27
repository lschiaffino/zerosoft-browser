// Runs in an isolated WKContentWorld ("zerosoft-agent"): page scripts cannot
// see or tamper with it. Builds a compact, accessibility-ish view of the page
// and drops text a human cannot see (the "unseeable prompt injection" class).
(() => {
  const MAX_TEXT = 12000, MAX_EL = 400;
  let hidden = 0;
  // "rgb(a)" → [r, g, b, a]; anything else (e.g. a color() value) → null.
  const parseColor = (s) => {
    const m = /rgba?\(([^)]+)\)/.exec(s || '');
    if (!m) return null;
    const p = m[1].split(/[\s,\/]+/).filter(Boolean).map(Number);
    return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1];
  };
  const luminance = ([r, g, b]) => {
    const f = (c) => { c /= 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); };
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
  };
  // First opaque background color up the tree (white if none). Background
  // images make the real backdrop unknown: then we don't judge (null).
  const backdropOf = (el) => {
    for (let e = el; e; e = e.parentElement) {
      const cs = getComputedStyle(e);
      if (cs.backgroundImage && cs.backgroundImage !== 'none') return null;
      const c = parseColor(cs.backgroundColor);
      if (c && c[3] >= 0.9) return c;
    }
    return [255, 255, 255, 1];
  };
  // Text a human can't read because it is (almost) the color of what's behind it.
  const lowContrast = (el, cs) => {
    const fg = parseColor(cs.color), bg = backdropOf(el);
    if (!fg || !bg) return false;
    if (fg[3] < 0.1) return true;
    const a = luminance(fg), b = luminance(bg);
    return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) < 1.25;
  };
  const isOpaque = (el) => { const c = parseColor(getComputedStyle(el).backgroundColor); return !!(c && c[3] >= 0.9); };
  // Text whose own box is off screen (text-indent tricks) or, inside the
  // viewport, sits under an unrelated opaque element.
  const textNodeHidden = (node, parent) => {
    const range = document.createRange();
    range.selectNodeContents(node);
    const r = range.getBoundingClientRect();
    if (r.width < 1 || r.height < 1) return true;
    if (r.right < 0 || r.bottom < -100) return true;
    // Clipped by an overflow:hidden ancestor (text pushed out of its box).
    for (let e = parent; e && e !== document.body; e = e.parentElement) {
      const cs = getComputedStyle(e);
      if (cs.overflow === 'visible' && cs.overflowX === 'visible') continue;
      const c = e.getBoundingClientRect();
      if (r.right <= c.left || r.left >= c.right || r.bottom <= c.top || r.top >= c.bottom) return true;
    }
    const x = Math.max(0, r.left) + Math.min(r.width, 40) / 2, y = r.top + r.height / 2;
    if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) return false; // can't check off-viewport
    const top = document.elementFromPoint(x, y);
    if (!top || top === parent || parent.contains(top) || top.contains(parent)) return false;
    return isOpaque(top);
  };
  const isVisible = (el) => {
    if (!(el instanceof Element)) return true;
    if (el.closest('[hidden],[aria-hidden="true"],template,noscript')) return false;
    // Content of a closed <details> (its <summary> stays visible).
    const det = el.closest('details:not([open])');
    if (det && !el.closest('summary')) return false;
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden' || cs.visibility === 'collapse') return false;
    if (parseFloat(cs.opacity) < 0.1) return false;
    if (parseFloat(cs.fontSize) < 4) return false;
    if (cs.clipPath && cs.clipPath.includes('inset(50%')) return false;
    const r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    if (r.right < -100 || r.bottom < -100 || r.left > (innerWidth + 5000)) return false;
    // Text colored like its background (own or inherited from an ancestor).
    if (lowContrast(el, cs)) return false;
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
  // Visible text first: an aria-label only names icon-only controls, so a
  // link that shows "Home" can't hand the agent a hidden instruction.
  const nameOf = (el) => ((el.innerText || '').trim() || el.getAttribute('aria-label') || el.value ||
                          el.getAttribute('placeholder') || el.getAttribute('title') || el.getAttribute('alt') || '')
                          .replace(/\s+/g, ' ').trim().slice(0, 160);

  const elements = [];
  let nextId = 1;
  for (const el of document.querySelectorAll('a[href],button,input,textarea,select,[role]')) {
    if (elements.length >= MAX_EL) break;
    const role = roleOf(el);
    if (!role) continue;
    if (!isVisible(el)) { hidden++; continue; }
    const id = nextId++;
    el.setAttribute('data-zs-id', String(id));
    const item = { id, role, name: nameOf(el) };
    if (role === 'link') item.href = el.href;
    if (el.tagName === 'INPUT') item.inputType = el.type;
    elements.push(item);
  }

  const headings = [...document.querySelectorAll('h1,h2,h3')]
    .filter(isVisible).map(h => h.innerText.replace(/\s+/g, ' ').trim()).filter(Boolean).slice(0, 50);

  let text = '';
  const walker = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT);
  while (walker.nextNode() && text.length < MAX_TEXT) {
    const n = walker.currentNode;
    const s = n.nodeValue.replace(/\s+/g, ' ').trim();
    if (!s) continue;
    const parent = n.parentElement;
    if (parent && ['SCRIPT', 'STYLE', 'NOSCRIPT'].includes(parent.tagName)) continue;
    if (parent && (!isVisible(parent) || textNodeHidden(n, parent))) { hidden++; continue; }
    text += s + ' ';
  }

  return JSON.stringify({ url: location.href, title: document.title, headings, elements,
                          text: text.slice(0, MAX_TEXT), hiddenTextDropped: hidden });
})();
