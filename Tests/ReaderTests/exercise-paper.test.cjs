const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {JSDOM}=require('jsdom');
const root=path.resolve(__dirname,'../../Sources/LearningCore/Resources/Reader');
function paper(){
 const dom=new JSDOM('<main id="article"></main>',{runScripts:'outside-only'});
 for(const file of ['vendor/marked.min.js','vendor/marked-cjk-friendly.min.js','vendor/purify.min.js','vendor/turndown-7.2.2.js','vendor/turndown-plugin-gfm-1.0.2.js','selection-copy.js','markdown.js','exercise-copy.js','study-questions.js','study-choices.js','exercise-paper.js'])dom.window.eval(fs.readFileSync(path.join(root,file),'utf8'));
 return dom;
}
test('paper keeps instructions, original numbering and formulas while moving reference sections after questions',async()=>{
 const dom=paper();try{
 const source='# 随堂练习\n\n请写出过程。\n\n## 微积分\n\n7. 求 $x^2$\n8. 求极限\n\n## 参考答案\n\n7. 秘密答案A\n8. 秘密答案B\n\n## 补充题\n\n9. 补充条件\n\n## 参考解析\n\n9. 秘密答案C';
 const result=await dom.window.ReaderPaper.prepare(source,{title:'练习',answers:false,space:'medium'},()=>null);
 const article=dom.window.document.getElementById('article');article.innerHTML=result.html;
 assert.match(article.textContent,/请写出过程/);assert.match(article.textContent,/补充条件/);assert.doesNotMatch(article.textContent,/秘密答案/);
 assert.equal(result.questionCount,3);assert.equal(article.querySelector('ol').start,7);assert.equal(article.querySelectorAll('.paper-question[data-space]').length,3);assert.ok([...article.querySelectorAll('.paper-tail')].every(n=>n.firstChild!==n.lastChild));assert.match(result.html,/x\^2/);
 const full=await dom.window.ReaderPaper.prepare(source,{title:'练习',answers:true,space:'none'},()=>null);
 article.innerHTML=full.html;assert.match(article.querySelector('.paper-answers').textContent,/秘密答案C/);assert.equal(article.querySelectorAll('.paper-question[data-space]').length,0);assert.equal(full.warnings.length,0);
 }finally{dom.window.close();}
});
test('paper reports ambiguous boundaries and does not delete unrelated reference material',async()=>{
 const dom=paper();try{
 const result=await dom.window.ReaderPaper.prepare('# 题目\n\n1. 条件\n\n## 参考资料\n\n必须阅读',{answers:false},()=>null);
 assert.match(result.html,/必须阅读/);assert.ok(result.warnings.length>0);
 }finally{dom.window.close();}
});
test('paper prepares only included images and rejects missing resources',async()=>{
 const dom=paper();try{
 const w=dom.window;let calls=[];w.fetch=async url=>{calls.push(url);return {ok:true,blob:async()=>new w.Blob(['image'],{type:'image/png'})};};
 const source='# 图题\n\n1. ![题图](figure.png)\n\n## 参考答案\n\n1. ![答案图](answer.png)';
 const result=await w.ReaderPaper.prepare(source,{answers:false},src=>'/media/'+src);
 assert.deepEqual(calls,['/media/figure.png']);assert.match(result.html,/data:image\/png;base64,/);
 w.fetch=async()=>({ok:false,status:404});await assert.rejects(w.ReaderPaper.prepare(source,{answers:false},src=>src),/题图|figure.png/);
 }finally{dom.window.close();}
});
test('paper export is derived and leaves the reading document untouched',async()=>{
 const dom=paper();try{
 const article=dom.window.document.getElementById('article');article.innerHTML='<p>当前阅读和位置</p>';const before=article.innerHTML;
 await dom.window.ReaderPaper.prepare('1. 题目\n\n## 参考答案\n\n1. 答案',{answers:false},()=>null);
 assert.equal(article.innerHTML,before);
 }finally{dom.window.close();}
});

