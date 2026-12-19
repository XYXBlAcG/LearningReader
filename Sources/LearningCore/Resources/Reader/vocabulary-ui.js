(function (root) {
  "use strict";

  const EXCLUDED = '.glossary-term,.vocab-term,[data-glossary-ignore],label,summary,[role="option"]';
  const CLASS_NAME = "vocab-term";

  function validEntries(library) {
    const entries = Array.isArray(library?.entries) ? library.entries : [];
    return entries.filter(entry => entry
      && typeof entry.id === "string" && entry.id.length > 0
      && typeof entry.term === "string" && entry.term.length > 0);
  }

  function buildMatcher(library) {
    const terms = validEntries(library).map(entry => {
      const variants = Array.isArray(entry.variants)
        ? entry.variants.filter(value => typeof value === "string" && value.length > 0)
        : [];
      return { id: entry.id, term: entry.term, aliases: variants };
    });
    return window.ReaderGlossaryCore.createMatcher({ version: 1, terms });
  }

  function ranges(article, matcher) {
    if (!article || !matcher || !window.ReaderTextMap) return [];
    const result = [];
    for (const run of window.ReaderTextMap.collect(article, { extraExcluded: EXCLUDED })) {
      for (const match of matcher.find(run.text)) {
        result.push({
          start: run.start + match.start,
          end: run.start + match.start + match.length,
          ids: match.ids,
        });
      }
    }
    return result;
  }

  function mount(article, { library, onPresent = null } = {}) {
    if (!article || !window.ReaderTextMap || !window.ReaderGlossaryCore) {
      return { dispose() {} };
    }
    const entries = validEntries(library);
    if (!entries.length) return { dispose() {} };

    let matcher;
    try {
      matcher = buildMatcher(library);
    } catch (error) {
      console.warn("词汇表标注初始化失败：", error);
      return { dispose() {} };
    }

    const interactive = typeof onPresent === "function";
    const nodeIntervals = new Map();
    const firstSeen = new Set();
    try {
      for (const run of window.ReaderTextMap.collect(article, { extraExcluded: EXCLUDED })) {
        for (const match of matcher.find(run.text)) {
          const id = match.ids[0];
          if (!id) continue;
          const matchStart = match.start;
          const matchEnd = match.start + match.length;
          let firstPart = !firstSeen.has(id);
          if (firstPart) firstSeen.add(id);
          for (const part of run.nodes) {
            if (!part.node || part.node.nodeType !== 3) continue;
            const start = Math.max(matchStart, part.start) - part.start;
            const end = Math.min(matchEnd, part.end) - part.start;
            if (end <= start) continue;
            let list = nodeIntervals.get(part.node);
            if (!list) { list = []; nodeIntervals.set(part.node, list); }
            list.push({ start, end, id, tabIndex: firstPart ? 0 : -1 });
            firstPart = false;
          }
        }
      }

      for (const [node, intervals] of nodeIntervals) {
        intervals.sort((a, b) => b.start - a.start || b.end - a.end);
        for (const interval of intervals) {
          const start = Math.max(0, Math.min(interval.start, node.data.length));
          const end = Math.max(start, Math.min(interval.end, node.data.length));
          if (end <= start) continue;
          let middle = start === 0 ? node : node.splitText(start);
          if (end - start < middle.data.length) middle.splitText(end - start);
          const span = document.createElement("span");
          span.className = CLASS_NAME;
          span.dataset.vocabId = interval.id;
          if (interactive) {
            span.setAttribute("role", "button");
            span.setAttribute("aria-haspopup", "dialog");
            span.tabIndex = interval.tabIndex;
          }
          middle.parentNode.insertBefore(span, middle);
          span.appendChild(middle);
        }
      }
    } catch (error) {
      console.warn("词汇表标注失败：", error);
      removeMarks();
      return { dispose() {} };
    }

    let pointer = null;
    let disposed = false;

    function activate(event) {
      if (event.type !== "keydown" && event.type !== "click") return;
      const target = event.target;
      if (!target || typeof target.closest !== "function") return;
      const term = target.closest("." + CLASS_NAME);
      if (!term || !article.contains(term)) return;
      if (term.closest('label, summary, a, button, [role="option"]')) return;
      const selection = window.getSelection?.();
      if (selection && !selection.isCollapsed) return;
      if (event.type === "keydown") {
        if (!["Enter", " "].includes(event.key)) return;
      } else if (event.type === "click") {
        if (pointer && Math.hypot(event.clientX - pointer.x, event.clientY - pointer.y) > 8) {
          pointer = null;
          return;
        }
        pointer = null;
      }
      event.preventDefault();
      event.stopPropagation();
      const id = term.dataset.vocabId;
      if (!id) return;
      onPresent([id], term);
    }

    function rememberPointer(event) {
      pointer = { x: event.clientX, y: event.clientY };
    }

    function removeMarks() {
      for (const span of [...article.querySelectorAll("." + CLASS_NAME)]) {
        const parent = span.parentNode;
        if (!parent) continue;
        while (span.firstChild) parent.insertBefore(span.firstChild, span);
        parent.removeChild(span);
      }
      if (article.querySelector("." + CLASS_NAME) === null) article.normalize();
    }

    if (interactive) {
      article.addEventListener("click", activate);
      article.addEventListener("keydown", activate);
      article.addEventListener("pointerdown", rememberPointer);
    }

    return {
      dispose() {
        if (disposed) return;
        disposed = true;
        if (interactive) {
          article.removeEventListener("click", activate);
          article.removeEventListener("keydown", activate);
          article.removeEventListener("pointerdown", rememberPointer);
        }
        pointer = null;
        removeMarks();
      },
    };
  }

  root.ReaderVocabularyUI = { ranges, mount };
})(typeof window === "undefined" ? globalThis : window);
