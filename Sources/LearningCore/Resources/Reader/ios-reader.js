(function(root){
'use strict';
root.ReaderIOSPresentation={
 toolsVisible(){return root.READER_SHOW_QUESTION_TOOLS===true;},
 actionIcon(button,kind){
  const paths={tools:'M14 6a5 5 0 0 0-6 6L3 17l4 4 5-5a5 5 0 0 0 6-6l-3 3-4-4 3-3Z',compare:'M3 4h7v16H3z M14 4h7v16h-7z',copy:'M9 9h12v12H9z M5 15H3V3h12v2',success:'m4 12 5 5L20 6',error:'M12 4v10 M12 18v1'};
  const labels={tools:'查看关联工具',compare:'对照题目与答案',copy:'复制题目',success:'已复制',error:'复制失败'};
  button.classList.add('question-action');button.setAttribute('aria-label',labels[kind]);button.title=labels[kind];
  button.innerHTML='<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="'+paths[kind]+'"/></svg>';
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
