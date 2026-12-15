(function(root) {
  'use strict';

  // 原生选区按文本 run 绘制，公式处会断缝、颜色也会变浅。
  // 这里把选区矩形按行合并后统一绘制，文字与公式得到同一块高亮。
  let article = null;
  let layer = null;
  let scheduled = false;

  function mathAncestor(node) {
    return (node.nodeType === 1 ? node : node.parentElement)?.closest('.math-source');
  }

  function intersects(node, range) {
    try { return range.intersectsNode(node); } catch { return false; }
  }

  function merge(rects) {
    // 最大矩形作为整行锚点；公式覆盖层的较小矩形只扩展横向范围，
    // 不改变行高，避免公式下方出现额外色块。
    const groups = [];
    const sorted = rects.slice().sort((a, b) =>
      a.top - b.top || b.width * b.height - a.width * a.height);
    for (const rect of sorted) {
      const center = (rect.top + rect.bottom) / 2;
      let group = null;
      for (let index = Math.max(0, groups.length - 4); index < groups.length; index++) {
        const item = groups[index];
        if (Math.min(item.bottom, rect.bottom) > Math.max(item.top, rect.top) &&
            Math.abs(item.center - center) < Math.max(item.height, rect.height) * 0.8) {
          group = item;
          break;
        }
      }
      if (!group) {
        groups.push({ center, top: rect.top, bottom: rect.bottom, height: rect.height,
                      left: rect.left, right: rect.right });
      } else {
        group.left = Math.min(group.left, rect.left);
        group.right = Math.max(group.right, rect.right);
      }
    }
    return groups.map(item => ({
      left: item.left,
      top: item.top,
      width: item.right - item.left,
      height: item.bottom - item.top
    }));
  }

  function selectionRects() {
    const selection = document.getSelection();
    if (!article || !selection?.rangeCount || selection.isCollapsed) return [];
    const selected = selection.getRangeAt(0);
    if (!article.contains(selected.commonAncestorContainer)) return [];
    const range = selected.cloneRange();
    const first = mathAncestor(range.startContainer);
    const last = mathAncestor(range.endContainer);
    if (first) range.setStartBefore(first);
    if (last) range.setEndAfter(last);
    const rects = [];
    for (const rect of range.getClientRects()) {
      if (rect.width > 0 && rect.height > 0) rects.push(rect);
    }
    return merge(rects);
  }

  function paint() {
    scheduled = false;
    if (!layer) {
      layer = document.createElement('div');
      layer.id = 'reader-selection-layer';
      layer.setAttribute('aria-hidden', 'true');
      document.body.append(layer);
    }
    const rects = selectionRects();
    layer.replaceChildren();
    if (!rects.length) {
      layer.style.display = 'none';
      document.documentElement.classList.remove('reader-custom-selection');
      return;
    }
    layer.style.display = 'block';
    document.documentElement.classList.add('reader-custom-selection');
    for (const rect of rects) {
      const block = document.createElement('div');
      block.className = 'reader-selection-block';
      block.style.cssText = 'position:fixed;left:' + rect.left + 'px;top:' + (rect.top - 1) +
        'px;width:' + rect.width + 'px;height:' + (rect.height + 2) + 'px;';
      layer.append(block);
    }
  }

  function refresh() {
    if (scheduled) return;
    scheduled = true;
    requestAnimationFrame(paint);
  }

  function bind(scope) {
    article = scope || document.getElementById('article') || document.body;
    document.addEventListener('selectionchange', refresh);
    document.addEventListener('scroll', refresh, true);
    window.addEventListener('resize', refresh);
  }

  root.ReaderSelectionHighlight = { bind, refresh };
})(window);
