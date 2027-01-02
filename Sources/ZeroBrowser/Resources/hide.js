// View ▸ Hide Distracting Items: the picker. Runs in the "zerosoft-hide"
// content world only, so page scripts can't call it, change its functions
// or post to its handler. It reports the clicked element's path as data
// (tag, id, classes, position); the browser builds the selector itself.
// A layer over the page takes the pointer, so clicks never reach the page.
// Only trusted (real) events count: a page's synthetic click hides nothing.
(() => {
  if (window.zsHide) return;
  const post = (m) => { try { window.webkit.messageHandlers.zsHide.postMessage(m); } catch (e) {} };
  let host = null, box = null, banner = null, target = null, picked = 0;

  // The element under the pointer, or, for inline content (a link, a
  // span of text), the box it sits in: an item is a box, as in Safari.
  function underPoint(x, y) {
    for (let el of document.elementsFromPoint(x, y)) {
      if (el === host) continue;
      while (el.parentElement && el.parentElement !== document.body &&
             getComputedStyle(el).display.startsWith('inline') && el.localName !== 'img' && el.localName !== 'iframe') {
        el = el.parentElement;
      }
      return el;
    }
    return null;
  }

  // The whole page (or nearly) is not an item.
  function hideable(el) {
    if (!el || el === document.documentElement || el === document.body) return false;
    const r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    return !(r.width >= innerWidth * 0.95 && r.height >= innerHeight * 0.95);
  }

  function uniqueId(el) {
    if (!el.id || el.id.length > 80) return false;
    try { return document.querySelectorAll('#' + CSS.escape(el.id)).length === 1; } catch (e) { return false; }
  }

  // Leaf first, up to body or an element with a unique id; null when it
  // can't be said in 12 steps of plain tag names (the browser would refuse it).
  function pathOf(el) {
    const steps = [];
    let n = el;
    while (n && n.nodeType === 1 && n !== document.documentElement) {
      if (steps.length === 12 || !/^[a-z][a-z0-9-]{0,39}$/.test(n.localName)) return null;
      const step = { tag: n.localName };
      if (n === document.body) { steps.push(step); return steps; }
      if (uniqueId(n)) { step.id = n.id; steps.push(step); return steps; }
      if (n === el) step.classes = Array.from(n.classList).filter((c) => c.length <= 80).slice(0, 3);
      let i = 1;
      for (let s = n.previousElementSibling; s; s = s.previousElementSibling) if (s.localName === n.localName) i++;
      step.nth = i;
      steps.push(step);
      n = n.parentElement;
    }
    return null; // outside body (appended to <html>)
  }

  function place(el) {
    target = el;
    if (!el) { box.style.display = 'none'; return; }
    const r = el.getBoundingClientRect();
    Object.assign(box.style, { display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
  }

  function onMove(e) {
    if (!e.isTrusted) return;
    const el = underPoint(e.clientX, e.clientY);
    place(hideable(el) && pathOf(el) ? el : null);
  }

  const inBanner = (e) => e.composedPath().includes(banner);

  function onClick(e) {
    if (inBanner(e)) return; // the Done button
    e.preventDefault(); e.stopPropagation();
    if (!e.isTrusted || e.button !== 0) return;
    const el = underPoint(e.clientX, e.clientY);
    const path = hideable(el) ? pathOf(el) : null;
    if (!path) return;
    el.style.setProperty('transition', 'opacity .2s', 'important');
    el.style.setProperty('opacity', '0', 'important');
    setTimeout(() => el.style.setProperty('display', 'none', 'important'), 200);
    picked++;
    place(null);
    post({ type: 'hide', path });
  }

  function onKey(e) {
    if (e.isTrusted && e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); stop(true); }
  }

  function start(text, doneTitle) {
    if (host) return true;
    host = document.createElement('div');
    host.style.cssText = 'all: initial !important; position: fixed !important; inset: 0 !important; z-index: 2147483647 !important; cursor: crosshair !important;';
    const root = host.attachShadow({ mode: 'closed' });
    const dark = matchMedia('(prefers-color-scheme: dark)').matches;
    root.innerHTML = '<style>' +
      '.box{position:fixed;display:none;pointer-events:none;border-radius:4px;' +
      'background:rgba(0,122,255,.18);outline:2px solid rgba(0,122,255,.9);transition:all .08s}' +
      '.bar{position:fixed;top:10px;left:50%;transform:translateX(-50%);display:flex;gap:12px;align-items:center;' +
      'font:13px -apple-system,system-ui,sans-serif;padding:7px 8px 7px 14px;border-radius:10px;cursor:default;' +
      (dark ? 'background:rgba(40,40,42,.96);color:#eee;' : 'background:rgba(255,255,255,.97);color:#222;') +
      'box-shadow:0 2px 12px rgba(0,0,0,.25)}' +
      'button{font:inherit;padding:3px 12px;border-radius:6px;border:0;background:#007aff;color:#fff;cursor:default}' +
      '</style><div class="box"></div><div class="bar"><span></span><button></button></div>';
    box = root.querySelector('.box');
    banner = root.querySelector('.bar');
    root.querySelector('span').textContent = text;
    const done = root.querySelector('button');
    done.textContent = doneTitle;
    done.addEventListener('click', (e) => { e.stopPropagation(); if (e.isTrusted) stop(true); });
    host.addEventListener('mousemove', onMove, true);
    host.addEventListener('click', onClick, true);
    for (const t of ['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'auxclick', 'dblclick', 'contextmenu']) {
      host.addEventListener(t, (e) => { if (inBanner(e)) return; e.preventDefault(); e.stopPropagation(); }, true);
    }
    window.addEventListener('keydown', onKey, true);
    document.documentElement.appendChild(host);
    return true;
  }

  function stop(tell) {
    if (!host) return;
    window.removeEventListener('keydown', onKey, true);
    host.remove();
    host = box = banner = target = null;
    if (tell) post({ type: 'done' });
  }

  // Test aid: what the picker would report for the element at (x, y).
  function pathAt(x, y) { const el = underPoint(x, y); return hideable(el) ? pathOf(el) : null; }

  Object.defineProperty(window, 'zsHide', { value: Object.freeze({ start, stop, pathAt, active: () => !!host }) });
})();
