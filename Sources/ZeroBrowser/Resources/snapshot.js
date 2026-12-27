// Runs in an isolated WKContentWorld ("zerosoft-agent"): page scripts cannot
// see or tamper with it. Builds a compact, accessibility-ish view of the page
// and drops text a human cannot see (the "unseeable prompt injection" class).
(() => {
  const MAX_TEXT = 12000, MAX_EL = 400;
  let hidden = 0;
  const isVisible = (el) => {
    if (!(el instanceof Element)) return true;
    if (el.closest('[hidden],[aria-hidden="true"],template,noscript')) return false;
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden' || cs.visibility === 'collapse') return false;
    if (parseFloat(cs.opacity) < 0.1) return false;
    if (parseFloat(cs.fontSize) < 4) return false;
    if (cs.clipPath && cs.clipPath.includes('inset(50%')) return false;
    const r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    if (r.right < -100 || r.bottom < -100 || r.left > (innerWidth + 5000)) return false;
    // Text colored like its background.
    if (cs.color && cs.color === cs.backgroundColor) return false;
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
  const nameOf = (el) => (el.getAttribute('aria-label') || el.innerText || el.value ||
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
    if (parent && !isVisible(parent)) { hidden++; continue; }
    text += s + ' ';
  }

  return JSON.stringify({ url: location.href, title: document.title, headings, elements,
                          text: text.slice(0, MAX_TEXT), hiddenTextDropped: hidden });
})();
