const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { JSDOM } = require('jsdom');
const root = path.resolve(__dirname, '../../Sources/LearningCore/Resources/Reader');

async function reader() {
  const dom = new JSDOM('<main id="article"></main>', { runScripts: 'outside-only', url: 'https://offline.test/' });
  for (const file of ['vendor/marked.min.js', 'vendor/marked-cjk-friendly.min.js', 'vendor/purify.min.js', 'vendor/turndown-7.2.2.js', 'vendor/turndown-plugin-gfm-1.0.2.js', 'selection-copy.js', 'markdown.js', 'math-config.js', 'vendor/mathjax/tex-svg.js']) {
    dom.window.eval(fs.readFileSync(path.join(root, file), 'utf8'));
  }
  await dom.window.MathJax.startup.promise;
  return dom;
}

test('shared renderer typesets fractions, matrices, cases and aligned proofs with original LaTeX', async () => {
  const dom = await reader();
  try {
    const w = dom.window;
    const source = String.raw`直觉：$\frac{1}{2}$ 是一半。

## 严谨过程

$$
\begin{pmatrix}1 & 2 \\ 3 & 4\end{pmatrix}
$$

$$
f(x)=\begin{cases}x^2 & x\ge0 \\ -x & x<0\end{cases}
$$

$$
\begin{aligned}a&=\frac{b}{c}\\ac&=b\end{aligned}
$$

\(x+1\) 与 \[x^2\]

~~~python
cost = "$x$"
~~~`;
    const article = w.document.getElementById('article');
    article.innerHTML = w.ReaderMarkdown.render(source);
    await w.MathJax.typesetPromise([article]);
    assert.equal(article.querySelectorAll('mjx-container').length, 6);
    assert.equal(article.querySelectorAll('[data-mjx-error], mjx-merror, [data-mml-node="merror"]').length, 0);
    assert.equal(article.querySelector('pre code').textContent.trim(), 'cost = "$x$"');
    assert.equal(article.querySelector('pre .math-source'), null);
    assert.ok(article.querySelector('[data-math-source]').dataset.mathSource.includes('\\frac{1}{2}'));
  } finally { dom.window.close(); }
});

test('selection preserves mathematical source after typesetting', async () => {
  const dom = await reader();
  try {
    const w = dom.window, article = w.document.getElementById('article');
    article.innerHTML = w.ReaderMarkdown.render(String.raw`求 $\frac{x}{2}$ 的值。`);
    await w.MathJax.typesetPromise([article]);
    const range = w.document.createRange(); range.selectNodeContents(article);
    w.getSelection().addRange(range);
    assert.match(w.ReaderSelectionCopy.selectionMarkdown(article), /\$\\frac\{x\}\{2\}\$/);
  } finally { dom.window.close(); }
});

test('partial streaming formulas recover when closed and returned HTML cannot execute scripts', async () => {
  const dom = await reader();
  try {
    const w = dom.window, article = w.document.getElementById('article');
    const chunks = ['直觉\n\n$$\n\\frac{', '1}{2}\n$$\n\n<script>window.pwned=true</script><img src=x onerror="window.pwned=true"><iframe src="https://example.org"></iframe>'];
    let source = '';
    for (const chunk of chunks) {
      source += chunk;
      w.MathJax.typesetClear([article]);
      article.innerHTML = w.ReaderMarkdown.render(source);
      await w.MathJax.typesetPromise([article]);
    }
    assert.equal(article.querySelectorAll('mjx-container').length, 1);
    assert.equal(article.querySelectorAll('script,iframe,[onerror]').length, 0);
    assert.equal(w.pwned, undefined);
  } finally { dom.window.close(); }
});

test('answer streaming host coalesces updates and replaces old MathJax items', async () => {
  const dom = await reader();
  try {
    const w = dom.window;
    w.scrollTo = () => {};
    for (const file of ['code-blocks.js', 'ai-answer.js']) w.eval(fs.readFileSync(path.join(root, file), 'utf8'));
    const first = w.AIAnswer.update('直觉：$\\frac{');
    await w.AIAnswer.update('直觉：$\\frac{1}{2}$。\n\n严谨过程：$x=1$。');
    await first;
    const article = w.document.getElementById('article');
    assert.equal(article.querySelectorAll('mjx-container').length, 2);
    assert.equal([...w.MathJax.startup.document.math].length, 2);
    const range = w.document.createRange(); range.selectNodeContents(article);
    w.getSelection().addRange(range);
    assert.match(w.ReaderSelectionCopy.selectionMarkdown(article), /\\frac\{1\}\{2\}/);
  } finally { dom.window.close(); }
});

