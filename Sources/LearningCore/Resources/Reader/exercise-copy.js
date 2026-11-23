(function (root) {
  "use strict";

  function tag(node) {
    return String(node && node.tagName || "").toUpperCase();
  }

  function isHeading(node) {
    return /^H[1-6]$/.test(tag(node));
  }

  function isReferenceHeading(node) {
    return isHeading(node) && /^参考(?:答案|解答|解析)/.test(String(node.textContent || "").trim());
  }

  function listItems(node) {
    return Array.from(node.children || []).filter((child) => tag(child) === "LI");
  }

  function questionLabel(value) {
    const text = String(value || "").trim();
    const numbered = text.match(/^第\s*(\d+)\s*题$/);
    if (numbered) return { key: "#" + Number(numbered[1]), number: Number(numbered[1]), display: "第 " + Number(numbered[1]) + " 题" };
    const plain = text.match(/^(\d+)(?:[（(]\d+[）)])?(?:[.．、](?:\s+.*)?|\s*)$/);
    if (plain) return { key: "#" + Number(plain[1]), number: Number(plain[1]), display: "第 " + Number(plain[1]) + " 题" };
    const labeled = text.match(/^([A-Za-z]{1,4}\d{1,3})(?:\s*[（(][^）)]*[）)])?$/);
    if (labeled) {
      const key = labeled[1].toUpperCase();
      return { key, number: null, display: key };
    }
    return null;
  }

  function referenceScopeEnd(children, index, level) {
    for (let cursor = index + 1; cursor < children.length; cursor += 1) {
      const node = children[cursor];
      if (isHeading(node) && Number(node.tagName[1]) <= level) return cursor;
    }
    return children.length;
  }

  function questionRanges(nodes, requireReference = true, options = {}) {
    const children = Array.from(nodes || []);
    if (requireReference && !children.some(isReferenceHeading)) return [];
    const answersOnly = options.answers === true;
    const references = [];
    const nextReference = new Array(children.length + 1).fill(children.length);
    for (let index = children.length - 1; index >= 0; index -= 1) {
      nextReference[index] = isReferenceHeading(children[index]) ? index : nextReference[index + 1];
      if (isReferenceHeading(children[index])) references.push(index);
    }
    references.reverse();
    const answerEnds = new Map(references.map((index) => [index, referenceScopeEnd(children, index, Number(children[index].tagName[1]))]));
    const ranges = [];
    let inAnswer = false;
    let answerLevel = 0;
    let scopeEnd = children.length;
    for (let listIndex = 0; listIndex < children.length; listIndex += 1) {
      const list = children[listIndex];
      if (isHeading(list)) {
        const level = Number(list.tagName[1]);
        if (isReferenceHeading(list)) {
          inAnswer = true;
          answerLevel = level;
          scopeEnd = answerEnds.get(listIndex) ?? children.length;
          continue;
        }
        if (inAnswer && level <= answerLevel) inAnswer = false;
      }
      if (answersOnly !== inAnswer) continue;
      const limit = answersOnly ? scopeEnd : nextReference[listIndex];
      if (listIndex >= limit) continue;
      const headingLabel = isHeading(list) ? questionLabel(list.textContent) : null;
      if (headingLabel) {
        let endIndex = listIndex + 1;
        while (endIndex < limit && !(isHeading(children[endIndex]) && tag(children[endIndex]) <= tag(list))) endIndex += 1;
        ranges.push({ listIndex, itemIndex: null, endIndex, key: headingLabel.key, number: headingLabel.number, display: headingLabel.display });
        listIndex = endIndex - 1;
        continue;
      }
      if (tag(list) !== "OL") continue;
      const items = listItems(list);
      if (!items.length) continue;
      let endIndex = listIndex + 1;
      while (endIndex < limit) {
        const nextTag = tag(children[endIndex]);
        if (nextTag === "OL" || nextTag === "HR" || /^H[1-6]$/.test(nextTag)) break;
        endIndex += 1;
      }
      const start = Number(list.getAttribute && list.getAttribute("start")) || 1;
      items.forEach((_, itemIndex) => {
        const isFinalItem = itemIndex === items.length - 1;
        const number = start + itemIndex;
        ranges.push({
          listIndex,
          itemIndex,
          endIndex: isFinalItem ? endIndex : listIndex + 1,
          key: "#" + number,
          number,
          display: "第 " + number + " 题",
        });
      });
    }
    return ranges;
  }

  function cleanSource(value) {
    return String(value || "").replace(/\u00a0/g, " ").trim();
  }

  function sourceText(node) {
    if (!node) return "";
    if(node.classList?.contains('checkpoint'))return '';
    const formula=node.getAttribute?.('data-math-source');
    if(formula!==null&&formula!==undefined)return formula;
    if(node.classList?.contains('math-select-anchor'))return '';
    if (tag(node) === "OL" || tag(node) === "UL") return Array.from(node.children || []).map(sourceText).join("\n");
    if (tag(node) === "BR") return "\n";
    if (!node.childNodes) return String(node.textContent || "");
    return Array.from(node.childNodes).map((child) => {
      if (child.nodeType === 3) return child.nodeValue || "";
      return sourceText(child);
    }).join("");
  }

  function questionSource(nodes, range) {
    const children = Array.from(nodes || []);
    const list = children[range.listIndex];
    const item = range.itemIndex === null ? list : listItems(list)[range.itemIndex];
    const blocks = [item];
    if (range.endIndex > range.listIndex + 1) {
      blocks.push(...children.slice(range.listIndex + 1, range.endIndex));
    }
    return blocks.map((block) => cleanSource(sourceText(block))).filter(Boolean).join("\n\n");
  }

  const SUBQUESTION = "(?:\\([a-hA-H]\\)|\\([1-9][0-9]*\\)|（[a-hA-H]）|（[1-9][0-9]*）)";

  function label(marker, breakBefore) {
    const lineBreak = breakBefore ? '<br class="subquestion-break">' : "";
    return lineBreak + '<span class="subquestion-label">' + marker + "</span>";
  }

  function formatSubquestions(markdown) {
    const atQuestionStart = new RegExp("^(\\s*\\d+\\.\\s+)(" + SUBQUESTION + ")(?=\\s|$)");
    const atLineStart = new RegExp("^(\\s*)(" + SUBQUESTION + ")(?=\\s|$)");
    const afterSeparator = new RegExp("[；;]\\s*(" + SUBQUESTION + ")(?=\\s|$)", "g");
    return String(markdown || "").split("\n").map((line) => {
      let formatted = line.replace(atQuestionStart, (_, prefix, marker) => prefix + label(marker, false));
      if (formatted === line) {
        formatted = line.replace(atLineStart, (_, prefix, marker) => prefix + label(marker, true));
      }
      return formatted.replace(afterSeparator, (_, marker) => label(marker, true));
    }).join("\n");
  }

  async function copyText(text, clipboard) {
    await clipboard.writeText(text);
  }

  function fallbackCopy(text, document) {
    const input = document.createElement("textarea");
    input.value = text;
    input.setAttribute("readonly", "");
    input.style.position = "fixed";
    input.style.opacity = "0";
    document.body.appendChild(input);
    input.select();
    const copied = document.execCommand("copy");
    input.remove();
    if (!copied) throw new Error("copy failed");
  }

  function setState(button, text, state, view) {
    if(button.classList.contains("question-action")){view.ReaderIOSPresentation.actionIcon(button,state)}else{button.textContent = text;}
    button.dataset.state = state;
    view.setTimeout(() => {
      if(button.classList.contains("question-action")){view.ReaderIOSPresentation.actionIcon(button,"copy")}else{button.textContent="⧉";}
      delete button.dataset.state;
    }, 1400);
  }

  function enhance(rootElement, enabled) {
    if (!enabled) return;
    const document = rootElement.ownerDocument;
    const view = document.defaultView;
    const children = Array.from(rootElement.children);
    rootElement.querySelectorAll(".subquestion-label").forEach((label) => {
      const paragraph = label.closest("p");
      if (paragraph && paragraph.parentElement === rootElement) {
        paragraph.classList.add("subquestion-row");
      }
    });
    questionRanges(children).forEach((range) => {
      const list = children[range.listIndex];
      const item = range.itemIndex === null ? list : listItems(list)[range.itemIndex];
      if (range.itemIndex !== null) list.classList.add("question-list");
      else item.classList.add("question-heading");
      item.classList.add("question-item");
      if (range.endIndex > range.listIndex + 1) {
        item.classList.add("question-item-with-continuation");
      }
      const source = questionSource(children, range);
      const button = document.createElement("button");
      button.type = "button";
      button.className = "question-copy";
      button.textContent = "⧉";
      button.setAttribute("aria-label", "复制完整题干和公式");
      button.addEventListener("click", async () => {
        try {
          if (view.navigator.clipboard && view.navigator.clipboard.writeText) {
            await copyText(source, view.navigator.clipboard);
          } else {
            fallbackCopy(source, document);
          }
          setState(button, "✓", "success", view);
        } catch {
          setState(button, "!", "error", view);
        }
      });
      item.insertBefore(button, item.firstChild);
    });
  }

  const api = { copyText, enhance, formatSubquestions, questionRanges, questionLabel, isReferenceHeading, questionSource };
  root.ReaderExerciseCopy = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof window === "undefined" ? globalThis : window);
