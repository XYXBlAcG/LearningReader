const test=require('node:test');
const assert=require('node:assert/strict');
const {JSDOM}=require('jsdom');
const fs=require('node:fs');
const path=require('node:path');
const root=path.resolve(__dirname,'../../Sources/LearningCore/Resources/Reader');
function read(source){
 const dom=new JSDOM('<main id="article"></main>',{runScripts:'outside-only'});
 for(const file of ['vendor/marked.min.js','vendor/marked-cjk-friendly.min.js','vendor/purify.min.js','vendor/turndown-7.2.2.js','vendor/turndown-plugin-gfm-1.0.2.js','selection-copy.js','markdown.js','exercise-copy.js','study-questions.js'])dom.window.eval(fs.readFileSync(path.join(root,file),'utf8'));
 const article=dom.window.document.getElementById('article');article.innerHTML=dom.window.ReaderMarkdown.render(source);
 return {dom,items:dom.window.ReaderStudyQuestions.build(article)};
}
test('matches repeated numbers by subject and preserves standalone formulas',()=>{
 const {dom,items}=read('# 练习\n\n## 微积分\n\n1. 求极限\n\n$$\nx^2\n$$\n\n## 线性代数\n\n1. 求行列式\n\n## 参考答案\n\n### 微积分\n\n1. 极限答案\n\n### 线性代数\n\n1. 行列式答案');
 try{assert.equal(items.length,2);assert.match(items[0].question,/x\^2/);assert.match(items[0].answer,/极限答案/);assert.match(items[1].answer,/行列式答案/);assert.notEqual(items[0].id,items[1].id);}finally{dom.window.close();}
});
test('keeps original non-one numbering and marks ambiguous answers',()=>{
 const {dom,items}=read('## 题目\n\n7. 第一题\n8. 第二题\n\n## 参考答案\n\n7. 第一答案\n8. 第二答案');
 try{assert.deepEqual(Array.from(items,x=>x.number),[7,8]);assert.match(items[1].answer,/第二答案/);}finally{dom.window.close();}
 const ambiguous=read('## 甲\n\n1. A\n\n## 乙\n\n1. B\n\n## 参考答案\n\n1. 无法确定');
 try{assert.ok(ambiguous.items.every(x=>!x.answer));}finally{ambiguous.dom.window.close();}
});

test('heading questions keep nested explanations and stable subject-number anchors',()=>{
 const first=read('## 题目\n\n### 第 7 题\n\n**完整条件**\n\n$$\nx=1\n$$\n\n## 参考答案\n\n### 第 7 题\n\n#### 直觉\n\n完整解释\n\n#### 严谨过程\n\n证明');
 const repeated=read('## 题目\n\n### 第 7 题\n\nA\n\n### 第 7 题\n\nB\n\n## 参考答案\n\n### 第 7 题\n\n只有一个答案');
 const second=read('## 题目\n\n### 第 6 题\n\n其他问题\n\n### 第 7 题\n\n**完整条件**\n\n$$\nx=1\n$$\n\n## 参考答案\n\n### 第 7 题\n\n解答');
 try{assert.ok(repeated.items.every(x=>!x.answer));assert.match(first.items[0].answer,/直觉/);assert.match(first.items[0].answer,/严谨过程/);assert.equal(first.items[0].anchor,second.items[1].anchor);assert.match(first.items[0].question,/\*\*完整条件\*\*/);}finally{first.dom.window.close();second.dom.window.close();repeated.dom.window.close();}
});

test('paired alphanumeric labels work with per-section answer headings',()=>{
 const {dom,items}=read(`# 每日练习

## 微积分

### 题目

#### C1（建议 12 分钟）

求 $f'(0)$。

### 参考答案

#### C1

##### 直觉

看函数值。

## 线性代数

### 题目

#### L1（建议 18 分钟）

求矩阵的秩。

### 参考答案

#### L1

##### 直觉

看行阶梯形。`);
 try{
  assert.equal(items.length,2);
  assert.deepEqual(Array.from(items,x=>String(x.label)),['微积分 C1','线性代数 L1']);
  assert.ok(items.every(x=>x.answer.length>0));
  assert.deepEqual(Array.from(items,x=>x.number),[null,null]);
 }finally{dom.window.close();}
});

test('repeated alphanumeric labels in one section stay ambiguous',()=>{
 const {dom,items}=read(`## 微积分

### 题目

#### C1

第一遍

#### C1

第二遍

### 参考答案

#### C1

只有一个答案`);
 try{
  assert.equal(items.length,2);
  assert.ok(items.every(x=>!x.answer));
 }finally{dom.window.close();}
});

test('native self-assessment can open a question that has no answer section',()=>{
 const {dom}=read('# 练习\n\n## 第 1 题\n\n证明该结论。');
 try{
  const article=dom.window.document.getElementById('article'), parser=dom.window.ReaderStudyQuestions;
  assert.equal(parser.build(article).length,0);
  const items=parser.build(article,{includeUnanswered:true});
  assert.equal(items.length,1);
  assert.equal(items[0].answer,'');
  assert.match(items[0].request,/证明该结论/);
 }finally{dom.window.close();}
});

test('binds daily details answers by summary label without exposing the summary',()=>{
 const {dom,items}=read(`# 每日练习 2026-12-07

## 微积分

### 题目

#### C26

求 $\int x\,dx$。

## 线性代数

### 题目

#### L26

求矩阵的秩。

## 参考答案

<details>
<summary>C26 · 参考答案（作答后展开）</summary>

### 直觉

先看幂次。

### 严谨过程

答案为 $x^2/2$。

</details>

<details>
<summary>L26 · 参考答案</summary>

### 直觉

看行阶梯形。

</details>`);
 try{
  assert.equal(items.length,2);
  assert.match(items[0].answer,/先看幂次/);
  assert.match(items[0].answer,/x\^2\/2/);
  assert.doesNotMatch(items[0].answer,/作答后展开/);
  assert.match(items[1].answer,/行阶梯形/);
  assert.match(items[0].answer,/x\^2\/2/);
 }finally{dom.window.close();}
});

test('pairs repeated details labels by their appearance order when sections differ',()=>{
 const {dom,items}=read(`## 甲

### 题目

#### 1

甲题

## 乙

### 题目

#### 1

乙题

## 参考答案

<details><summary>1. 参考答案</summary>甲答案</details>

<details><summary>1. 参考答案</summary>乙答案</details>`);
 try{
  assert.match(items[0].answer,/甲答案/);
  assert.match(items[1].answer,/乙答案/);
 }finally{dom.window.close();}
});

test('detects indefinite integrals without treating definite integrals as the more-actions case',()=>{
 const dom=new JSDOM('<main id="article"></main>',{runScripts:'outside-only'});
 dom.window.eval(fs.readFileSync(path.join(root,'study-questions.js'),'utf8'));
 try{
  const api=dom.window.ReaderStudyQuestions;
  for(const value of ['求 $\\int x^2\\,dx$','计算 $\\int \\sin xdx$','求 $\\int\\limits \\frac{1}{x}dx$','求不定积分','计算 $$\\int_0^1 x\\,dx$$ 和 $\\int x\\,dx$'])assert.equal(api.isIndefiniteIntegral(value),true,value);
  for(const value of ['求 $\\int_0^R x\\,dx$','求 $\\int^2_0 x\\,dx$','计算 $\\int_{0}^{\\pi} \\sin xdx$','求 $\\int\\limits_0^1 x\\,dx$','求 $\\int\\nolimits_1^2 x\\,dx$','普通题目',''] )assert.equal(api.isIndefiniteIntegral(value),false,value);
 }finally{dom.window.close();}
});