test('streaming hides only an unfinished formula and shows it when complete', async () => {
  const dom = await reader();
  try {
    const w = dom.window;
    w.scrollTo = () => {};
    for (const file of ['code-blocks.js', 'ai-answer.js']) w.eval(fs.readFileSync(path.join(root, file), 'utf8'));
    const article = w.document.getElementById('article');
    const partial = String.raw`先求导：\(\frac{x}{`;
    await w.AIAnswer.update(partial, true, 0, '', 'off', true);
    assert.equal(article.textContent.trim(), '先求导：');
    await w.AIAnswer.update(partial + String.raw`2}\)`, true, 0, '', 'off', true);
    assert.equal(article.querySelectorAll('mjx-container').length, 1);
    const code = '命令 `echo $HOME` 正文';
    assert.equal(w.ReaderMarkdown.streamPrefix(code), code);
    const price = String.raw`价格 \$20`;
    assert.equal(w.ReaderMarkdown.streamPrefix(price), price);
  } finally { dom.window.close(); }
});

test('Chinese punctuation and math inside strong text share correct emphasis parsing', async () => {
  const dom = await reader();
  try {
    const w = dom.window, article = w.document.getElementById('article');
    for (const source of ['这是**“重点”**内容', '这是**重点：**内容', String.raw`这是**$\frac{1}{2}$**的意义`, String.raw`这是**公式 $x+1$**的意义`]) {
      w.MathJax.typesetClear([article]);
      article.innerHTML = w.ReaderMarkdown.render(source);
      await w.MathJax.typesetPromise([article]);
      assert.equal(article.querySelectorAll('strong').length, 1, source);
      assert.equal(article.textContent.includes('**'), false, source);
      if (source.includes('$')) assert.equal(article.querySelectorAll('strong mjx-container').length, 1, source);
    }
    article.innerHTML = w.ReaderMarkdown.render('**直觉与 *理由***，\\*\\*原样\\*\\*，`**代码**`');
    assert.equal(article.querySelectorAll('strong em').length, 1);
    assert.equal(article.querySelector('code').textContent, '**代码**');
    assert.ok(article.textContent.includes('**原样**'));
  } finally { dom.window.close(); }
});

test('streamed strong punctuation renders when the closing delimiter arrives', async () => {
  const dom = await reader();
  try {
    const w = dom.window, article = w.document.getElementById('article');
    article.innerHTML = w.ReaderMarkdown.render('这是**“重点”');
    assert.equal(article.querySelector('strong'), null);
    article.innerHTML = w.ReaderMarkdown.render('这是**“重点”**内容');
    assert.equal(article.querySelector('strong').textContent, '“重点”');
  } finally { dom.window.close(); }
});

test('identical answer updates and viewport height changes preserve DOM, formulas and selection',async()=>{
 const dom=await reader();try{
 const w=dom.window;w.scrollTo=()=>{};
 for(const file of ['code-blocks.js','ai-answer.js'])w.eval(fs.readFileSync(path.join(root,file),'utf8'));
 const source='解释 $x^2$';await w.AIAnswer.update(source,false,120);
 const article=w.document.getElementById('article'),formula=article.querySelector('mjx-container');
 for(let height=300;height<600;height+=15){Object.defineProperty(w,'innerHeight',{value:height,configurable:true});w.dispatchEvent(new w.Event('resize'));await w.AIAnswer.update(source,false,120);}
 assert.equal(article.querySelector('mjx-container'),formula);assert.equal([...w.MathJax.startup.document.math].length,1);
 }finally{dom.window.close();}
});

test('chat roles are distinct and streamed tail preserves already typeset formula nodes', async () => {
  const dom = await reader();
  try {
    const w = dom.window;
    w.scrollTo = () => {};
    for (const file of ['code-blocks.js', 'ai-answer.js']) w.eval(fs.readFileSync(path.join(root, file), 'utf8'));
    const turns = [
      { id: 'user-0', role: 'user', text: '求解这道题' },
      { id: 'assistant-1', role: 'assistant', text: '起步 $x^2$。\n\n继续' }
    ];
    await w.AIAnswer.update('', true, 0, '', 'off', true, turns);
    const article = w.document.getElementById('article');
    const formula = article.querySelector('mjx-container');
    assert.ok(formula);
    assert.equal(article.querySelector('[data-role=user]').textContent.includes('求解这道题'), true);
    assert.equal(article.querySelector('[data-role=assistant]').textContent.includes('继续'), true);
    turns[1].text += '推导 $x=1$。';
    await w.AIAnswer.update('', true, 0, '', 'off', true, turns);
    assert.equal(article.querySelector('mjx-container'), formula);
    assert.equal(article.querySelectorAll('mjx-container').length, 2);
    assert.equal([...w.MathJax.startup.document.math].length, 2);
    const selected = w.document.createRange();
    selected.selectNodeContents(article.querySelector('[data-role=assistant] .chat-turn-content'));
    w.getSelection().addRange(selected);
    assert.match(w.AIAnswer.selectedText(), /\$x\^2\$/);
    turns.push({ id: 'user-2', role: 'user', text: '我想追问 $y=2$。' });
    turns.push({ id: 'assistant-3', role: 'assistant', text: '可以代入。' });
    await w.AIAnswer.update('', true, 0, '', 'off', false, turns);
    assert.equal(article.querySelector('mjx-container'), formula);
    assert.equal(article.querySelectorAll('[data-role=user] mjx-container').length, 1);
  } finally { dom.window.close(); }
});

