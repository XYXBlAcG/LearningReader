(function(root){
 'use strict';
 async function prepare(source,options={},resolve){
  const document=root.document,content=document.createElement('div'),body=document.createElement('section'),answers=document.createElement('section');
  content.innerHTML=ReaderMarkdown.render(source);
  const checkpoints=[...content.querySelectorAll('[data-checkpoint]')];
  for(const [index,box] of checkpoints.entries()){
   const q=JSON.parse(box.dataset.checkpoint);box.removeAttribute('data-checkpoint');box.className='paper-question';
   const heading=document.createElement('h3');heading.textContent='随堂自测 '+(index+1);box.prepend(heading);
   const answer=document.createElement('section'),title=document.createElement('h3');title.textContent='随堂自测 '+(index+1)+' 参考答案';answer.append(title);
   const text=document.createElement('div');text.innerHTML=ReaderMarkdown.render(q.options.map((o,i)=>(q.correct.includes(o.id)?'**正确选项 ':'**非正确选项 ')+String.fromCharCode(65+i)+'：** '+o.feedback).join('\n\n')+'\n\n'+q.explanation,value=>value,false);answer.append(text);answers.append(answer);
  }
  const warnings=[],ancestors=[];let answerLevel=null,referenceCount=0;
  for(const node of [...content.children]){
   const level=/^H[1-6]$/.test(node.tagName)?Number(node.tagName[1]):null;
   if(level!==null&&answerLevel!==null&&level<=answerLevel)answerLevel=null;
   if(answerLevel===null&&level!==null){
    while(ancestors.length&&ancestors.at(-1).level>=level)ancestors.pop();
    if(ReaderExerciseCopy.isReferenceHeading(node)){
     for(const ancestor of ancestors.filter(item=>item.level>1)){
      const label=ancestor.node.textContent.trim();
      const question=ReaderExerciseCopy.questionLabel(label.replace(/^(第\s*\d+\s*题)[：:\s].*$/, '$1'));
      if(question){const heading=document.createElement(ancestor.node.tagName);heading.textContent=question.display;answers.append(heading);}
      else if(!/^(?:题目|试题|练习题)[:：]?$/.test(label))answers.append(ancestor.node.cloneNode(true));
     }
     answerLevel=level;referenceCount++;
    }else ancestors.push({level,node});
   }
   (answerLevel!==null?answers:body).append(node);
  }
  if(!referenceCount&&!checkpoints.length)warnings.push('未找到明确的参考答案分区，请在预览中核对是否包含答案。');
  if(options.excludeKnowledge){
   for(const section of [body,answers]){
    let skipped=null;
    for(const node of [...section.children]){
     const level=/^H[1-6]$/.test(node.tagName)?Number(node.tagName[1]):null;
     if(skipped!==null&&level!==null&&level<=skipped)skipped=null;
     const name=node.textContent.trim().replace(/^(?:[（(]?\d+(?:\.\d+)*[）)]?|[一二三四五六七八九十]+)[.、．\s]+/,'');
     const auxiliary=/^(?:知识(?:链接|连接)|知识关联|相关笔记|相关知识)(?:$|[:：（(\s])/;
     if(level!==null&&auxiliary.test(name))skipped=level;
     if(level===null&&auxiliary.test(name)){
      const next=node.nextElementSibling;
      if(next?.matches('ul,ol')&&next.querySelector('a')&&!next.querySelector('[data-math-source],[data-checkpoint]'))next.remove();
      node.remove();continue;
     }
     for(const nested of [...node.querySelectorAll('blockquote,p,li')])if(auxiliary.test(nested.textContent.trim()))nested.remove();
     if(skipped!==null)node.remove();
    }
   }
  }
  if(options.questionsOnly){
   for(const section of [body,answers]){
    let skipped=null;
    for(const node of [...section.children]){
     const level=/^H[1-6]$/.test(node.tagName)?Number(node.tagName[1]):null;
     if(skipped!==null&&level!==null&&level<=skipped)skipped=null;
     if(level!==null&&/^(?:知识链接|知识关联|相关笔记|相关知识|延伸阅读|参考资料|参考文献|学习建议|导读|引文|来源)[:：]?$/.test(node.textContent.trim()))skipped=level;
     if(skipped!==null)node.remove();
    }
   }
   const noise=/^(?:反馈(?:入口)?|意见反馈|纠错|报错|提交(?:反馈)?|回到(?:顶部|目录)?|返回(?:目录|首页)?|上一篇|下一篇|上一节|下一节|版权|声明)(?:入口|链接)?$/;
   for(const section of [body,answers]){
    for(const node of [...section.children]){
     const text=node.textContent.trim();
     if(text&&noise.test(text)&&!node.matches('ol,ul,table,pre')&&!node.querySelector('[data-math-source],img,table,ol,ul,pre'))node.remove();
    }
   }
   const children=[...body.children],questions=ReaderExerciseCopy.questionRanges(children,false);
   const first=questions[0]?.listIndex ?? children.findIndex(n=>n.classList.contains('paper-question'));
   let shared=null,omitted=false;
   for(const [index,node] of children.entries()){
    if(index>=first||first<0)break;
    const level=/^H[1-6]$/.test(node.tagName)?Number(node.tagName[1]):null;
    if(shared!==null&&level!==null&&level<=shared)shared=null;
    if(level!==null&&/共用材料|公共题设|公共条件|题设|作答要求|注意事项|考试说明/.test(node.textContent))shared=level;
    if(level!==null||shared!==null||node.matches('img,table,[data-math-source]')||node.querySelector('img,table,[data-math-source]')||/^(?:设|已知|以下各题|本题|请计算|请证明|作答)/.test(node.textContent.trim()))continue;
    node.remove();omitted=true;
   }
   if(omitted)warnings.push('已省略题前导读；请核对共用题设，需要时开启“保留完整正文”。');
   if(first<0)warnings.push('未能确定题目范围，已保留未识别正文，请核对预览。');
  }
  const blockSelector='p,div,section,blockquote,pre,table,ol,ul,h1,h2,h3,h4,h5,h6,img,figure,hr,[data-math-block="true"]';
  const nodes=[...body.children],ranges=ReaderExerciseCopy.questionRanges(nodes,false);
  for(const range of [...ranges].reverse()){
   const parent=nodes[range.listIndex],item=range.itemIndex===null?parent:[...parent.children].filter(n=>n.tagName==='LI')[range.itemIndex];
   const group=document.createElement(range.itemIndex===null?'section':'div');group.className='paper-question';
   if(range.itemIndex===null){item.before(group);group.append(item);}else{item.append(group);while(item.firstChild!==group)group.append(item.firstChild);}
   group.append(...nodes.slice(range.listIndex+1,range.endIndex));
   if(options.space==='medium'||options.space==='large'){
    group.dataset.space=options.space;
    const tail=document.createElement('div');tail.className='paper-tail';
    const last=[...group.childNodes].filter(node=>node.nodeType!==3||node.textContent.trim()).at(-1);
    if(last){
     const ending=[last];let previous=last.previousSibling;
     if(!(last.nodeType===1&&last.matches(blockSelector))){
      while(previous&&!(previous.nodeType===1&&previous.matches(blockSelector))){ending.unshift(previous);previous=previous.previousSibling;}
     }
     tail.append(...ending);
    }
    const space=document.createElement('div');space.className='paper-space';space.setAttribute('aria-hidden','true');
    tail.append(space);group.append(tail);
   }
  }
  if(!ranges.length&&!checkpoints.length)warnings.push('未识别到标准题号，已保留正文，请核对整套题是否完整。');
  const output=document.createElement('article');output.className='paper';output.append(body);
  if(options.answers&&(referenceCount||checkpoints.length)){answers.className='paper-answers';output.append(answers);}
  const images=new Map();
  for(const image of [...output.querySelectorAll('img')]){
   const src=image.getAttribute('src')||'';
   if(/\.html?(?:[?#]|$)/i.test(src)){
    const label=document.createElement('p');label.textContent='交互内容：'+(image.alt||src)+'（请在应用中查看）';image.replaceWith(label);
    warnings.push('交互网页无法打印，已保留文字提示。');continue;
   }
   try{
    if(!images.has(src))images.set(src,await ReaderStudyQuestions.imageData(src,resolve));
    image.src=images.get(src);
   }catch(error){throw new Error('题图导出失败：'+error.message);}
  }
  output.querySelectorAll('video,audio,iframe').forEach(node=>{const label=document.createElement('p');label.textContent='多媒体内容请在应用中查看。';node.replaceWith(label);warnings.push('多媒体内容无法打印。');});
  return {title:options.title||'练习试卷',html:output.outerHTML,questionCount:ranges.length+checkpoints.length,warnings:[...new Set(warnings)]};
 }
 function compose(items,title,includeAnswers){
  const paper=document.createElement('article'),body=document.createElement('section'),answers=document.createElement('section');
  paper.className='paper';answers.className='paper-answers';paper.append(body);
  if(includeAnswers)paper.append(answers);
  for(const [index,item] of items.entries()){
   for(const [section,source] of [[body,item.question],...(includeAnswers?[[answers,item.answer||'原课程未提供参考答案。']]:[])]){
    const block=document.createElement('section'),heading=document.createElement('h3'),content=document.createElement('div');
    block.className=section===body?'paper-question':'';
    heading.textContent='第 '+(index+1)+' 题';
    content.innerHTML=ReaderMarkdown.render(source);
    if(/^H[1-6]$/.test(content.firstElementChild?.tagName||'')&&ReaderExerciseCopy.questionLabel(content.firstElementChild.textContent))content.firstElementChild.remove();
    block.append(heading,...content.childNodes);section.append(block);
   }
  }
  return {title,html:paper.outerHTML,questionCount:items.length,warnings:[]};
 }
 function composeSections(title,blocks,solutions){
  const paper=document.createElement('article'),body=document.createElement('section');
  paper.className='paper';paper.append(body);
  const add=(parent,entries)=>{
   const headings=[];
   for(const block of entries){
    const section=document.createElement('section');
    if(block.keepTogether)section.className='paper-question';
    if(block.heading){
     const heading=document.createElement(block.isQuestion?'h3':'h2');
     heading.textContent=block.heading;
     if(!block.markdown.trim()&&!block.imageURL&&!block.lines){headings.push(heading);continue;}
     section.append(heading);
    }
    if(/^data:image\/(png|jpeg);base64,/.test(block.imageURL||'')){
     const image=document.createElement('img');image.src=block.imageURL;image.alt=block.imageAlt||'';
     image.className='paper-illustration';section.append(image);
    }
    const content=document.createElement('div');
    content.innerHTML=ReaderMarkdown.render(block.markdown);
    section.append(...content.childNodes);
    for(let index=0;index<block.lines;index++){
     const line=document.createElement('div');line.className='paper-writing-line';section.append(line);
    }
    if(headings.length||(block.isQuestion&&!block.keepTogether)){
     const lead=document.createElement('div');lead.className='paper-tail';
     const children=[...section.children];
     const end=children.findIndex(node=>block.isQuestion&&!block.keepTogether
      ? node.classList.contains('paper-writing-line') : !/^H[1-6]$/.test(node.tagName));
     lead.append(...headings.splice(0),...children.slice(0,end<0?children.length:end+1));
     section.prepend(lead);
    }
    parent.append(section);
   }
   parent.append(...headings);
  };
  add(body,blocks);
  if(solutions.length){
   const appendix=document.createElement('section');appendix.className='paper-answers';
   add(appendix,solutions);paper.append(appendix);
  }
  return {title,html:paper.outerHTML,questionCount:blocks.filter(block=>block.isQuestion).length,warnings:[]};
 }
 function mount(payload,section){
  const article=document.getElementById('article');
  const template=document.createElement('template');template.innerHTML=payload.html;
  const paper=template.content.querySelector('article.paper')||template.content;
  const answers=paper.querySelector('.paper-answers');
  window.ReaderPaperHasAnswers=!!answers;
  if(section==='answers'){
   if(!answers){article.replaceChildren();return null;}
   article.replaceChildren(answers);
  }else{
   answers?.remove();
   article.replaceChildren(...paper.childNodes);
  }
  document.body.dataset.section=section;
  return article;
 }
 async function render(payload,section='questions'){
  const article=mount(payload,section);
  if(!article)return false;
  await document.fonts.ready;
  await MathJax.startup.promise;
  await MathJax.typesetPromise([article]);
  if(article.querySelector('[data-mjx-error],mjx-merror,[data-mml-node="merror"]'))throw new Error('存在无法排版的公式，请核对原文。');
  await Promise.all([...article.querySelectorAll('img')].map(image=>image.decode()));
  for(const container of article.querySelectorAll('mjx-container[display="true"]')){
   const svg=container.querySelector('svg');
   const width=container.clientWidth;
   if(svg&&width>0&&svg.getBoundingClientRect().width>width){
    svg.style.width=width+'px';
    svg.style.height='auto';
   }
  }
  return true;
 }
 function answerSheet(title,count){
  const paper=document.createElement('article'),section=document.createElement('section');
  paper.className='paper';section.className='paper-sheet';
  const heading=document.createElement('h1');heading.textContent=(title||'练习试卷')+' · 答题卡';
  const meta=document.createElement('p');meta.className='paper-sheet-meta';
  meta.textContent='姓名 ____________　　日期 ____________　　得分 ____________';
  section.append(heading,meta);
  const tip=document.createElement('p');tip.className='paper-sheet-tip';
  tip.textContent='选择题在对应字母上涂黑；解答题请在题目页作答。';
  section.append(tip);
  const table=document.createElement('table');table.className='paper-sheet-grid';
  const columns=4;
  let row=null;
  for(let number=1;number<=count;number++){
    if((number-1)%columns===0){row=document.createElement('tr');table.append(row);}
    const cell=document.createElement('td');
    const label=document.createElement('span');label.className='paper-sheet-number';label.textContent=String(number);
    cell.append(label);
    for(const letter of ['A','B','C','D']){
      const bubble=document.createElement('span');bubble.className='paper-sheet-bubble';bubble.textContent=letter;cell.append(bubble);
    }
    row.append(cell);
  }
  table.querySelectorAll('tr').forEach(item=>{
    while(item.children.length<columns){const empty=document.createElement('td');empty.className='paper-sheet-empty';item.append(empty);}
  });
  section.append(table);
  paper.append(section);
  return {title:paper.querySelector('h1').textContent,html:paper.outerHTML,questionCount:count,warnings:[]};
 }
 root.ReaderPaper={compose,composeSections,prepare,mount,render,answerSheet};
})(window);