test('compact lists and titled questions retain all nested statements exactly once',async()=>{
 const dom=paper();try{
 const result=await dom.window.ReaderPaper.prepare('# 试题\n\n### 第 7 题\n\n条件甲\n\n#### 小问\n\n条件乙\n\n### 第 8 题\n\n条件丙\n\n## 参考解答\n\n### 第 7 题\n\n答案甲',{answers:false,space:'large'},()=>null);
 assert.equal(result.questionCount,2);assert.match(result.html,/条件乙/);assert.doesNotMatch(result.html,/答案甲/);assert.equal(result.html.match(/条件乙/g).length,1);
 }finally{dom.window.close();}
});

test('answer appendix retains subject headings for repeated question numbers',async()=>{
 const dom=paper();try{
 const source='## 微积分\n\n### 题目\n\n1. 甲题\n\n### 参考答案\n\n1. 甲答案\n\n## 线性代数\n\n### 题目\n\n1. 乙题\n\n### 参考答案\n\n1. 乙答案';
 const result=await dom.window.ReaderPaper.prepare(source,{answers:true},()=>null);
 const wrapper=dom.window.document.createElement('div');wrapper.innerHTML=result.html;
 const appendix=wrapper.querySelector('.paper-answers');
 assert.deepEqual(Array.from(appendix.querySelectorAll('h2'),n=>n.textContent),['微积分','线性代数']);
 }finally{dom.window.close();}
});

test('writing area keeps a complete inline sentence with its formulas',async()=>{
 const dom=paper();try{
 const result=await dom.window.ReaderPaper.prepare('1. 对上一课数据取 $w=1,b=1$，计算平方损失。\n\n## 参考答案\n\n1. 解答',{answers:false,space:'medium'},()=>null);
 const wrapper=dom.window.document.createElement('div');wrapper.innerHTML=result.html;
 const tail=wrapper.querySelector('.paper-tail');assert.match(tail.textContent,/对上一课数据取/);assert.match(tail.textContent,/计算平方损失/);assert.ok(tail.querySelector('[data-math-source]'));
 }finally{dom.window.close();}
});
test('iOS questions-only mode removes authoring preface and trailing knowledge links but keeps shared material',async()=>{
 const dom=paper();try{
  const source='# 练习\n\n> 阅读导言与出处\n\n## 共用材料\n\n设 $a>0$，以下各题均使用此条件。\n\n## 题目\n\n1. 求 $a^2$。\n\n## 知识链接\n\n[背景笔记](note.md)';
  const clean=await dom.window.ReaderPaper.prepare(source,{questionsOnly:true},()=>null);
  assert.doesNotMatch(clean.html,/阅读导言|背景笔记|知识链接/);assert.match(clean.html,/以下各题/);assert.match(clean.html,/a\^2/);
  const original=await dom.window.ReaderPaper.prepare(source,{},()=>null);assert.match(original.html,/背景笔记|阅读导言/);
 }finally{dom.window.close()}
});
test('iOS knowledge connection filtering recognizes both spellings and nested labels',async()=>{
 const dom=paper();try{
  const source='# 练习\n\n## 题目\n\n1. 求 $x^2$ 的导数。\n\n## 知识连接\n\n链接秘密A\n\n## 参考答案\n\n1. $2x$\n\n> **知识链接：** [链接秘密B](note.md)\n\n**知识连接：**\n\n- [链接秘密C](other.md)';
  const result=await dom.window.ReaderPaper.prepare(source,{answers:true,excludeKnowledge:true},()=>null);
  assert.doesNotMatch(result.html,/链接秘密|知识连接|知识链接/);assert.match(result.html,/2x/);
 }finally{dom.window.close()}
});