test('a completed chat choice hides the answer until the local submission', async () => {
  const dom = await reader();
  try {
    const w = dom.window;
    w.scrollTo = () => {};
    const results = [];
    w.webkit = { messageHandlers: { studyQuiz: { postMessage: value => results.push(value) } } };
    for (const file of ['code-blocks.js', 'study-choices.js', 'ai-answer.js']) w.eval(fs.readFileSync(path.join(root, file), 'utf8'));
    const turns = [{ id: 'turn-0', role: 'assistant', text: '试试看。', quizKey: 'quiz-0',
      quiz: { questions: [{ stem: '$x^2$ 的导数是？', options: ['$2x$', '$x$'], correct: [0], explanation: '幂函数求导' }] } }];
    await w.AIAnswer.update('', true, 0, '', 'off', false, turns);
    const quiz = w.document.querySelector('.chat-quiz-question');
    assert.equal(quiz.querySelectorAll('input').length, 2);
    assert.equal(quiz.textContent.includes('幂函数求导'), false);
    const input = quiz.querySelector('input[value="B"]');
    input.checked = true;
    input.dispatchEvent(new w.Event('change', { bubbles: true }));
    quiz.querySelector('button').click();
    assert.equal(results.length, 1);
    assert.equal(results[0].attempts[0].correct, false);
    assert.equal(quiz.textContent.includes('幂函数求导'), true);
    assert.equal(quiz.querySelector('.choice-full'), null);
  } finally { dom.window.close(); }
});

test('inline math stays attached to trailing punctuation and copies back as markdown', async () => {
  const dom = await reader();
  try {
    const w = dom.window, article = w.document.getElementById('article');
    article.innerHTML = w.ReaderMarkdown.render(String.raw`并证明 $AB=BA$。再看 $x$，$y$。`);
    const bound = [...article.querySelectorAll('.math-punctuation')];
    assert.equal(bound.length, 3);
    assert.ok(bound.every(span => span.querySelector('.math-source[data-math-block="false"]')));
    assert.equal(bound[0].textContent.endsWith('。'), true);
    assert.equal(bound[1].textContent.endsWith('，'), true);
    assert.equal(bound[2].textContent.endsWith('。'), true);
    await w.MathJax.typesetPromise([article]);
    assert.equal(article.querySelectorAll('.math-punctuation').length, 3);
    const range = w.document.createRange(); range.selectNodeContents(article);
    w.getSelection().addRange(range);
    const markdown = w.ReaderSelectionCopy.selectionMarkdown(article);
    assert.match(markdown, /\$AB=BA\$。/);
    assert.match(markdown, /\$x\$，\$y\$。/);
  } finally { dom.window.close(); }
});

test('prose declares CJK line breaking rules and nowrap math punctuation', () => {
  const css = fs.readFileSync(path.join(root, 'style.css'), 'utf8');
  assert.match(css, /\.prose \{[^}]*line-break: strict;/s);
  assert.match(css, /\.prose \{[^}]*text-wrap: pretty;/s);
  assert.match(css, /\.math-punctuation \{ white-space:nowrap; \}/);
});

test('reading scroll container avoids repaint-heavy containment and progress transitions', () => {
  const css = fs.readFileSync(path.join(root, 'style.css'), 'utf8');
  assert.doesNotMatch(css, /#article \{[^}]*scroll-behavior:\s*smooth/s);
  assert.doesNotMatch(css, /#readingProgress span \{[^}]*transition:/s);
  assert.doesNotMatch(css, /\.prose \{[^}]*container-type:/s);
  assert.match(css, /\.prose:has\(\.answer-preview\) \{[^}]*container-type:\s*inline-size/s);
});
