(function (root) {
  "use strict";

  function closestIndex(containerTop, containerBottom, blocks) {
    if (!blocks || !blocks.length) return -1;
    const center = (containerTop + containerBottom) / 2;
    let index = -1;
    let distance = Infinity;
    blocks.forEach((block, position) => {
      const middle = (Math.max(block.top, containerTop) + Math.min(block.bottom, containerBottom)) / 2;
      const value = Math.abs(middle - center);
      if (value < distance) {
        distance = value;
        index = position;
      }
    });
    return index;
  }

  function clear(article) {
    if (!article) return;
    article.querySelectorAll(".prose .focus-current").forEach((node) => node.classList.remove("focus-current"));
  }

  function update(article, enabled) {
    if (!article || !enabled) {
      clear(article);
      return -1;
    }
    const prose = article.querySelector(".prose");
    if (!prose) {
      clear(article);
      return -1;
    }
    const nodes = [...prose.children].filter((node) => !["SCRIPT", "STYLE"].includes(node.tagName));
    if (!nodes.length) {
      clear(article);
      return -1;
    }
    const container = article.getBoundingClientRect();
    const blocks = nodes.map((node) => node.getBoundingClientRect());
    const index = closestIndex(container.top, container.bottom, blocks);
    if (index < 0) return -1;
    const current = prose.querySelector(".focus-current");
    if (current === nodes[index]) return index;
    nodes.forEach((node, position) => node.classList.toggle("focus-current", position === index));
    return index;
  }

  const api = { update, clear, closestIndex };
  root.ReaderFocusReading = api;
  if (typeof module === "object" && module.exports) module.exports = api;
})(typeof window !== "undefined" ? window : globalThis);