test('printing mounts only the selected appendix and never clones a question heading into it', async () => {
 const dom=paper();try {
  const reader=dom.window.ReaderPaper;
  const payload=await reader.prepare('# 测试\n\n## 第 1 题：QUESTIONONLY\n\n求导。\n\n### 参考答案\n\nAPPENDIXONLY', {answers:true},()=>null);
  const article=dom.window.document.getElementById('article');
  assert.ok(reader.mount(payload,'questions'));
  assert.equal((article.textContent.match(/QUESTIONONLY/g)||[]).length,1);
  assert.doesNotMatch(article.textContent,/APPENDIXONLY/);
  assert.ok(reader.mount(payload,'answers'));
  assert.doesNotMatch(article.textContent,/QUESTIONONLY/);
  assert.match(article.textContent,/APPENDIXONLY/);
 } finally {dom.window.close();}
});

test('weekly paper renders independent stems and puts answers in their own section',()=>{
 const dom=paper();try{
  const items=[{question:'### 第 8 题\n\n证明 $x^2 \\geq 0$。',answer:'由平方非负。'},
               {question:'计算 $1+1$。',answer:''}];
  const source=dom.window.ReaderPaper.compose(items,'本周练习',true);
  const article=dom.window.ReaderPaper.mount(source,'questions');
  assert.equal(source.questionCount,2);
  assert.equal(article.querySelectorAll('.paper-question').length,2);
  assert.doesNotMatch(article.textContent,/第 8 题|由平方非负/);
  assert.match(source.html,/data-math-source/);
  assert.match(dom.window.ReaderPaper.mount(source,'answers').textContent,/由平方非负。/);
  const noAnswers=dom.window.ReaderPaper.compose(items,'本周练习',false);
  assert.equal(dom.window.ReaderPaper.mount(noAnswers,'answers'),null);
 }finally{dom.window.close();}
});

test('keeps an English reading heading with the passage and an essay prompt with its first writing line',()=>{
 const dom=paper();try{
  const reader=dom.window.ReaderPaper;
  const blocks=[
   {heading:'Careful Reading',markdown:'',lines:0},
   {heading:'',markdown:'### Passage\n\nRead this first paragraph.\n\nThen this paragraph.',lines:0},
   {heading:'11.',markdown:'Write an essay.\n\nWord limit: 120-180.',lines:10,isQuestion:true}
  ];
  const item=reader.composeSections('Practice',blocks,[]);
  const article=reader.mount(item,'questions');
  assert.equal(item.questionCount,1);
  const reading=article.querySelector('.paper-tail');
  assert.match(reading.textContent,/Careful Reading.*Passage.*Read this first paragraph/s);
  assert.doesNotMatch(reading.textContent,/Then this paragraph/);
  const essay=article.querySelectorAll('.paper-tail')[1];
  assert.match(essay.textContent,/Write an essay.*Word limit/s);
  assert.equal(essay.querySelectorAll('.paper-writing-line').length,1);
  assert.equal(article.querySelectorAll('.paper-writing-line').length,10);
 }finally{dom.window.close();}
});
test('answer sheet types choices, blanks and writing areas by section',()=>{
 const dom=paper();try{
 const w=dom.window;
 const sheet=w.ReaderPaper.answerSheet('英语练习',[
  {label:'1',options:['A','B','C','D'],kind:'choice',section:'Reading'},
  {label:'2',options:['A','B','C','D','E','F','G','H','I','J','K','L'],kind:'choice',section:'Reading'},
  {label:'3',options:[],kind:'text',lines:1,section:'Blank Filling'},
  {label:'4',options:[],kind:'written',lines:3,section:'Translation',hint:'翻译 · 10 分'}
 ]);
 const article=w.document.createElement('div');article.innerHTML=sheet.html;
 assert.equal(sheet.questionCount,4);
 assert.deepEqual(Array.from(article.querySelectorAll('h2'),item=>item.textContent),['Reading','Blank Filling','Translation']);
 assert.equal(article.querySelectorAll('.paper-sheet-bubble').length,16);
 assert.equal(article.querySelectorAll('.paper-sheet-written').length,1);
 assert.equal(article.querySelectorAll('.paper-sheet-line').length,3);
 assert.match(article.querySelector('.paper-sheet-response h3').textContent,/第 4 题 · 翻译 · 10 分/);
 assert.match(article.textContent,/选择题请按题号涂选/);
 const written=w.ReaderPaper.answerSheet('翻译',[
  {label:'7',options:[],kind:'written',lines:2,section:'Translation'}
 ]);
 assert.equal(written.questionCount,1);
 const writtenArticle=w.document.createElement('div');writtenArticle.innerHTML=written.html;
 assert.equal(writtenArticle.querySelectorAll('.paper-sheet-line').length,2);
 assert.equal(writtenArticle.querySelector('.paper-sheet-response').classList.contains('paper-sheet-response--long'),false);
 const long=w.ReaderPaper.answerSheet('作文',[
  {label:'8',options:[],kind:'written',lines:20,section:'Writing'}
 ]);
 const longArticle=w.document.createElement('div');longArticle.innerHTML=long.html;
 assert.equal(longArticle.querySelector('.paper-sheet-response').classList.contains('paper-sheet-response--long'),true);
 const css=require('fs').readFileSync(require('path').join(__dirname,'../../Sources/LearningCore/Resources/Reader/exercise-paper.css'),'utf8');
 assert.match(css,/\.paper-sheet-response\s*\{[^}]*break-inside:avoid/);
 assert.match(css,/\.paper-sheet-response--long\s*\{[^}]*break-before:page/);
 }finally{dom.window.close();}
});

