const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const base = path.resolve(__dirname, "../../Sources/LearningCore/Resources/Reader");
const scripts = [
  "vendor/marked.min.js",
  "vendor/marked-cjk-friendly.min.js",
  "vendor/purify.min.js",
  "vendor/turndown-7.2.2.js",
  "vendor/turndown-plugin-gfm-1.0.2.js",
  "selection-copy.js",
  "exercise-copy.js",
  "study-questions.js",
  "study-choices.js",
  "markdown.js",
];

function reader() {
  const dom = new JSDOM("<html><body><article></article></body></html>", {
    runScripts: "outside-only",
    url: "https://offline.test/",
  });
  for (const file of scripts) dom.window.eval(fs.readFileSync(path.join(base, file), "utf8"));
  return dom;
}

function article(window, markdown) {
  const target = window.document.querySelector("article");
  target.innerHTML = '<div class="prose exercise-prose">' + window.ReaderMarkdown.render(markdown) + "</div>";
  return target.firstElementChild;
}

function prepare(window, markdown) {
  const root = article(window, markdown);
  const questions = window.ReaderStudyQuestions.build(root, { includeUnanswered: true });
  window.ReaderExerciseCopy.enhance(root, true);
  return { root, questions };
}

const choiceFixture = `# 导论 练习

## 题目

### 1.

习近平新时代中国特色社会主义思想创立的时代背景包括哪些？

- **A.** ①②③
- **B.** ②④⑤
- **C.** ①②③⑤
- **D.** ①②③④⑤

### 2.

简述坚持党的全面领导的意义。

## 参考答案

### 第 1 题

**参考作答：D。**

对应表述：①②③④⑤。

### 第 2 题

**参考作答：略。**
`;

const multipleFixture = `# 多选

## 题目

### 1.

以下哪些项正确？

- **A.** 甲
- **B.** 乙
- **C.** 丙
- **D.** 丁

## 参考答案

### 第 1 题

**正确答案：A、C。**

对应表述：甲与丙。
`;

test("reads single letters and multi-letter answers", () => {
  const { answerLetters } = require(path.join(base, "study-choices.js"));
  assert.deepEqual(answerLetters("### 第 1 题\n\n**参考作答：D。**\n\n对应表述"), ["D"]);
  assert.deepEqual(answerLetters("**正确答案：A、C。**"), ["A", "C"]);
  assert.deepEqual(answerLetters("**答案：ACD**"), ["A", "C", "D"]);
  assert.deepEqual(answerLetters("答案：A\n解释"), ["A"]);
  assert.equal(answerLetters("参考作答：AB=5"), null);
  assert.equal(answerLetters("答案：A=5"), null);
  assert.equal(answerLetters("答案：A1"), null);
  assert.equal(answerLetters("没有答案"), null);
});

test("strips the reference letter line from the explanation", () => {
  const { explanation } = require(path.join(base, "study-choices.js"));
  assert.equal(explanation("### 第 1 题\n\n**参考作答：D。**\n\n对应表述：①②③④⑤。"), "对应表述：①②③④⑤。");
});

test("detects options and the correct labels in an exercise question", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, choiceFixture);
  try {
    const choice = dom.window.ReaderStudyChoices.detect(
      [root.querySelector("[data-study-question]")].concat([...root.querySelectorAll("[data-study-question]")]),
      questions[0].answer
    );
    assert.deepEqual(Array.from(choice.labels), ["A", "B", "C", "D"]);
    assert.deepEqual(Array.from(choice.correct), ["D"]);
    assert.equal(choice.multiple, false);
  } finally {
    dom.window.close();
  }
});

test("does not turn a calculation answer into a choice", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, `# 练习

## 题目

### 1.

求 $AB$ 的值。

- **A.** 条件甲
- **B.** 条件乙
- **C.** 条件丙
- **D.** 条件丁

## 参考答案

### 第 1 题

**参考作答：AB=5。**
`);
  try {
    const choice = dom.window.ReaderStudyChoices.detect(
      [...root.querySelectorAll("ul")],
      questions[0].answer
    );
    assert.equal(choice, null);
  } finally {
    dom.window.close();
  }
});

