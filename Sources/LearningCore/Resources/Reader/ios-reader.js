(function(root){
'use strict';

const MATH_UNSUPPORTED={};
function mathEscape(value){return String(value??'');}
function cleanInline(value){
 return mathEscape(value)
  .replace(/​/g,'')
  .replace(/[⁡⁣]/g,' ')
  .replace(/⁢/g,'')
  .replace(/ /g,' ')
  .replace(/\s+/g,' ')
  .replace(/\s+([,.;:，。；：])/g,'$1')
  .trim();
}
function mathMLText(node){
 if(!node)return '';
 if(node.nodeType===3)return node.nodeValue||'';
 if(node.nodeType!==1)return '';
 const tag=(node.localName||node.tagName||'').toLowerCase();
 const children=()=>[...node.childNodes].map(mathMLText).join('');
 const text=()=>cleanInline([...node.childNodes].map(mathMLText).join(''));
 switch(tag){
  case 'math': case 'mrow': case 'mstyle': case 'mpadded': case 'menclose': case 'merror': case 'mtd': case 'mtr':
   return children();
  case 'mi': case 'mn': case 'mtext': case 'ms':
   return text();
  case 'mo': {
   const raw=[...node.childNodes].map(mathMLText).join('');
   if(raw.includes('⁡')||raw.includes('⁣'))return ' ';
   if(raw.includes('⁢'))return '';
   let value=cleanInline(raw);
   if(['∫','∬','∭','∮','∑','∏','∐'].includes(value))return value+' ';
   return value;
  }
  case 'mspace': return ' ';
  case 'none': case 'mprescripts': case 'annotation': case 'annotation-xml': return '';
  case 'mphantom': return '';
  case 'semantics': {
   const first=node.firstElementChild;
   return first?mathMLText(first):'';
  }
  case 'msup': {
   const base=(node.children[0]?mathMLText(node.children[0]):'').trim();
   const sup=(node.children[1]?mathMLText(node.children[1]):'').trim();
   if(/^[′″‴⁗']+$/.test(sup))return base+sup;
   return base+'^'+groupScript(sup);
  }
  case 'msub': {
   const base=(node.children[0]?mathMLText(node.children[0]):'').trim();
   const sub=node.children[1]?mathMLText(node.children[1]):'';
   return base+'_'+groupScript(sub);
  }
  case 'msubsup': {
   const base=(node.children[0]?mathMLText(node.children[0]):'').trim();
   const sub=node.children[1]?mathMLText(node.children[1]):'';
   const sup=node.children[2]?mathMLText(node.children[2]):'';
   return base+'_'+groupScript(sub)+'^'+groupScript(sup);
  }
  case 'mfrac': {
   const num=(node.children[0]?mathMLText(node.children[0]):'').trim();
   const den=(node.children[1]?mathMLText(node.children[1]):'').trim();
   return '('+num+')/('+den+')';
  }
  case 'msqrt': return '√('+children()+')';
  case 'mroot': {
   const base=node.children[0]?mathMLText(node.children[0]):'';
   const index=node.children[1]?mathMLText(node.children[1]):'';
   return '√['+index+']('+base+')';
  }
  case 'munder': {
   const base=(node.children[0]?mathMLText(node.children[0]):'').trim();
   const under=node.children[1]?mathMLText(node.children[1]):'';
   return base+'_'+groupScript(under);
  }
  case 'mover': {
   const base=(node.children[0]?mathMLText(node.children[0]):'').trim();
   const over=node.children[1]?mathMLText(node.children[1]):'';
   if(over==='→'||over==='⃗')return 'vec('+base+')';
   if(['‾','¯','_'].includes(over))return groupScript(base)+'‾';
   if(['ˆ','^'].includes(over))return groupScript(base)+'ˆ';
   if(['˙','.'].includes(over))return groupScript(base)+'˙';
   if(['˜','~'].includes(over))return groupScript(base)+'˜';
   return base+'^'+groupScript(over);
  }
  case 'munderover': {
   const base=(node.children[0]?mathMLText(node.children[0]):'').trim();
   const under=node.children[1]?mathMLText(node.children[1]):'';
   const over=node.children[2]?mathMLText(node.children[2]):'';
   return base+'_'+groupScript(under)+'^'+groupScript(over);
  }
  case 'mfenced': {
   const [open,close]=[node.getAttribute('open')||'(',node.getAttribute('close')||')'];
   const seps=(node.getAttribute('separators')||',').trim()||',';
   const items=[...node.children].map(mathMLText);
   return open+items.join(seps.charAt(0)||',')+close;
  }
  case 'mtable': {
   const rows=[...node.children].filter(child=>(child.localName||child.tagName||'').toLowerCase()==='mtr').map(mathMLText);
   return rows.join('; ');
  }
  case 'mmultiscripts': throw MATH_UNSUPPORTED;
  default: throw MATH_UNSUPPORTED;
 }
}
function wrappedGroup(value){
 const text=cleanInline(value);
 if(/^[A-Za-z0-9Ͱ-Ͽ∞∞]$/.test(text))return text;
 if(/^\([^()]*\)$/.test(text))return text;
 let depth=0;
 for(let i=0;i<text.length;i++){
  if(text[i]==='(')depth++;
  else if(text[i]===')'){
   depth--;
   if(depth<0)return '('+text+')';
   if(depth===0&&i<text.length-1)return '('+text+')';
  }
 }
 return depth===0&&text.startsWith('(')&&text.endsWith(')')?text:'('+text+')';
}
function groupScript(value){return wrappedGroup(value);}
function latexFallback(raw){
 return cleanInline(String(raw||'')
  .replace(/^\$\$?|\$\$?$/g,'')
  .replace(/^\\\(|\\\)$/g,'')
  .replace(/^\\\[|\\\]$/g,'')
  .replace(/\\[,;:! ]/g,' ')
  .replace(/\\(left|right)\b/g,'')
  .replace(/\\frac\{([^{}]*)\}\{([^{}]*)\}/g,'($1)/($2)')
  .replace(/\\sqrt\{([^{}]*)\}/g,'√($1)')
  .replace(/\\pi\b/g,'π').replace(/\\infty\b/g,'∞').replace(/\\to\b/g,'→')
  .replace(/\\times\b/g,'×').replace(/\\cdot\b/g,'·').replace(/\\div\b/g,'÷')
  .replace(/\\le\b|\\leq\b/g,'≤').replace(/\\ge\b|\\geq\b/g,'≥')
  .replace(/\\ne\b|\\neq\b/g,'≠').replace(/\\pm\b/g,'±')
  .replace(/\\int\b/g,'∫').replace(/\\sum\b/g,'∑').replace(/\\lim\b/g,'lim')
  .replace(/\\sin\b/g,'sin').replace(/\\cos\b/g,'cos').replace(/\\tan\b/g,'tan')
  .replace(/\\ln\b/g,'ln').replace(/\\log\b/g,'log')
  .replace(/[{}]/g,' ')
  .trim());
}
function mathContainerText(node){
 const math=node.querySelector?.('mjx-assistive-mml math')||(node.matches?.('math')?node:null);
 if(math){
  try{const value=cleanInline(mathMLText(math));if(value)return value;}catch(error){if(error!==MATH_UNSUPPORTED)return '';}
 }
 return '';
}
function mathSourceText(node){
 const math=mathContainerText(node);
 if(math)return math;
 return latexFallback(node.dataset?.mathSource||'');
}
function outlineTitle(heading){
 if(!heading)return '';
 const ignored='button,[data-copy-ignore],mjx-assistive-mml,.math-select-anchor';
 const parts=[];
 const walk=node=>{
  if(node.nodeType===3){
   parts.push((node.nodeValue||'').replace(/\$([^$\n]+)\$/g,(_,body)=>latexFallback(body)));
   return;
  }
  if(node.nodeType!==1)return;
  if(node.matches?.(ignored))return;
  if(node.matches?.('.math-source')){parts.push(mathSourceText(node));return;}
  if(node.matches?.('mjx-container')){const value=mathContainerText(node);if(value)parts.push(value);return;}
  if(node.matches?.('script,style,svg,math')){if(node.matches?.('math')){try{parts.push(mathMLText(node));}catch(error){}}return;}
  for(const child of node.childNodes)walk(child);
 };
 walk(heading);
 return cleanInline(parts.join(''));
}
root.ReaderIOSPresentation={
 toolsVisible(){return root.READER_SHOW_QUESTION_TOOLS===true;},
 actionIcon(button,kind){
  const labels={tools:'查看关联工具',more:'题目操作',compare:'对照题目与答案',copy:'复制题目',assessment:'作答自评',assessed:'已自评',success:'已复制',error:'复制失败'};
  button.classList.add('question-action');button.setAttribute('aria-label',labels[kind]);button.title=labels[kind];
  const symbol=button.ownerDocument.createElement('span');symbol.className='question-action-symbol';symbol.setAttribute('aria-hidden','true');symbol.style.maskImage='url("'+root.READER_QUESTION_ICONS[kind]+'")';button.replaceChildren(symbol);
 },
 assessmentState(button, mastery){
  const assessed=typeof mastery==='string'&&mastery.length>0;
  this.actionIcon(button,assessed?'assessed':'assessment');
  button.classList.toggle('question-assessed',assessed);
  if(assessed){
   const label='已自评：'+mastery;
   button.setAttribute('aria-label',label);button.title=label;
  }
 },
 toolRequest(number){return Number.isSafeInteger(number)&&number>0?{type:'toolbox',number}:null;},
 outlineTitle(heading){return outlineTitle(heading);},
 reference(button,body,expanded){
  body.classList.toggle('open',expanded);
  const doc=body.ownerDocument;
  const toggle=(body.id&&doc.querySelector('.ref-toggle[aria-controls="'+body.id+'"]'))||
   body.previousElementSibling?.querySelector?.('.ref-toggle')||
   (body.previousElementSibling?.classList?.contains('ref-toggle')?body.previousElementSibling:null);
  toggle?.classList.toggle('open',expanded);toggle?.setAttribute('aria-expanded',String(expanded));
  button.textContent=expanded?'收起参考答案':'展开参考答案';button.setAttribute('aria-expanded',String(expanded));
 }
};
})(window);