test('answer sheet lists only detected choice questions and uses their real labels',()=>{
 const dom=paper();try{
 const w=dom.window;
 const sheet=w.ReaderPaper.answerSheet('定积分练习',[
  {label:'1',options:['A','B','C','D']},
  {label:'C2',options:['A','B','C','D'],multiple:true}
 ]);
 assert.match(sheet.title,/答题卡/);
 const article=w.document.createElement('div');article.innerHTML=sheet.html;
 assert.equal(sheet.questionCount,2);
 assert.equal(article.querySelectorAll('.paper-sheet-grid td:not(.paper-sheet-empty)').length,2);
 assert.equal(article.querySelectorAll('.paper-sheet-bubble').length,8);
 assert.match(article.textContent,/仅列出选择题/);
 assert.match(article.textContent,/C2/);
 const empty=w.ReaderPaper.answerSheet('练习',[{label:'1',options:[]}]);
 assert.equal(empty.questionCount,0);
 assert.equal(empty.choices.length,0);
 }finally{dom.window.close();}
});

test('prepare marks only genuine choice questions and keeps daily details answers',async()=>{
 const dom=paper();try{
 const source=`# 练习

## 题目

1. 下列结论正确的是？

   - **A.** 甲
   - **B.** 乙
   - **C.** 丙
   - **D.** 丁

2. 求 $AB$ 的值。

## 参考答案

1. 参考作答：B。解析 \\$AB\\$。
2. 参考作答：AB=5。`;

 const result=await dom.window.ReaderPaper.prepare(source,{answers:true},()=>null);
 assert.equal(result.questionCount,2);
 assert.equal(result.choices.length,1);
 assert.equal(Array.from(result.choices[0].options).join(''),'ABCD');
 assert.match(result.html,/参考作答/);
 }finally{dom.window.close();}
});

test('prepare strips timing hints from headings without touching formulas or labels',async()=>{
 const dom=paper();try{
 const source='# 练习\n\n## 题目\n\n#### C1（建议 12 分钟）\n\n求 $x^2$。\n\n### 第 7 题（12 分）\n\n证明结论。\n\n## 参考答案\n\n#### C1\n\n答案';
 const result=await dom.window.ReaderPaper.prepare(source,{answers:true,stripTiming:true},()=>null);
 assert.doesNotMatch(result.html,/建议 12 分钟|12 分/);
 assert.match(result.html,/C1/);assert.match(result.html,/x\^2/);assert.match(result.html,/第 7 题/);
 }finally{dom.window.close();}
});

