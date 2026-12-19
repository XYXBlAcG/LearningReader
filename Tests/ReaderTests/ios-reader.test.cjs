const test=require('node:test'),assert=require('node:assert/strict'),fs=require('fs'),{JSDOM}=require('jsdom');
function setup(){const dom=new JSDOM('<h3 id="stable"><span data-copy-ignore><button>⧉</button><button>对照</button></span>第 7 题</h3><button class="ref-toggle"></button><div class="ref-body"></div><button id="toggle"></button>',{runScripts:'outside-only'});dom.window.eval(fs.readFileSync('Sources/LearningCore/Resources/Reader/ios-reader.js','utf8'));dom.window.READER_QUESTION_ICONS=Object.fromEntries(['tools','compare','copy','more','assessment','assessed','verify','success','error'].map(kind=>[kind,'data:image/png;base64,AA==']));return dom}
test('iOS outline titles exclude controls without changing heading anchors',()=>{const dom=setup();try{const h=dom.window.document.querySelector('h3');assert.equal(dom.window.ReaderIOSPresentation.outlineTitle(h),'第 7 题');assert.equal(h.id,'stable');assert.ok(h.querySelector('button'))}finally{dom.window.close()}});
test('reference labels and accessibility follow actual expanded state',()=>{const dom=setup();try{const d=dom.window.document,button=d.getElementById('toggle'),body=d.querySelector('.ref-body');for(const expanded of [true,false,true]){dom.window.ReaderIOSPresentation.reference(button,body,expanded);assert.equal(button.textContent,expanded?'收起参考答案':'展开参考答案');assert.equal(button.getAttribute('aria-expanded'),String(expanded));assert.equal(body.classList.contains('open'),expanded);assert.equal(d.querySelector('.ref-toggle').classList.contains('open'),expanded)}}finally{dom.window.close()}});
test('tool request carries the explicit question number and rejects invalid numbers',()=>{const dom=setup();try{const api=dom.window.ReaderIOSPresentation;assert.equal(JSON.stringify(api.toolRequest(7)),JSON.stringify({type:'toolbox',number:7}));for(const number of [0,-1,1.5,'7',null,NaN])assert.equal(api.toolRequest(number),null)}finally{dom.window.close()}});
test('question actions use consistent accessible icons and default tool visibility is off',()=>{const dom=setup();try{const api=dom.window.ReaderIOSPresentation;for(const kind of ['tools','compare','copy','more','assessment','assessed']){const button=dom.window.document.createElement('button');api.actionIcon(button,kind);assert.ok(button.querySelector('.question-action-symbol'));assert.ok(button.getAttribute('aria-label'));assert.ok(button.classList.contains('question-action'));assert.equal(button.querySelectorAll('.question-action-symbol').length,1);assert.ok(button.querySelector('.question-action-symbol').style.maskImage.includes('data:image/png'))}assert.equal(api.toolsVisible(),false);dom.window.READER_SHOW_QUESTION_TOOLS=true;assert.equal(api.toolsVisible(),true)}finally{dom.window.close()}});
test('assessment badge exposes saved mastery and resets after the last attempt is deleted',()=>{
 const dom=setup();
 try{
  const api=dom.window.ReaderIOSPresentation,button=dom.window.document.createElement('button');
  const icons=dom.window.READER_QUESTION_ICONS;
  icons.assessment='outline-icon';icons.assessed='fill-icon';
  api.assessmentState(button,'部分掌握');
  assert.equal(button.getAttribute('aria-label'),'已自评：部分掌握');
  assert.equal(button.classList.contains('question-assessed'),true);
  assert.match(button.firstElementChild.style.maskImage,/fill-icon/);
  api.assessmentState(button);
  assert.equal(button.getAttribute('aria-label'),'作答自评');
  assert.equal(button.classList.contains('question-assessed'),false);
  assert.match(button.firstElementChild.style.maskImage,/outline-icon/);
 }finally{dom.window.close();}
});
test('iOS outline title builds semantic formula text once without half-string deduplication',()=>{
 const dom=new JSDOM(`<h2>5. 曲线 <span class="math-source" data-math-source="$y=x^3$"><mjx-container><mjx-assistive-mml><math><mi>y</mi><mo>=</mo><msup><mi>x</mi><mn>3</mn></msup></math></mjx-assistive-mml></mjx-container><span class="math-select-layer">y=x3</span></span> 与 <span class="math-source" data-math-source="$y=x$"><mjx-container><mjx-assistive-mml><math><mi>y</mi><mo>=</mo><mi>x</mi></math></mjx-assistive-mml></mjx-container><span class="math-select-layer">y=x</span></span> 围成的面积</h2><h2>4. 解 $x+x$ 与 $x+x$</h2>`,{runScripts:'outside-only'});
 dom.window.eval(fs.readFileSync('Sources/LearningCore/Resources/Reader/ios-reader.js','utf8'));
 try{
  const api=dom.window.ReaderIOSPresentation;
  const [first,second]=dom.window.document.querySelectorAll('h2');
  assert.equal(api.outlineTitle(first),'5. 曲线 y=x^3 与 y=x 围成的面积');
  assert.equal(api.outlineTitle(second),'4. 解 x+x 与 x+x');
 }finally{dom.window.close();}
});
test('iOS outline title preserves limits, fractions, roots and structured powers',()=>{
 const dom=new JSDOM('<h2>2. <span class="math-source"><mjx-container><mjx-assistive-mml><math><munder><mo>lim</mo><mrow><mi>x</mi><mo>→</mo><mn>0</mn></mrow></munder><msup><mrow><mo>(</mo><mfrac><mrow><mi>tan</mi><mo>⁡</mo><mi>x</mi></mrow><mi>x</mi></mfrac><mo>)</mo></mrow><mfrac><mn>1</mn><mrow><mn>1</mn><mo>−</mo><mi>cos</mi><mo>⁡</mo><mi>x</mi></mrow></mfrac></msup></math></mjx-assistive-mml></mjx-container><span class="math-select-layer">dup</span></span></h2><h2>7. 证明 <span class="math-source"><mjx-container><mjx-assistive-mml><math><munder><mo>lim</mo><mrow><mi>n</mi><mo>→</mo><mi>∞</mi></mrow></munder><mi>n</mi><msubsup><mo>∫</mo><mn>0</mn><mn>1</mn></msubsup><msup><mi>x</mi><mi>n</mi></msup><mi>f</mi><mo>(</mo><mi>x</mi><mo>)</mo><mi>d</mi><mi>x</mi><mo>=</mo><mi>f</mi><mo>(</mo><mn>1</mn><mo>)</mo></math></mjx-assistive-mml></mjx-container></span></h2><h2>9. <span class="math-source"><mjx-container><mjx-assistive-mml><math><msqrt><mrow><mn>1</mn><mo>+</mo><msup><mi>x</mi><mn>2</mn></msup></mrow></msqrt></math></mjx-assistive-mml></mjx-container></span></h2>',{runScripts:'outside-only'});
 dom.window.eval(fs.readFileSync('Sources/LearningCore/Resources/Reader/ios-reader.js','utf8'));
 try{
  const api=dom.window.ReaderIOSPresentation;
  const [first,second,third]=dom.window.document.querySelectorAll('h2');
  assert.equal(api.outlineTitle(first),'2. lim_(x→0)((tan x)/(x))^((1)/(1−cos x))');
  assert.equal(api.outlineTitle(second),'7. 证明 lim_(n→∞)n∫_0^1x^nf(x)dx=f(1)');
  assert.equal(api.outlineTitle(third),'9. √(1+x^2)');
 }finally{dom.window.close();}
});
test('iOS outline title falls back to LaTeX before MathJax renders',()=>{
 const dom=new JSDOM('<h3>3. <span class="math-source" data-math-source="$y=x^3$">$y=x^3$</span></h3>',{runScripts:'outside-only'});
 dom.window.eval(fs.readFileSync('Sources/LearningCore/Resources/Reader/ios-reader.js','utf8'));
 try{assert.equal(dom.window.ReaderIOSPresentation.outlineTitle(dom.window.document.querySelector('h3')),'3. y=x^3');}
 finally{dom.window.close();}
});
