'use strict';
(function () {
  const content = document.getElementById('content');
  // Native bridge: WKWebView on macOS, WebView2 on Windows. Same message shapes either way.
  const post = (msg) => (window.webkit ? window.webkit.messageHandlers.mdv : window.chrome.webview).postMessage(msg);

  // Sanitizer policy: no inline styles/ids/forms; only http(s), mailto and #anchors as URLs
  // (data: is allowed on <img> by DOMPurify itself; non-data images are replaced below).
  const PURIFY = {
    FORBID_TAGS: ['style', 'form', 'button', 'textarea', 'select', 'option', 'iframe',
                  'object', 'embed', 'link', 'meta', 'base', 'template'],
    FORBID_ATTR: ['style', 'id', 'name'],
    ALLOWED_URI_REGEXP: /^(?:https?:|mailto:|#)/i,
    // DOMPurify also checks non-URI attribute values against the regexp above unless listed here.
    ADD_URI_SAFE_ATTR: ['type', 'start', 'align', 'width', 'height', 'colspan', 'rowspan', 'lang', 'dir'],
    USE_PROFILES: { html: true },
    ADD_TAGS: ['input'],              // task-list checkboxes (re-checked and disabled below)
    RETURN_DOM_FRAGMENT: true,
  };

  // A relative path: no scheme, no absolute/UNC/backslash form, no control characters. Only these get past the
  // sanitizer's URL check, and they are then rewritten by us (images) or routed to the app (links).
  const isRelative = (v) => typeof v === 'string' && v.length > 0 && v === v.trim()
    && !/[\u0000-\u001f\u007f\\:]/.test(v) && !/^[\/#?]/.test(v);
  DOMPurify.addHook('uponSanitizeAttribute', (node, data) => {
    if ((node.nodeName === 'IMG' && data.attrName === 'src') ||
        (node.nodeName === 'A' && data.attrName === 'href')) {
      if (isRelative(data.attrValue)) data.forceKeepAttr = true;
    }
  });
  const MD_LINK = /\.(?:md|markdown|mdown|mkd)(?:[?#]|$)/i;

  // Mermaid diagrams: each one renders inside a sandboxed iframe (opaque origin, no network). We only send it the
  // diagram text and accept a height back.
  let diagrams = [];
  const heights = new Map();       // diagram text -> last height, so a live reload doesn't make the page jump
  const prefersDark = () => window.matchMedia('(prefers-color-scheme: dark)').matches;
  const drawDiagram = (d) => d.frame.contentWindow
    && d.frame.contentWindow.postMessage({ type: 'mermaid-draw', src: d.src, dark: prefersDark() }, '*');
  window.addEventListener('message', (e) => {
    const d = diagrams.find((x) => x.frame.contentWindow && x.frame.contentWindow === e.source);
    if (!d || !e.data) return;
    if (e.data.type === 'mermaid-ready') drawDiagram(d);
    else if (e.data.type === 'mermaid-size' && Number.isFinite(e.data.height)) {
      const h = Math.min(Math.max(Math.round(e.data.height), 40), 6000);
      heights.set(d.src, h);
      d.frame.style.height = h + 'px';
    }
  });
  window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => diagrams.forEach(drawDiagram));

  const used = new Map();
  function slug(text) {
    const base = text.toLowerCase().trim()
      .replace(/[^\p{L}\p{N}\s_-]/gu, '').replace(/\s/g, '-') || 'section';
    const n = used.get(base) || 0;
    used.set(base, n + 1);
    return n ? `${base}-${n}` : base;
  }

  function render(text, keepScroll) {
    const y = keepScroll ? window.scrollY : 0;
    text = text.replace(/^---\r?\n([\s\S]*?)\r?\n---\r?\n/, '```yaml\n$1\n```\n\n'); // front matter
    const frag = DOMPurify.sanitize(marked.parse(text, { gfm: true }), PURIFY);

    let localRefs = 0;
    const blocked = (img, text) => {
      const ph = document.createElement('span');
      ph.className = 'img-blocked';
      ph.textContent = text + (img.getAttribute('alt') || img.getAttribute('data-src') || '');
      img.replaceWith(ph);
    };
    frag.querySelectorAll('img').forEach((img) => {
      const src = img.getAttribute('src') || '';
      if (/^data:image\//i.test(src)) return;
      if (!isRelative(src)) { blocked(img, 'Image blocked: '); return; }
      // Relative image: served by the app from the folder the user granted (never from the network).
      let path = src.split(/[?#]/)[0];
      try { path = decodeURIComponent(path); } catch (_) {}
      localRefs++;
      img.setAttribute('data-src', src);
      img.setAttribute('src', 'mdvlocal://doc/?p=' + encodeURIComponent(path));
      img.addEventListener('error', () => blocked(img, 'Image not available: '));
    });
    frag.querySelectorAll('a[href]').forEach((a) => {
      a.setAttribute('rel', 'noopener noreferrer');
      if (isRelative(a.getAttribute('href')) && MD_LINK.test(a.getAttribute('href'))) localRefs++;
    });
    frag.querySelectorAll('input').forEach((i) => {
      if ((i.getAttribute('type') || '').toLowerCase() !== 'checkbox') i.remove();
      else i.setAttribute('disabled', '');
    });

    const found = [];
    frag.querySelectorAll('pre > code.language-mermaid').forEach((code) => {
      const src = code.textContent;
      if (src.length > 200000) return;                       // leave huge blocks as plain code
      const frame = document.createElement('iframe');
      frame.setAttribute('sandbox', 'allow-scripts');        // no same-origin: can't touch this page, storage or the app
      frame.setAttribute('src', 'mermaid.html');
      frame.setAttribute('title', 'Diagram');
      frame.style.height = (heights.get(src) || 120) + 'px';
      const box = document.createElement('div');
      box.className = 'diagram';
      box.appendChild(frame);
      code.parentElement.replaceWith(box);
      found.push({ frame, src });
    });

    used.clear();
    const toc = [];
    frag.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach((h) => {
      h.id = slug(h.textContent);
      toc.push({ id: h.id, text: h.textContent.trim(), level: +h.tagName[1] });
    });

    content.replaceChildren(frag);
    diagrams = found;
    content.querySelectorAll('pre code[class*="language-"]').forEach((el) => {
      const lang = (el.className.match(/language-([\w+#-]+)/) || [])[1];
      if (lang && hljs.getLanguage(lang)) hljs.highlightElement(el);
    });
    window.scrollTo(0, y);
    post({ type: 'toc', items: toc });
    post({ type: 'local-refs', count: localRefs });
  }

  function scrollToHeading(id) {
    const el = document.getElementById(id);
    if (el) el.scrollIntoView({ block: 'start' });
  }

  // In-page anchors are handled here; everything else is routed by the native navigation delegate.
  document.addEventListener('click', (e) => {
    const a = e.target.closest && e.target.closest('a[href]');
    if (!a) return;
    const href = a.getAttribute('href');
    if (href.startsWith('#')) {
      e.preventDefault();
      let id = href.slice(1);
      try { id = decodeURIComponent(id); } catch (_) {}
      scrollToHeading(id.toLowerCase());
    } else if (isRelative(href)) {
      e.preventDefault();          // the app opens it if it is a Markdown file inside the granted folder
      post({ type: 'link', href });
    }
  });

  // Windows/WebView2: the page covers the window, so file drops land here. Hand the files to the app, which opens the
  // Markdown ones as tabs. (On macOS drops are handled natively and window.chrome doesn't exist.)
  const wv = window.chrome && window.chrome.webview;
  if (wv && wv.postMessageWithAdditionalObjects) {
    const hasFiles = (e) => e.dataTransfer && Array.from(e.dataTransfer.types || []).includes('Files');
    window.addEventListener('dragover', (e) => { if (hasFiles(e)) { e.preventDefault(); e.dataTransfer.dropEffect = 'copy'; } });
    window.addEventListener('drop', (e) => {
      if (!hasFiles(e)) return;
      e.preventDefault();
      if (e.dataTransfer.files.length) wv.postMessageWithAdditionalObjects('files-dropped', e.dataTransfer.files);
    });
  }

  window.render = render;
  window.scrollToHeading = scrollToHeading;
  post({ type: 'ready' });
})();
