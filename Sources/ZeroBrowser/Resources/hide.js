// View ▸ Hide Distracting Items: the picker. Runs in the "zerosoft-hide"
// content world only, so page scripts can't call it, change its functions
// or post to its handler. It reports the clicked element's path as data
// (tag, id, classes, position); the browser builds the selector itself.
// A layer over the page takes the pointer, so clicks never reach the page.
// Only trusted (real) events count: a page's synthetic click hides nothing.
(() => {
  if (window.zsHide) return;
  const post = (m) => { try { window.webkit.messageHandlers.zsHide.postMessage(m); } catch (e) {} };
  let host = null, box = null, banner = null, undoButton = null, target = null;
  // This session's picks, newest last: each element and the inline style it
  // had, so Undo puts it back as it was.
  let picks = [];
  const touched = ['transition', 'opacity', 'display'];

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
    if (inBanner(e)) return place(null);
    const el = underPoint(e.clientX, e.clientY);
    place(hideable(el) && pathOf(el) ? el : null);
  }

  // By position: the host's own listeners can't see into its closed shadow
  // root (composedPath() stops at the host), so a click on Undo or Done
  // would otherwise count as a pick of what lies under the banner.
  const inBanner = (e) => {
    if (!banner) return false;
    const r = banner.getBoundingClientRect();
    return e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
  };

  function onClick(e) {
    if (inBanner(e)) return; // the Done button
    e.preventDefault(); e.stopPropagation();
    if (!e.isTrusted || e.button !== 0) return;
    const el = underPoint(e.clientX, e.clientY);
    const path = hideable(el) ? pathOf(el) : null;
    if (!path) return;
    // A second click while it fades (a double-click) is the same pick.
    if (picks.some((p) => p.el === el || p.el.contains(el))) return;
    const before = touched.map((p) => [p, el.style.getPropertyValue(p), el.style.getPropertyPriority(p)]);
    el.style.setProperty('transition', 'opacity .2s', 'important');
    el.style.setProperty('opacity', '0', 'important');
    // What we set, as the page reads it back: Undo puts back only those.
    const ours = { transition: el.style.getPropertyValue('transition'), opacity: el.style.getPropertyValue('opacity') };
    const pick = { el, before, ours, timer: 0 };
    pick.timer = setTimeout(() => { el.style.setProperty('display', 'none', 'important'); ours.display = el.style.getPropertyValue('display'); }, 200);
    picks.push(pick);
    undoButton.style.display = '';
    place(null);
    post({ type: 'hide', path });
  }

  // The last pick comes back (the browser drops its rule too).
  function undo() {
    const p = picks.pop();
    if (!p) return false;
    clearTimeout(p.timer);
    for (const [prop, value, prio] of p.before) {
      // A style the page set since (say it closed that popup) stays.
      if (!(prop in p.ours) || p.el.style.getPropertyValue(prop) !== p.ours[prop]) continue;
      if (value) p.el.style.setProperty(prop, value, prio); else p.el.style.removeProperty(prop);
    }
    if (!picks.length) undoButton.style.display = 'none';
    post({ type: 'undo' });
    return true;
  }

  function onKey(e) {
    if (!e.isTrusted) return;
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); stop(true); return; }
    // Cmd-Z undoes a pick, one per press (a held key doesn't undo them all).
    // Neither it nor Shift-Cmd-Z reaches the page's own undo while picking
    // (page listeners registered before ours still see the key).
    if (e.metaKey && !e.altKey && !e.ctrlKey && (e.key === 'z' || e.key === 'Z')) {
      e.preventDefault(); e.stopPropagation();
      if (!e.shiftKey && !e.repeat) undo();
    }
  }

  const hostStyle = 'all: initial !important; position: fixed !important; inset: 0 !important; z-index: 2147483647 !important; cursor: crosshair !important;';
  let guard = null;

  // The page can reach the host element (not inside it): a script that
  // restyles it (invisible, moved) to trick a click onto Undo or Done gets
  // its style put back, and the buttons act only while it's visible.
  const hostIntact = () => !!host && host.isConnected && getComputedStyle(host).opacity === '1' &&
    getComputedStyle(host).transform === 'none' && getComputedStyle(document.documentElement).opacity === '1';

  function start(text, doneTitle, undoTitle) {
    // A picker native doesn't know about (it thinks none is running): start afresh.
    if (host) stop(false);
    host = document.createElement('div');
    host.style.cssText = hostStyle;
    const canon = host.style.cssText; // as the engine writes it back
    guard = new MutationObserver(() => { if (host && host.style.cssText !== canon) host.style.cssText = hostStyle; });
    guard.observe(host, { attributes: true });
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
      'button.undo{background:' + (dark ? 'rgba(255,255,255,.14);color:#eee' : 'rgba(0,0,0,.07);color:#222') + '}' +
      '</style><div class="box"></div><div class="bar"><span></span><button class="undo"></button><button class="done"></button></div>';
    box = root.querySelector('.box');
    banner = root.querySelector('.bar');
    root.querySelector('span').textContent = text;
    undoButton = root.querySelector('.undo');
    undoButton.textContent = undoTitle;
    undoButton.style.display = 'none';
    undoButton.addEventListener('click', (e) => { e.stopPropagation(); if (e.isTrusted && hostIntact()) undo(); });
    const done = root.querySelector('.done');
    done.textContent = doneTitle;
    done.addEventListener('click', (e) => { e.stopPropagation(); if (e.isTrusted && hostIntact()) stop(true); });
    host.addEventListener('mousemove', onMove, true);
    host.addEventListener('click', onClick, true);
    for (const t of ['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'auxclick', 'dblclick', 'contextmenu']) {
      host.addEventListener(t, (e) => { if (inBanner(e)) return; e.preventDefault(); e.stopPropagation(); }, true);
    }
    // The banner's own events reach its buttons (stopping them at the host's
    // capture would stop them there too), then go no further up the page.
    for (const t of ['click', 'mousedown', 'mouseup', 'pointerdown', 'pointerup', 'auxclick', 'dblclick', 'contextmenu']) {
      host.addEventListener(t, (e) => { if (inBanner(e)) e.stopPropagation(); }, false);
    }
    window.addEventListener('keydown', onKey, true);
    document.documentElement.appendChild(host);
    return true;
  }

  function stop(tell) {
    if (!host) return;
    window.removeEventListener('keydown', onKey, true);
    if (guard) guard.disconnect();
    guard = null;
    host.remove();
    host = box = banner = undoButton = target = null;
    picks = [];
    if (tell) post({ type: 'done' });
  }

  // Leaving the page (it may come back from the back/forward cache): the
  // picker ends with it, as native's does on the next commit.
  window.addEventListener('pagehide', () => stop(false));

  // Test aid: what the picker would report for the element at (x, y).
  function pathAt(x, y) { const el = underPoint(x, y); return hideable(el) ? pathOf(el) : null; }

  Object.defineProperty(window, 'zsHide', { value: Object.freeze({ start, stop, pathAt, active: () => !!host, undoShown: () => !!undoButton && undoButton.style.display !== 'none',
    // Test aid: the center of the Undo or Done button.
    buttonCenter: (undo) => { if (!banner) return null; const r = (undo ? undoButton : banner.querySelector('.done')).getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; } }) });
})();
