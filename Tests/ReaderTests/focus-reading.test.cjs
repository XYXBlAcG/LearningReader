const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const modulePath = path.resolve(__dirname, "../../Sources/LearningCore/Resources/Reader/focus-reading.js");

test("picks the block nearest the vertical center of the viewport", () => {
  const { closestIndex } = require(modulePath);
  const blocks = [{ top: 0, bottom: 200 }, { top: 400, bottom: 600 }, { top: 800, bottom: 1000 }];
  assert.equal(closestIndex(0, 1000, blocks), 1);
  assert.equal(closestIndex(0, 300, blocks), 0);
  assert.equal(closestIndex(700, 1000, blocks), 2);
  assert.equal(closestIndex(0, 1000, []), -1);
});

test("marks one current paragraph and clears it", () => {
  const dom = new JSDOM("<article><div class='prose'><p>甲</p><p>乙</p><p>丙</p></div></article>", { runScripts: "outside-only" });
  const window = dom.window;
  window.eval(fs.readFileSync(modulePath, "utf8"));
  const article = window.document.querySelector("article");
  const prose = article.querySelector(".prose");
  const blocks = [...prose.children];
  article.getBoundingClientRect = () => ({ top: 0, bottom: 1000 });
  blocks.forEach((node, index) => {
    node.getBoundingClientRect = () => ({ top: index * 400, bottom: index * 400 + 300 });
  });
  const index = window.ReaderFocusReading.update(article, true);
  assert.equal(index, 1);
  assert.equal(blocks[1].classList.contains("focus-current"), true);
  assert.equal(blocks[0].classList.contains("focus-current"), false);
  window.ReaderFocusReading.clear(article);
  assert.equal(prose.querySelectorAll(".focus-current").length, 0);
  dom.window.close();
});

test("disabled focus and empty prose remove stale highlights", () => {
  const dom = new JSDOM("<article><div class='prose'><p>甲</p></div></article>", { runScripts: "outside-only" });
  const window = dom.window;
  window.eval(fs.readFileSync(modulePath, "utf8"));
  const article = window.document.querySelector("article");
  const paragraph = article.querySelector("p");
  paragraph.getBoundingClientRect = () => ({ top: 0, bottom: 100 });
  article.getBoundingClientRect = () => ({ top: 0, bottom: 100 });
  window.ReaderFocusReading.update(article, true);
  assert.equal(paragraph.classList.contains("focus-current"), true);
  window.ReaderFocusReading.update(article, false);
  assert.equal(article.querySelectorAll(".focus-current").length, 0);
  const empty = window.document.createElement("article");
  assert.equal(window.ReaderFocusReading.update(empty, true), -1);
  dom.window.close();
});