test("mounts inline choices and reports correct answers", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, choiceFixture);
  try {
    let opened = null;
    const view = dom.window.ReaderStudyChoices.mount(root, questions, {
      render: (value) => dom.window.ReaderMarkdown.render(value),
      openAnswer: (id) => { opened = id; },
    });
    const options = [...root.querySelectorAll(".choice-option")];
    assert.equal(options.length, 4);
    root.querySelectorAll(".choice-option input")[3].click();
    root.querySelector(".choice-submit").click();
    assert.match(root.querySelector(".choice-status").textContent, /回答正确/);
    assert.ok(options[3].classList.contains("is-correct"));
    assert.match(root.querySelector(".choice-explanation").textContent, /对应表述/);
    root.querySelector(".choice-full").click();
    assert.equal(opened, questions[0].id);
    view.dispose();
  } finally {
    dom.window.close();
  }
});

test("marks wrong options and redo restores the question", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, choiceFixture);
  try {
    dom.window.ReaderStudyChoices.mount(root, questions, { render: (value) => dom.window.ReaderMarkdown.render(value) });
    const options = [...root.querySelectorAll(".choice-option")];
    root.querySelectorAll(".choice-option input")[0].click();
    root.querySelector(".choice-submit").click();
    const status = root.querySelector(".choice-status");
    assert.match(status.textContent, /回答错误/);
    assert.match(status.textContent, /正确答案：D/);
    assert.ok(options[0].classList.contains("is-wrong"));
    assert.ok(options[3].classList.contains("is-correct"));
    root.querySelector(".choice-redo").click();
    assert.equal(root.querySelector(".choice-status"), null);
    assert.equal(options[0].classList.contains("is-wrong"), false);
    assert.equal(root.querySelector(".choice-submit").disabled, true);
  } finally {
    dom.window.close();
  }
});

test("supports multiple selection and requires the full correct set", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, multipleFixture);
  try {
    dom.window.ReaderStudyChoices.mount(root, questions, { render: (value) => dom.window.ReaderMarkdown.render(value) });
    const options = [...root.querySelectorAll(".choice-option")];
    root.querySelectorAll(".choice-option input")[0].click();
    root.querySelectorAll(".choice-option input")[2].click();
    root.querySelector(".choice-submit").click();
    assert.match(root.querySelector(".choice-status").textContent, /回答正确/);
    assert.equal(dom.window.ReaderStudyChoices.detect([], ""), null);
  } finally {
    dom.window.close();
  }
});

test("persists answers and shows every attempt after redo", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, choiceFixture);
  const w = dom.window;
  const memory = {};
  const store = { load: () => memory, save: (value) => Object.assign(memory, value) };
  const first = w.ReaderStudyChoices.mount(root, questions, {
    render: (value) => w.ReaderMarkdown.render(value), store
  });
  const second = root.querySelectorAll(".choice-option input")[1];
  second.click();
  root.querySelector(".choice-submit").click();
  let summary = first.summary();
  assert.equal(summary.answered, 1);
  assert.equal(memory[questions[0].id].length, 1);
  first.dispose();

  const restored = w.ReaderStudyChoices.mount(root, questions, {
    render: (value) => w.ReaderMarkdown.render(value), store
  });
  assert.equal(root.querySelector(".choice-status").textContent.includes("回答错误"), true);
  assert.equal(root.querySelector(".choice-actions").hidden, true);
  root.querySelector(".choice-redo").click();
  root.querySelectorAll(".choice-option input")[3].click();
  root.querySelector(".choice-submit").click();
  assert.equal(memory[questions[0].id].length, 2);
  assert.equal(root.querySelectorAll(".choice-history-row").length, 2);
  assert.equal(root.querySelector(".choice-status").textContent.includes("回答正确"), true);
  assert.match(root.querySelector(".choice-compare").textContent, /较上次进步：由错误变为正确/);
  assert.match(root.querySelectorAll(".choice-history-row")[0].textContent, /第 2 次/);
  assert.equal(restored.summary().results[0].attempts, 2);
  assert.match(restored.summary().results[0].comparison, /较上次进步/);
  restored.dispose();
  dom.window.close();
});