test('excludes selected questions with their answers, numbering and answer-sheet entries',async()=>{
 const dom=paper();try{
 const source=`# 练习

## 题目

1. 选择题甲

   - **A.** 甲
   - **B.** 乙
   - **C.** 丙
   - **D.** 丁

2. 选择题乙

   - **A.** 甲
   - **B.** 乙
   - **C.** 丙
   - **D.** 丁

## 参考答案

1. 参考作答：A。解析甲。
2. 参考作答：B。解析乙。`;
 const full=await dom.window.ReaderPaper.prepare(source,{answers:true},()=>null);
 assert.equal(full.questions.length,2);
 assert.equal(new Set(full.questions.map(item=>item.id)).size,2);
 assert.equal(full.choices.length,2);
 const hidden=await dom.window.ReaderPaper.prepare(source,{answers:true,excludeQuestions:[full.questions[0].id]},()=>null);
 assert.equal(hidden.questions.length,2);
 assert.equal(hidden.choices.length,1);
 assert.equal(hidden.choices[0].label,'第 2 题');
 const wrapper=dom.window.document.createElement('div');wrapper.innerHTML=hidden.html;
 const body=wrapper.querySelector('article.paper > section:not(.paper-answers)');
 assert.doesNotMatch(body.textContent,/选择题甲/);
 assert.match(body.textContent,/选择题乙/);
 const appendix=wrapper.querySelector('.paper-answers');
 assert.doesNotMatch(appendix.textContent,/解析甲/);
 assert.match(appendix.textContent,/解析乙/);
 assert.deepEqual([...wrapper.querySelectorAll('ol > li')].map(item=>item.getAttribute('value')),['2','2']);
 const empty=await dom.window.ReaderPaper.prepare(source,{answers:true,excludeQuestions:full.questions.map(item=>item.id)},()=>null);
 const cleared=dom.window.document.createElement('div');cleared.innerHTML=empty.html;
 assert.equal(cleared.querySelector('.paper-answers'),null);
 assert.doesNotMatch(cleared.textContent,/选择题|解析/);
 }finally{dom.window.close();}
});

test('question metadata exposes section and answer binding for selection',async()=>{
 const dom=paper();try{
 const source=`# 每日练习

## 微积分

### 题目

#### C1

第一题。

#### C2

第二题。

## 参考答案

<details>
<summary>C1 · 参考答案</summary>

第一题答案。

</details>`;
 const result=await dom.window.ReaderPaper.prepare(source,{answers:true},()=>null);
 assert.deepEqual(Array.from(result.questions,item=>item.display),['C1','C2']);
 assert.deepEqual(Array.from(result.questions,item=>item.section),['微积分','微积分']);
 assert.deepEqual(Array.from(result.questions,item=>item.hasAnswer),[true,false]);
 assert.match(result.warnings.join(' '),/未匹配到参考答案：C2/);
 const catalog=await dom.window.ReaderPaper.prepare(source,{answers:false},()=>null);
 assert.doesNotMatch(catalog.warnings.join(' '),/未匹配到参考答案/);
 }finally{dom.window.close();}
});

test('daily archive details answers are open in the printed answer appendix',async()=>{
 const dom=paper();try{
 const source=`# 每日练习

## 微积分

### 题目

#### C26

求积分。

## 参考答案

<details>
<summary>C26 · 参考答案（作答后展开）</summary>

### 直觉

先看幂次。

</details>`;
 const result=await dom.window.ReaderPaper.prepare(source,{answers:true},()=>null);
 const wrapper=dom.window.document.createElement('div');wrapper.innerHTML=result.html;
 assert.match(wrapper.querySelector('.paper-answers').textContent,/先看幂次/);
 assert.match(wrapper.querySelector('.paper-answers').textContent,/C26/);
 assert.doesNotMatch(wrapper.querySelector('.paper-answers').textContent,/作答后展开/);
 assert.equal(wrapper.querySelector('details').open,true);
 }finally{dom.window.close();}
});
