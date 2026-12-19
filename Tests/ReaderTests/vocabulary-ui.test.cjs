const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const root = path.resolve(__dirname, "../../Sources/LearningCore/Resources/Reader");

function setup() {
  const dom = new JSDOM('<main id="article"></main>', { runScripts: "outside-only", url: "https://offline.test/" });
  for (const file of [
    "vendor/marked.min.js", "vendor/marked-cjk-friendly.min.js", "vendor/purify.min.js",
    "vendor/turndown-7.2.2.js", "vendor/turndown-plugin-gfm-1.0.2.js",
    "selection-copy.js", "markdown.js", "text-map.js", "glossary-core.js", "glossary-ui.js",
    "vocabulary-ui.js",
  ]) {
    dom.window.eval(fs.readFileSync(path.join(root, file), "utf8"));
  }
  return dom;
}

const library = {
  schemaVersion: 1,
  entries: [
    { id: "take-on", term: "take on", variants: ["take on", "takes on", "took on"], meaning: "承担；呈现。", usage: "take on + 名词。" },
    { id: "run-out-of", term: "run out of", variants: ["run out of", "ran out of"], meaning: "用完，耗尽。", usage: "" },
    { id: "run", term: "run", variants: ["run"], meaning: "跑；运行。", usage: "" },
  ],
};

function click(w, element, x = 10, y = 10) {
  element.dispatchEvent(new w.MouseEvent("click", { bubbles: true, cancelable: true, clientX: x, clientY: y }));
}

test("reader entry points load vocabulary scripts after glossary-ui and before app.js", () => {
  const html = fs.readFileSync(path.join(root, "index.html"), "utf8");
  const scripts = [...html.matchAll(/<script src="\/reader\/([^"]+)"/g)].map(match => match[1]);
  assert.ok(scripts.includes("vocabulary-ui.js"));
  assert.ok(scripts.indexOf("glossary-ui.js") < scripts.indexOf("vocabulary-ui.js"));
  assert.ok(scripts.indexOf("vocabulary-ui.js") < scripts.indexOf("app.js"));
  assert.match(html, /\/reader\/vocabulary\.css/);
  assert.match(fs.readFileSync(path.join(root, "data-source.js"), "utf8"), /vocabularyUrl\(\)/);
  assert.match(fs.readFileSync(path.join(root, "vocabulary.css"), "utf8"), /text-decoration:underline/);
});

test("matches variants case-insensitively, respects ASCII boundaries and longest match", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = w.ReaderMarkdown.render(
      "We must TAKE ON the work. She takes on more. They ran out of time. Running fast, run now, run out of time."
    );
    const before = article.textContent;
    let seen = [];
    const view = await w.ReaderVocabularyUI.mount(article, { library, onPresent: ids => seen.push(ids) });
    const marks = [...article.querySelectorAll(".vocab-term")];
    assert.deepEqual(marks.map(node => node.textContent), [
      "TAKE ON", "takes on", "ran out of", "run", "run out of",
    ]);
    assert.ok(marks.every(node => node.dataset.vocabId && node.getAttribute("role") === "button"));
    assert.equal(marks[0].tabIndex, 0);
    assert.equal(marks[1].tabIndex, -1);
    assert.equal(article.textContent, before);
    click(w, marks[0]);
    assert.deepEqual(seen.map(ids => [...ids]), [["take-on"]]);
    view.dispose();
    assert.equal(article.querySelectorAll(".vocab-term").length, 0);
    assert.equal(article.textContent, before);
  } finally { dom.window.close(); }
});

test("spans inline emphasis while preserving text and skipping excluded content", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = w.ReaderMarkdown.render(
      "# Take on\n\nTake **on** the challenge.\n\n`take on` [take on](x.md)\n\n$take on$\n\n<span data-glossary-ignore>take on</span>"
    );
    const before = article.textContent;
    const view = await w.ReaderVocabularyUI.mount(article, { library });
    const marks = [...article.querySelectorAll(".vocab-term")];
    assert.equal(marks.map(node => node.textContent).join(""), "Take on");
    assert.equal(article.querySelector("h1 .vocab-term,code .vocab-term,a .vocab-term,[data-math-source] .vocab-term,[data-glossary-ignore] .vocab-term"), null);
    assert.equal(article.textContent, before);
    assert.ok(w.ReaderSelectionCopy.nodesMarkdown([article]).includes("Take **on**"));
    view.dispose();
  } finally { dom.window.close(); }
});

test("does not nest inside existing glossary terms and leaves them untouched", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = '<p>See <span class="glossary-term" data-term-ids="[&quot;g&quot;]" role="button" tabindex="0">take on</span> now, then take on more.</p>';
    const view = await w.ReaderVocabularyUI.mount(article, { library });
    assert.equal(article.querySelector(".glossary-term .vocab-term, .vocab-term .glossary-term"), null);
    assert.equal(article.querySelectorAll(".glossary-term").length, 1);
    assert.deepEqual([...article.querySelectorAll(".vocab-term")].map(node => node.textContent), ["take on"]);
    view.dispose();
    assert.equal(article.querySelectorAll(".glossary-term").length, 1);
  } finally { dom.window.close(); }
});