test("resetAll unlocks every question without clearing saved attempts", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, choiceFixture);
  const w = dom.window;
  const memory = {};
  const store = { load: () => memory, save: (value) => Object.assign(memory, value) };
  try {
    const view = w.ReaderStudyChoices.mount(root, questions, {
      render: (value) => w.ReaderMarkdown.render(value), store
    });
    root.querySelectorAll(".choice-option input")[1].click();
    root.querySelector(".choice-submit").click();
    assert.equal(memory[questions[0].id].length, 1);

    view.resetAll();
    assert.equal(memory[questions[0].id].length, 1);
    assert.equal(root.querySelector(".choice-status"), null);
    assert.equal(root.querySelector(".choice-submit").disabled, true);
    assert.equal(view.summary().answered, 0);

    root.querySelectorAll(".choice-option input")[3].click();
    root.querySelector(".choice-submit").click();
    assert.equal(memory[questions[0].id].length, 2);
    assert.equal(view.summary().answered, 1);
    assert.match(root.querySelector(".choice-compare").textContent, /较上次进步：由错误变为正确/);
    view.dispose();
  } finally {
    dom.window.close();
  }
});

test("multiple selection reports fewer wrong options without claiming correctness", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, multipleFixture);
  const w = dom.window;
  const memory = {};
  const store = { load: () => memory, save: (value) => Object.assign(memory, value) };
  try {
    w.ReaderStudyChoices.mount(root, questions, {
      render: (value) => w.ReaderMarkdown.render(value), store
    });
    const inputs = [...root.querySelectorAll(".choice-option input")];
    inputs[0].click();
    inputs[3].click();
    root.querySelector(".choice-submit").click();
    root.querySelector(".choice-redo").click();
    inputs[0].click();
    root.querySelector(".choice-submit").click();
    assert.match(root.querySelector(".choice-status").textContent, /回答错误/);
    assert.match(root.querySelector(".choice-compare").textContent, /误选减少 1 个/);
  } finally {
    dom.window.close();
  }
});

test("leaves non-choice questions unchanged", () => {
  const dom = reader();
  const { root, questions } = prepare(dom.window, choiceFixture);
  try {
    dom.window.ReaderStudyChoices.mount(root, questions, {});
    const second = root.querySelectorAll("[data-study-question]");
    assert.equal(second.length > 0, true);
    const secondId = questions[1].id;
    const nodes = [...root.querySelectorAll("[data-study-question]")].filter((node) => node.dataset.studyQuestion === secondId);
    assert.equal(nodes.some((node) => node.querySelector(".choice-option")), false);
    assert.equal(root.querySelectorAll(".choice-fieldset").length, 1);
  } finally {
    dom.window.close();
  }
});

test("collects all prior attempts matching a course question before mounting controls", () => {
  const dom = reader();
  try {
    const { root, questions } = prepare(dom.window, choiceFixture);
    const history = {
      [questions[0].id]: [{ selected: ["A"], correct: false, at: 10 }, { selected: ["D"], correct: true, at: 20 }],
      [questions[1].id]: [{ selected: ["A"], correct: false, at: 12 }],
    };
    const records = dom.window.ReaderStudyChoices.records(root, questions, { load: () => history });
    assert.equal(records.length, 1);
    assert.equal(records[0].attempts.length, 2);
    assert.equal(records[0].correct.join(""), "D");
    assert.equal(records[0].attempts[0].correct, false);
  } finally { dom.window.close(); }
});
