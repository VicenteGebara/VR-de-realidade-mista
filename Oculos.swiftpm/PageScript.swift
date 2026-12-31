/// Runs inside each page, apart from the page's own scripts. It turns the hand into clicks, scrolling and typing.
enum PageScript {
    static let code = #"""
    (() => {
      const deep = (x, y, root) => {
        let e = root.elementFromPoint(x, y);
        while (e && e.shadowRoot) { const i = e.shadowRoot.elementFromPoint(x, y); if (!i || i === e) break; e = i; }
        return e;
      };
      // An element under a point, going into frames of the same site.
      const find = (x, y) => {
        let d = document, e = deep(x, y, d);
        while (e && e.tagName === 'IFRAME') {
          let inner = null; try { inner = e.contentDocument; } catch (_) {}
          const r = e.getBoundingClientRect(); x -= r.left + e.clientLeft; y -= r.top + e.clientTop;
          if (!inner) return { e, x, y, other: e.src };
          d = inner; const n = deep(x, y, d); if (!n) break; e = n;
        }
        return { e, x, y };
      };
      const active = () => {
        let e = document.activeElement;
        for (;;) {
          if (e && e.shadowRoot && e.shadowRoot.activeElement) { e = e.shadowRoot.activeElement; continue; }
          if (e && e.tagName === 'IFRAME') { let d = null; try { d = e.contentDocument; } catch (_) {} if (d && d.activeElement) { e = d.activeElement; continue; } }
          return e;
        }
      };
      const plain = ['button', 'submit', 'reset', 'checkbox', 'radio', 'range', 'color', 'file', 'image', 'hidden'];
      const writes = e => !!e && !e.disabled && !e.readOnly && (e.isContentEditable || e.tagName === 'TEXTAREA' || (e.tagName === 'INPUT' && !plain.includes(e.type)));
      const place = (fx, fy) => { const v = window.visualViewport; return v ? [v.offsetLeft + fx * v.width, v.offsetTop + fy * v.height] : [fx * innerWidth, fy * innerHeight]; };
      const fire = (e, name, x, y, down) => {
        const w = e.ownerDocument.defaultView, o = { bubbles: true, cancelable: true, composed: true, view: w, clientX: x, clientY: y, button: 0, buttons: down ? 1 : 0, detail: 1 };
        const K = name.startsWith('pointer') ? w.PointerEvent : w.MouseEvent;
        if (name.startsWith('pointer')) Object.assign(o, { pointerId: 1, pointerType: 'mouse', isPrimary: true });
        return e.dispatchEvent(new K(name, o));
      };
      const press = (x, y) => {
        const t = find(x, y), e = t.e; if (!e) return { edit: false };
        if (t.other !== undefined) return { edit: false, frame: t.other, x: t.x, y: t.y };
        for (const n of ['pointerover', 'mouseover', 'pointermove', 'mousemove']) fire(e, n, t.x, t.y, false);
        fire(e, 'pointerdown', t.x, t.y, true); fire(e, 'mousedown', t.x, t.y, true);
        const label = e.closest('label'), box = e.closest('input,textarea,select,[contenteditable]:not([contenteditable="false"])') || (label && label.control), old = active();
        if (box) {
          if (box !== old) box.focus({ preventScroll: true });
          if (box.isContentEditable) { const s = box.ownerDocument.getSelection(); s.selectAllChildren(box); s.collapseToEnd(); }
        } else {
          const f = e.closest('a[href],button,[tabindex]');
          if (f) f.focus({ preventScroll: true }); else if (old && old.blur && old !== document.body) old.blur();
        }
        fire(e, 'pointerup', t.x, t.y, false); fire(e, 'mouseup', t.x, t.y, false);
        if (e.isConnected) fire(e, 'click', t.x, t.y, false);
        const list = e.closest('select');
        if (list && list.options.length) { list.selectedIndex = (list.selectedIndex + 1) % list.options.length; for (const n of ['input', 'change']) list.dispatchEvent(new Event(n, { bubbles: true })); }
        return { edit: writes(active()) };
      };
      const setValue = (e, v) => {
        const w = e.ownerDocument.defaultView, p = e.tagName === 'TEXTAREA' ? w.HTMLTextAreaElement.prototype : w.HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(p, 'value').set.call(e, v); e.dispatchEvent(new w.Event('input', { bubbles: true }));
      };
      const type = text => {
        const e = active(); if (!writes(e)) return false;
        if (e.ownerDocument.execCommand('insertText', false, text)) return true;
        if (e.isContentEditable) return false;
        setValue(e, e.value + text); return true;
      };
      const erase = () => {
        const e = active(); if (!writes(e)) return false;
        if (e.ownerDocument.execCommand('delete')) return true;
        if (e.isContentEditable) return false;
        setValue(e, e.value.slice(0, -1)); return true;
      };
      const enter = () => {
        const e = active(); if (!e) return false;
        const w = e.ownerDocument.defaultView, o = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true, view: w };
        // Some versions of WebKit send the form by themselves on this key. It must not go twice.
        let sent = false; const note = () => { sent = true; }; w.addEventListener('submit', note, true);
        const go = e.dispatchEvent(new w.KeyboardEvent('keydown', o)) && e.dispatchEvent(new w.KeyboardEvent('keypress', Object.assign({ charCode: 13 }, o)));
        if (go) {
          if (e.tagName === 'INPUT') { if (!sent && e.form && e.isConnected) e.form.requestSubmit(); } else if (e.tagName === 'TEXTAREA') type('\n');
          else if (e.isContentEditable) e.ownerDocument.execCommand('insertParagraph'); else if (!writes(e) && e.click) e.click();
        }
        w.removeEventListener('submit', note, true); e.dispatchEvent(new w.KeyboardEvent('keyup', o)); return true;
      };
      const scroll = (fx, fy, dx, dy) => {
        const [x, y] = place(fx, fy); let e = find(x, y).e;
        const k = window.visualViewport ? visualViewport.width : innerWidth, h = window.visualViewport ? visualViewport.height : innerHeight; dx *= k; dy *= h;
        for (; e; e = e.parentElement || (e.getRootNode() && e.getRootNode().host)) {
          const s = getComputedStyle(e), up = /auto|scroll|overlay/;
          const v = up.test(s.overflowY) && e.scrollHeight > e.clientHeight + 1, l = up.test(s.overflowX) && e.scrollWidth > e.clientWidth + 1;
          if ((v && Math.abs(dy) >= Math.abs(dx)) || (l && Math.abs(dx) > Math.abs(dy))) { const a = e.scrollTop, b = e.scrollLeft; e.scrollBy({ left: dx, top: dy, behavior: 'instant' }); if (e.scrollTop !== a || e.scrollLeft !== b) return true; }
        }
        window.scrollBy({ left: dx, top: dy, behavior: 'instant' }); return true;
      };
      // The largest video of the page, also inside parts that hide what they are made of.
      const videos = (root, out) => { for (const e of root.querySelectorAll('*')) { if (e.tagName === 'VIDEO') out.push(e); if (e.shadowRoot) videos(e.shadowRoot, out); } return out; };
      const video = on => {
        const size = v => { const r = v.getBoundingClientRect(); return r.width * r.height; };
        const v = videos(document, []).filter(v => v.readyState > 0).sort((a, b) => size(b) - size(a))[0]; if (!v) return 0;
        if (on === undefined) on = v.paused;
        if (on) { const p = v.play(); if (p) p.catch(() => {}); } else v.pause();
        return on ? 1 : 2;
      };
      window.oculos = { tap: (fx, fy) => press(...place(fx, fy)), press, type, erase, enter, scroll, video, writing: () => writes(active()) };
      if (window !== top && window.webkit && webkit.messageHandlers && webkit.messageHandlers.frame) webkit.messageHandlers.frame.postMessage(location.href);
    })();
    """#
}
