(function (root) {
  "use strict";

  var TEXT = { correct: "回答正确", wrong: "回答错误", complete: "看完整解析", redo: "重做", history: "作答记录" };

  function clean(value) {
    return String(value || "").replace(/\u00a0/g, " ").trim();
  }

  function pad2(value) {
    return String(value).padStart(2, "0");
  }

  function formatAttemptTime(at) {
    var date = new Date(Number(at));
    if (!Number.isFinite(date.getTime())) return "";
    return pad2(date.getMonth() + 1) + "-" + pad2(date.getDate()) + " " + pad2(date.getHours()) + ":" + pad2(date.getMinutes());
  }

  function wrongCount(attempt, correct) {
    return attempt.selected.filter(function (label) { return correct.indexOf(label) < 0; }).length;
  }

  function missingCount(attempt, correct) {
    return correct.filter(function (label) { return attempt.selected.indexOf(label) < 0; }).length;
  }

  function compareAttempts(previous, current, correct) {
    if (!previous || !current) return null;
    if (!previous.correct && current.correct) return { kind: "improved", text: "较上次进步：由错误变为正确" };
    if (previous.correct && !current.correct) return { kind: "regressed", text: "较上次退步：由正确变为错误" };
    if (previous.correct && current.correct) return { kind: "kept", text: "较上次保持正确" };
    var previousWrong = wrongCount(previous, correct), currentWrong = wrongCount(current, correct);
    if (currentWrong < previousWrong) return { kind: "improved", text: "较上次进步：误选减少 " + (previousWrong - currentWrong) + " 个" };
    if (currentWrong > previousWrong) return { kind: "regressed", text: "较上次退步：误选增加 " + (currentWrong - previousWrong) + " 个" };
    var previousMissing = missingCount(previous, correct), currentMissing = missingCount(current, correct);
    if (currentMissing < previousMissing) return { kind: "improved", text: "较上次进步：漏选减少 " + (previousMissing - currentMissing) + " 个" };
    if (currentMissing > previousMissing) return { kind: "regressed", text: "较上次退步：漏选增加 " + (currentMissing - previousMissing) + " 个" };
    return { kind: "same", text: "较上次仍为错误" };
  }

  function answerLetters(markdown) {
    var text = String(markdown || "");
    var match = text.match(/(?:参考(?:作答|答案)|正确答案|答案)\s*[：:]\s*\**\s*((?:[A-F](?:\s*(?:[、,，\/和]\s*|\s+))?)+)(?=\s*(?:[。.；;，,、）)]|\*\*|$))/m);
    if (!match) return null;
    var letters = (match[1].match(/[A-F]/g) || []).filter(function (label, index, all) {
      return all.indexOf(label) === index;
    });
    if (!letters.length || letters.length > 6) return null;
    return letters.sort();
  }

  function explanation(markdown) {
    var text = String(markdown || "").replace(/^\s*#{1,6}[^\n]*\n+/, "");
    text = text.replace(/\**\s*(?:参考(?:作答|答案)|正确答案|答案)\s*[：:]\s*\**\s*(?:[A-F]\s*[、,，\/和]?\s*)+\s*[。.]?\**/, "");
    return text.trim();
  }

  function optionLabel(node) {
    if (!node || !node.textContent) return null;
    var match = clean(node.textContent).match(/^([A-F])(?:[.．、:：])/);
    return match ? match[1] : null;
  }

  function detect(nodes, answerMarkdown) {
    var list = null;
    for (var index = 0; index < nodes.length; index += 1) {
      var node = nodes[index];
      if (!node || node.tagName !== "UL") continue;
      var items = Array.prototype.filter.call(node.children || [], function (child) {
        return child.tagName === "LI";
      });
      if (items.length < 2 || items.length > 6) continue;
      var labels = items.map(optionLabel);
      if (labels.some(function (label) { return !label; })) continue;
      if (new Set(labels).size !== labels.length) continue;
      if (list) return null;
      list = { node: node, items: items, labels: labels };
    }
    if (!list) return null;
    var correct = answerLetters(answerMarkdown);
    if (!correct || correct.some(function (label) { return list.labels.indexOf(label) < 0; })) return null;
    return {
      list: list.node,
      items: list.items,
      labels: list.labels,
      correct: correct,
      multiple: correct.length > 1
    };
  }

  function element(tag, className) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    return node;
  }

  function optionHTML(node) {
    var clone = node.cloneNode(true);
    var strong = clone.querySelector(":scope > strong, :scope > b");
    if (strong && /^[A-F][.．、:：]/.test(clean(strong.textContent))) {
      strong.remove();
    } else if (clone.firstChild && clone.firstChild.nodeType === 3) {
      clone.firstChild.textContent = clone.firstChild.textContent.replace(/^[A-F][.．、:：]\s*/, "");
    }
    return clone.innerHTML.trim();
  }

  function loadAttempts(store, id) {
    if (!store || typeof store.load !== "function") return [];
    var data = store.load() || {};
    return Array.isArray(data[id]) ? data[id] : [];
  }

  function saveAttempts(store, id, attempts) {
    if (!store || typeof store.load !== "function" || typeof store.save !== "function") return;
    var data = store.load() || {};
    data[id] = attempts;
    store.save(data);
  }

  function createView(item, choice, options) {
    var rows = [];
    var inputs = [];
    var attempts = loadAttempts(options.store, item.id).slice();
    var submitted = attempts.length > 0;
    var fieldset = element("fieldset", "choice-fieldset");
    fieldset.setAttribute("aria-label", "选择题选项");
    choice.items.forEach(function (node, index) {
      var label = choice.labels[index];
      var row = element("label", "choice-option");
      var input = document.createElement("input");
      input.type = choice.multiple ? "checkbox" : "radio";
      input.name = "choice-" + item.id;
      input.value = label;
      var letter = element("span", "choice-letter");
      letter.textContent = label;
      letter.setAttribute("aria-hidden", "true");
      var text = element("span", "choice-text");
      text.innerHTML = optionHTML(node);
      var mark = element("span", "choice-mark");
      mark.setAttribute("aria-hidden", "true");
      row.append(input, letter, text, mark);
      fieldset.appendChild(row);
      rows.push(row);
      inputs.push(input);
    });
    choice.list.parentNode.replaceChild(fieldset, choice.list);

    var actions = element("div", "choice-actions");
    var submit = element("button", "chip-btn choice-primary choice-submit");
    submit.type = "button";
    submit.textContent = "提交";
    submit.disabled = true;
    actions.appendChild(submit);
    fieldset.parentNode.insertBefore(actions, fieldset.nextSibling);

    var feedback = element("div", "choice-feedback");
    feedback.hidden = true;
    actions.parentNode.insertBefore(feedback, actions.nextSibling);

    fieldset.addEventListener("change", renderSelection);
    submit.addEventListener("click", submitAnswer);
    if (submitted) applySubmitted(attempts[attempts.length - 1]);

    function selected() {
      return inputs.filter(function (input) { return input.checked; }).map(function (input) { return input.value; });
    }

    function renderSelection() {
      rows.forEach(function (row, index) {
        row.classList.toggle("is-selected", inputs[index].checked);
      });
      submit.disabled = selected().length === 0;
    }

    function submitAnswer() {
      var chosen = selected();
      if (!chosen.length) return;
      var wrong = chosen.filter(function (label) { return choice.correct.indexOf(label) < 0; });
      var passed = wrong.length === 0 && chosen.length === choice.correct.length;
      var attempt = { selected: chosen, correct: passed, at: Date.now() };
      attempts.push(attempt);
      saveAttempts(options.store, item.id, attempts);
      submitted = true;
      applySubmitted(attempt);
      if (options.onAnswered) options.onAnswered(item, attempts.slice());
    }

    function applySubmitted(attempt) {
      inputs.forEach(function (input) {
        input.checked = attempt.selected.indexOf(input.value) >= 0;
        input.disabled = true;
      });
      rows.forEach(function (row, index) {
        var label = choice.labels[index];
        var isCorrect = choice.correct.indexOf(label) >= 0;
        var isSelected = attempt.selected.indexOf(label) >= 0;
        row.classList.add("is-locked");
        row.classList.toggle("is-selected", false);
        row.classList.toggle("is-correct", isCorrect);
        row.classList.toggle("is-wrong", isSelected && !isCorrect);
        row.classList.toggle("is-muted", !isCorrect && !isSelected);
      });
      actions.hidden = true;
      feedback.hidden = false;
      renderFeedback(attempt);
    }

    function renderFeedback(attempt) {
      feedback.replaceChildren();
      var status = element("p", "choice-status");
      status.classList.add(attempt.correct ? "is-correct" : "is-wrong");
      status.setAttribute("role", "status");
      status.textContent = attempt.correct
        ? TEXT.correct
        : TEXT.wrong + "，正确答案：" + choice.correct.join("");
      feedback.appendChild(status);

      if (attempts.length > 1) {
        var previous = attempts[attempts.length - 2];
        var comparison = compareAttempts(previous, attempt, choice.correct);
        if (comparison) {
          var compare = element("p", "choice-compare is-" + comparison.kind);
          compare.setAttribute("role", "status");
          compare.textContent = comparison.text + "（上次选择 " + previous.selected.join("、") + "，本次选择 " + attempt.selected.join("、") + "）";
          feedback.appendChild(compare);
        }
      }

      var text = explanation(item.answer || "");
      if (text && !/!\[/.test(text)) {
        var body = element("div", "choice-explanation");
        body.innerHTML = options && options.render ? options.render(text) : escape(text);
        feedback.appendChild(body);
        if (options && options.typeset) options.typeset([body]);
      }

      if (attempts.length > 1) {
        var history = element("div", "choice-history");
        var title = element("p", "choice-history-title");
        title.textContent = TEXT.history;
        history.appendChild(title);
        attempts.slice().reverse().forEach(function (entry, index) {
          var row = element("p", "choice-history-row");
          var time = formatAttemptTime(entry.at);
          row.textContent = "第 " + (attempts.length - index) + " 次" + (time ? "（" + time + "）" : "") + "：" + (entry.correct ? "正确" : "错误") +
            "，选择 " + entry.selected.join("、");
          history.appendChild(row);
        });
        feedback.appendChild(history);
      }

      var row = element("div", "choice-actions");
      var full = element("button", "chip-btn choice-full");
      full.type = "button";
      full.textContent = TEXT.complete;
      full.addEventListener("click", function () {
        if (options && options.openAnswer) options.openAnswer(item.id);
      });
      var redo = element("button", "chip-btn choice-redo");
      redo.type = "button";
      redo.textContent = TEXT.redo;
      redo.addEventListener("click", reset);
      if (options.openAnswer) row.append(full);
      row.append(redo);
      feedback.appendChild(row);
    }

    function reset() {
      submitted = false;
      feedback.hidden = true;
      feedback.replaceChildren();
      actions.hidden = false;
      inputs.forEach(function (input) {
        input.checked = false;
        input.disabled = false;
      });
      rows.forEach(function (row) {
        row.classList.remove("is-selected", "is-correct", "is-wrong", "is-muted", "is-locked");
      });
      submit.disabled = true;
    }

    function escape(value) {
      var node = document.createElement("div");
      node.textContent = value;
      return node.innerHTML;
    }

    return {
      id: item.id,
      reset: reset,
      summary: function () {
        var latest = attempts[attempts.length - 1];
        var previous = attempts.length > 1 ? attempts[attempts.length - 2] : null;
        var comparison = previous && latest ? compareAttempts(previous, latest, choice.correct) : null;
        return {
          id: item.id,
          label: item.label || "",
          request: item.request || "",
          selected: latest ? latest.selected : [],
          correct: choice.correct,
          answered: submitted,
          attempts: attempts.length,
          okay: !!(latest && latest.correct),
          previousOkay: previous ? !!(previous.correct) : null,
          comparison: comparison ? comparison.text : null
        };
      },
      dispose: function () {
        fieldset.removeEventListener("change", renderSelection);
        submit.removeEventListener("click", submitAnswer);
        if (fieldset.parentNode) fieldset.parentNode.replaceChild(choice.list, fieldset);
        if (actions.parentNode) actions.parentNode.removeChild(actions);
        if (feedback.parentNode) feedback.parentNode.removeChild(feedback);
      }
    };
  }

  function records(article, items, store) {
    return items.flatMap(item => {
      const attempts = loadAttempts(store, item.id);
      if (!attempts.length) return [];
      const nodes = [...article.querySelectorAll("[data-study-question]")].filter(node => node.dataset.studyQuestion === item.id);
      const choice = detect(nodes, item.answer);
      if (!choice) return [];
      const valid = attempts.filter(attempt => Number.isFinite(attempt.at)
        && Array.isArray(attempt.selected) && attempt.selected.length > 0
        && attempt.selected.every(label => choice.labels.includes(label))
        && attempt.correct === (attempt.selected.length === choice.correct.length && choice.correct.every(label => attempt.selected.includes(label))));
      return valid.length ? [{id: item.id, label: item.label, question: item.question, answer: item.answer, correct: choice.correct, attempts: valid}] : [];
    });
  }

  function mount(article, items, options) {
    if (!article || !items || !items.length) {
      return { dispose: function () {}, summary: function () { return { total: 0, answered: 0, results: [] }; } };
    }
    var groups = new Map();
    article.querySelectorAll("[data-study-question]").forEach(function (node) {
      var id = node.dataset ? node.dataset.studyQuestion : node.getAttribute("data-study-question");
      if (!id) return;
      if (!groups.has(id)) groups.set(id, []);
      groups.get(id).push(node);
    });
    var views = [];
    items.forEach(function (item) {
      if (!item || !item.id) return;
      var choice = detect(groups.get(item.id) || [], item.answer || "");
      if (!choice) return;
      views.push(createView(item, choice, options || {}));
    });
    return {
      summary: function () {
        var results = views.map(function (view) { return view.summary(); });
        return {
          total: results.length,
          answered: results.filter(function (result) { return result.answered; }).length,
          results: results
        };
      },
      resetAll: function () {
        views.forEach(function (view) { view.reset(); });
      },
      dispose: function () {
        views.forEach(function (view) { view.dispose(); });
      }
    };
  }

  var api = { answerLetters: answerLetters, explanation: explanation, detect: detect, records: records, mount: mount };
  root.ReaderStudyChoices = api;
  if (typeof module === "object" && module.exports) module.exports = api;
})(typeof window !== "undefined" ? window : globalThis);
