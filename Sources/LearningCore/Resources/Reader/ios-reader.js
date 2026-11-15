(function(root){
'use strict';
root.ReaderIOSPresentation={
 toolsVisible(){return root.READER_SHOW_QUESTION_TOOLS===true;},
 actionIcon(button,kind){
  const labels={tools:'查看关联工具',compare:'对照题目与答案',copy:'复制题目',success:'已复制',error:'复制失败'};
  button.classList.add('question-action');button.setAttribute('aria-label',labels[kind]);button.title=labels[kind];
  const symbol=button.ownerDocument.createElement('span');symbol.className='question-action-symbol';symbol.setAttribute('aria-hidden','true');symbol.style.maskImage='url("'+root.READER_QUESTION_ICONS[kind]+'")';button.replaceChildren(symbol);
 },
 toolRequest(number){return Number.isSafeInteger(number)&&number>0?{type:'toolbox',number}:null;},
 outlineTitle(heading){
  const copy=heading.cloneNode(true);copy.querySelectorAll('button,[data-copy-ignore]').forEach(node=>node.remove());return copy.textContent.trim();
 },
 reference(button,body,expanded){
  body.classList.toggle('open',expanded);body.previousElementSibling?.classList.toggle('open',expanded);
  button.textContent=expanded?'收起参考答案':'展开参考答案';button.setAttribute('aria-expanded',String(expanded));
 }
};
})(window);
