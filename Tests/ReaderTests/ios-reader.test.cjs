const test=require('node:test'),assert=require('node:assert/strict'),fs=require('fs'),{JSDOM}=require('jsdom');
function setup(){const dom=new JSDOM('<h3 id="stable"><span data-copy-ignore><button>⧉</button><button>对照</button></span>第 7 题</h3><button class="ref-toggle"></button><div class="ref-body"></div><button id="toggle"></button>',{runScripts:'outside-only'});dom.window.eval(fs.readFileSync('Sources/LearningCore/Resources/Reader/ios-reader.js','utf8'));dom.window.READER_QUESTION_ICONS=Object.fromEntries(['tools','compare','copy','success','error'].map(kind=>[kind,'data:image/png;base64,AA==']));return dom}
test('iOS outline titles exclude controls without changing heading anchors',()=>{const dom=setup();try{const h=dom.window.document.querySelector('h3');assert.equal(dom.window.ReaderIOSPresentation.outlineTitle(h),'第 7 题');assert.equal(h.id,'stable');assert.ok(h.querySelector('button'))}finally{dom.window.close()}});
test('reference labels and accessibility follow actual expanded state',()=>{const dom=setup();try{const d=dom.window.document,button=d.getElementById('toggle'),body=d.querySelector('.ref-body');for(const expanded of [true,false,true]){dom.window.ReaderIOSPresentation.reference(button,body,expanded);assert.equal(button.textContent,expanded?'收起参考答案':'展开参考答案');assert.equal(button.getAttribute('aria-expanded'),String(expanded));assert.equal(body.classList.contains('open'),expanded);assert.equal(d.querySelector('.ref-toggle').classList.contains('open'),expanded)}}finally{dom.window.close()}});
test('tool request carries the explicit question number and rejects invalid numbers',()=>{const dom=setup();try{const api=dom.window.ReaderIOSPresentation;assert.equal(JSON.stringify(api.toolRequest(7)),JSON.stringify({type:'toolbox',number:7}));for(const number of [0,-1,1.5,'7',null,NaN])assert.equal(api.toolRequest(number),null)}finally{dom.window.close()}});
test('question actions use consistent accessible icons and default tool visibility is off',()=>{const dom=setup();try{const api=dom.window.ReaderIOSPresentation;for(const kind of ['tools','compare','copy']){const button=dom.window.document.createElement('button');api.actionIcon(button,kind);assert.ok(button.querySelector('.question-action-symbol'));assert.ok(button.getAttribute('aria-label'));assert.ok(button.classList.contains('question-action'));assert.equal(button.querySelectorAll('.question-action-symbol').length,1);assert.ok(button.querySelector('.question-action-symbol').style.maskImage.includes('data:image/png'))}assert.equal(api.toolsVisible(),false);dom.window.READER_SHOW_QUESTION_TOOLS=true;assert.equal(api.toolsVisible(),true)}finally{dom.window.close()}});
test('assessment badge exposes saved mastery and resets after the last attempt is deleted',()=>{
 const dom=setup();
 try{
  const api=dom.window.ReaderIOSPresentation,button=dom.window.document.createElement('button');
  const icons=dom.window.READER_QUESTION_ICONS;
  icons.assessment='outline-icon';icons.assessed='fill-icon';
  api.assessmentState(button,'部分掌握');
  assert.equal(button.getAttribute('aria-label'),'已自评 · 部分掌握');
  assert.equal(button.classList.contains('question-assessed'),true);
  assert.match(button.firstElementChild.style.maskImage,/fill-icon/);
  api.assessmentState(button);
  assert.equal(button.getAttribute('aria-label'),'作答自评');
  assert.equal(button.classList.contains('question-assessed'),false);
  assert.match(button.firstElementChild.style.maskImage,/outline-icon/);
 }finally{dom.window.close();}
});
