const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM, ResourceLoader, VirtualConsole } = require("jsdom");

const root = path.resolve(__dirname, "../../Sources/LearningCore/Resources/Reader");

test("appearance preview renders actual reader Markdown, math, and tables without course requests", async () => {
  class ReaderResources extends ResourceLoader {
    fetch(url) {
      const request = new URL(url);
      assert.equal(request.hostname, "reader.test");
      assert.ok(request.pathname.startsWith("/reader/"));
      const controller = new AbortController();
      const data = fs.promises.readFile(path.join(root, request.pathname.slice("/reader/".length)), {
        signal: controller.signal,
      });
      return Object.assign(data, { abort: () => controller.abort() });
    }
  }
  const issues = [];
  const requests = [];
  const console = new VirtualConsole();
  console.on("jsdomError", issue => issues.push(issue.message));
  const dom = new JSDOM(fs.readFileSync(path.join(root, "index.html"), "utf8"), {
    url: "https://reader.test/reader/index.html",
    runScripts: "dangerously",
    resources: new ReaderResources(),
    virtualConsole: console,
    pretendToBeVisual: true,
    beforeParse(window) {
      window.READER_APPEARANCE_PREVIEW = "# 样章\n\n公式 $x^2$\n\n$$\nx=2\n$$\n\n| 栏一 | 栏二 |\n| --- | --- |\n| A | B |";
      window.matchMedia = () => ({ matches: false, addEventListener() {}, removeEventListener() {} });
      window.IntersectionObserver = class { observe() {} unobserve() {} disconnect() {} };
      window.ResizeObserver = class { observe() {} disconnect() {} };
      window.fetch = request => {
        requests.push(request);
        return Promise.reject(new Error("Unexpected course request"));
      };
    },
  });
  try {
    const article = dom.window.document.getElementById("article");
    for (let attempt = 0; attempt < 100 && article.querySelectorAll("mjx-container").length !== 2; attempt++) {
      await new Promise(resolve => setTimeout(resolve, 20));
    }
    assert.deepEqual(issues, []);
    assert.deepEqual(requests, []);
    assert.equal(article.querySelector(".prose h1").textContent, "样章");
    assert.equal(article.querySelector("table td").textContent, "A");
    assert.equal(article.querySelectorAll("mjx-container").length, 2);
    assert.equal(article.querySelector(".glossary-error"), null);
  } finally { dom.window.close(); }
});

test("iOS reader uses color-scheme table variables for headers and striped cells", () => {
  const css = fs.readFileSync(path.join(root, "style.css"), "utf8");
  const theme = fs.readFileSync(path.join(root, "theme.css"), "utf8");
  assert.match(css, /\.native-reader \.prose th \{ background: var\(--table-head\)/);
  assert.match(css, /\.native-reader \.prose tbody tr:nth-child\(even\) td \{ background: var\(--table-stripe\)/);
  const dark = theme.slice(theme.indexOf("prefers-color-scheme: dark"));
  assert.match(dark, /--table-head: #[0-3][0-9a-f]{5}/i);
  assert.match(dark, /--table-stripe: #[0-3][0-9a-f]{5}/i);
});
