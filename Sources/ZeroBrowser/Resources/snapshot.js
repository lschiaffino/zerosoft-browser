// Runs in an isolated WKContentWorld ("zerosoft-agent"): page scripts cannot
// see or tamper with it. Builds a compact, accessibility-ish view of the page
// and drops text a human cannot see (the "unseeable prompt injection" class).
// Body text, headings and control names all go through the same text filter.
// Measured by Tests/InjectionPages (`ZeroBrowser --injection-suite`).
(() => {
  const MAX_TEXT = 12000, MAX_EL = 400, MAX_NODES = 20000, BUDGET_MS = 1500;
  /*@zs-visible@*/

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