test("activates with keyboard, ignores selection and pointer drag, and disposes listeners", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = "<p>take on it</p>";
    const presented = [];
    const view = await w.ReaderVocabularyUI.mount(article, { library, onPresent: ids => presented.push(ids) });
    const mark = article.querySelector(".vocab-term");
    assert.ok(mark);
    mark.dispatchEvent(new w.KeyboardEvent("keydown", { key: "Enter", bubbles: true, cancelable: true }));
    mark.dispatchEvent(new w.KeyboardEvent("keydown", { key: " ", bubbles: true, cancelable: true }));
    mark.dispatchEvent(new w.KeyboardEvent("keydown", { key: "a", bubbles: true, cancelable: true }));
    assert.deepEqual(presented.map(ids => [...ids]), [["take-on"], ["take-on"]]);

    const range = w.document.createRange();
    range.selectNodeContents(mark);
    const selection = w.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    click(w, mark);
    assert.equal(presented.length, 2);
    selection.removeAllRanges();

    article.dispatchEvent(new w.MouseEvent("pointerdown", { bubbles: true, clientX: 10, clientY: 10 }));
    click(w, mark, 30, 30);
    assert.equal(presented.length, 2);
    article.dispatchEvent(new w.MouseEvent("pointerdown", { bubbles: true, clientX: 10, clientY: 10 }));
    click(w, mark, 12, 12);
    assert.equal(presented.length, 3);

    view.dispose();
    click(w, mark);
    assert.equal(presented.length, 3);
    assert.equal(article.querySelectorAll(".vocab-term").length, 0);
  } finally { dom.window.close(); }
});

test("text-map and glossary consumers still see vocabulary text without double-marking", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = "<p>take on it</p>";
    const vocabView = await w.ReaderVocabularyUI.mount(article, { library, onPresent: () => {} });
    const runs = w.ReaderTextMap.collect(article, { math: "token" });
    assert.equal(runs.map(run => run.text).join(""), "take on it");
    const glossaryLibrary = {
      version: 1,
      terms: [{ id: "g", term: "take on", aliases: [], subject: "英语", body: "承担。", notes: [], related: [] }],
    };
    const glossaryView = await w.ReaderGlossaryUI.mount(article, { library: glossaryLibrary, mode: "all" });
    assert.equal(article.querySelectorAll(".glossary-term").length, 0);
    assert.equal(article.querySelectorAll(".glossary-term .vocab-term, .vocab-term .glossary-term").length, 0);
    assert.equal(article.querySelectorAll(".vocab-term").length, 1);
    assert.equal(article.textContent, "take on it");
    glossaryView.dispose();
    vocabView.dispose();
    assert.equal(article.textContent, "take on it");
  } finally { dom.window.close(); }
});

test("static rendering without onPresent stays non-interactive", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = "<p>take on it</p>";
    const view = await w.ReaderVocabularyUI.mount(article, { library });
    const mark = article.querySelector(".vocab-term");
    assert.ok(mark);
    assert.equal(mark.getAttribute("role"), null);
    assert.equal(mark.getAttribute("aria-haspopup"), null);
    assert.equal(mark.hasAttribute("tabindex"), false);
    click(w, mark);
    view.dispose();
    assert.equal(article.querySelectorAll(".vocab-term").length, 0);
  } finally { dom.window.close(); }
});

test("skips labels and option rows and never intercepts clicks inside them", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = '<label>take on <input type="checkbox"></label><summary>take on</summary><div role="option">take on</div><p>take on it</p>';
    let clicks = 0;
    article.addEventListener("click", () => { clicks += 1; });
    const presented = [];
    const view = await w.ReaderVocabularyUI.mount(article, { library, onPresent: ids => presented.push(ids) });
    assert.equal(article.querySelectorAll(".vocab-term").length, 1);
    assert.ok(article.querySelector("p .vocab-term"));
    assert.equal(article.querySelector("label .vocab-term, summary .vocab-term, [role='option'] .vocab-term"), null);
    const input = article.querySelector("input");
    const clickEvent = new w.MouseEvent("click", { bubbles: true, cancelable: true, clientX: 10, clientY: 10 });
    input.dispatchEvent(clickEvent);
    assert.equal(clickEvent.defaultPrevented, false);
    assert.deepEqual(presented, []);
    view.dispose();
  } finally { dom.window.close(); }
});

test("empty, malformed and unknown libraries are no-ops without throwing", async () => {
  const dom = setup();
  try {
    const w = dom.window;
    const article = w.document.getElementById("article");
    article.innerHTML = "<p>take on it</p>";
    const before = article.innerHTML;
    for (const bad of [{}, { entries: [] }, { entries: [null, { id: "", term: "" }] }]) {
      const view = await w.ReaderVocabularyUI.mount(article, { library: bad });
      assert.equal(article.querySelectorAll(".vocab-term").length, 0);
      assert.equal(article.innerHTML, before);
      view.dispose();
    }
    const view = await w.ReaderVocabularyUI.mount(article, { library, onPresent: () => {} });
    assert.equal(article.querySelectorAll(".vocab-term").length, 1);
    view.dispose();
    assert.equal(article.textContent, "take on it");
  } finally { dom.window.close(); }
});
