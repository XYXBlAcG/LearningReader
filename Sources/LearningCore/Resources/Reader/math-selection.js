(function(root) {
  'use strict';

  // MathJax 的 SVG/CHTML 公式没有可选文字，原生拖选会在公式处断开。
  // 在公式上覆盖一层透明的真实文本，让选区连续；复制时仍由
  // selection-copy.js 还原为原始 LaTeX。
  function label(node) {
    const mml = node.querySelector('mjx-assistive-mml');
    let text = (mml?.textContent || '').replace(/\s+/g, ' ').trim();
    if (!text) {
      text = (node.dataset.mathSource || node.textContent || '')
        .replace(/^\$\$?|\$\$?$/g, '')
        .replace(/\\[a-zA-Z]+/g, ' ')
        .replace(/[{}]/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();
    }
    return text || ' ';
  }

  function decorate(scope) {
    if (!scope?.querySelectorAll) return;
    for (const node of scope.querySelectorAll('.math-source')) {
      if (!node.querySelector('mjx-container')) continue;
      for (const old of node.querySelectorAll(':scope > .math-select-layer')) old.remove();
      const layer = document.createElement('span');
      layer.className = 'math-select-layer';
      layer.setAttribute('aria-hidden', 'true');
      layer.textContent = label(node);
      node.append(layer);
    }
  }

  function decorateAll(nodes) {
    if (!nodes) return;
    for (const node of nodes) decorate(node);
  }

  root.ReaderMathSelection = { decorate, decorateAll };
})(window);
