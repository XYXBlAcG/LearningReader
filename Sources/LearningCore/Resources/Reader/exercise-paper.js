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
 async function render(payload,nativeTex=false,section='questions'){
  const article=document.getElementById('article');
  const template=document.createElement('template');template.innerHTML=payload.html;
  const paper=template.content.querySelector('article.paper')||template.content;
  const answers=paper.querySelector('.paper-answers');
  window.ReaderPaperHasAnswers=!!answers;
  if(section==='answers'){
   if(!answers){article.replaceChildren();return false;}
   article.replaceChildren(answers);
  }else{
   answers?.remove();
   article.replaceChildren(...paper.childNodes);
  }
  document.body.dataset.section=section;
  const sources=[...article.querySelectorAll('[data-math-source]')].map(node=>({source:node.dataset.mathSource || node.textContent,block:node.dataset.mathBlock==='true'}));
  window.ReaderPaperFormulaSources=sources;window.ReaderPaperNative=nativeTex;
  if(nativeTex){await document.fonts?.ready;return true;}
  await MathJax.startup.promise;await MathJax.typesetPromise([article]);
  if(article.querySelector('[data-mjx-error],mjx-merror,[data-mml-node="merror"]'))throw new Error('存在无法排版的公式，请核对原文。');
  await Promise.all([...article.querySelectorAll('img')].map(image=>image.decode()));
  await document.fonts.ready;
  return true;
 }
 async function collectFormulas(){
  const article=document.getElementById('article'),sources=window.ReaderPaperFormulaSources || [];
  const nodes=window.ReaderPaperNative ? [...article.querySelectorAll('[data-math-source]')] : [...article.querySelectorAll('mjx-container')];
  if(nodes.length!==sources.length)return {formulas:[],mismatch:true,expected:sources.length,actual:nodes.length};
  const formulas=nodes.map((node,index)=>{
   const id=String(index),rect=node.getBoundingClientRect(),source=sources[index];
   const parentWidth=source.block ? article.clientWidth : (node.parentElement?.clientWidth || article.clientWidth);
   node.dataset.texId=id;
   return {id,source:source.source,block:source.block,fontSize:parseFloat(getComputedStyle(node).fontSize) || 11,maxWidth:Math.max(1,parentWidth)};
  });
  return {formulas,mismatch:false,expected:sources.length,actual:nodes.length};
 }
 async function applyFormulas(images){
  for(const item of images){
   const container=document.querySelector('[data-tex-id="'+item.id+'"]');
   if(!container)continue;
   const image=document.createElement('img');
   image.className='tex-formula'+(item.block?' tex-formula-block':'');
   image.src=item.data;image.alt='';
   image.style.width=item.width+'px';image.style.height=item.height+'px';
   if(!item.block){image.style.display='inline-block';image.style.verticalAlign='middle';}
   container.replaceWith(image);
  }
  await Promise.all([...document.getElementById('article').querySelectorAll('img')].map(image=>image.decode().catch(()=>{})));
  const remaining=[...document.getElementById('article').querySelectorAll('[data-math-source][data-tex-id]')];
  if(remaining.length){await MathJax.startup.promise;await MathJax.typesetPromise(remaining).catch(()=>{});}
  return true;
 }
 root.ReaderPaper={prepare,render,collectFormulas,applyFormulas};
})(window);
