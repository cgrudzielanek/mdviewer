'use strict';
// Runs inside a sandboxed iframe (opaque origin, no network). The page sends the diagram text; we render it with
// Mermaid (securityLevel "strict") and report only the height back. Nothing else crosses the boundary.
(function () {
  const out = document.getElementById('out');
  let seq = 0;

  function reportHeight() {
    parent.postMessage({ type: 'mermaid-size', height: Math.ceil(document.documentElement.getBoundingClientRect().height) }, '*');
  }
  new ResizeObserver(() => requestAnimationFrame(reportHeight)).observe(out);

  async function draw(src, dark) {
    document.documentElement.classList.toggle('dark', dark);
    mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', theme: dark ? 'dark' : 'default' });
    const id = 'diagram' + (++seq);
    try {
      const { svg } = await mermaid.render(id, src);
      out.innerHTML = svg;
    } catch (e) {
      const el = document.getElementById(id) || document.getElementById('d' + id);
      if (el) el.remove();                      // Mermaid leaves its own error drawing in the document
      const box = document.createElement('div');
      box.className = 'error';
      box.textContent = 'Diagram error: ' + String((e && e.message) || 'invalid diagram').split('\n')[0].slice(0, 200);
      out.replaceChildren(box);
    }
    reportHeight();
  }

  window.addEventListener('message', (e) => {
    const m = e.data;
    if (e.source === parent && m && m.type === 'mermaid-draw' && typeof m.src === 'string' && m.src.length <= 200000) {
      draw(m.src, m.dark === true);
    }
  });
  parent.postMessage({ type: 'mermaid-ready' }, '*');
})();
