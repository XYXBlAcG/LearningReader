(function(root){
'use strict';
function locate(article,quote,prefix="",suffix=""){
 if(!quote)return null;
 const normalize=value=>value.replace(/\s+/g,' ').trim();
 quote=normalize(quote);if(!quote)return null;
 const points=[];let text='';
 for(const run of root.ReaderTextMap.collect(article,{math:'token'})){
  if(text&&!text.endsWith(' ')){text+=' ';points.push(null)}
  for(const item of run.nodes){
   if(item.math){text+=root.ReaderTextMap.mathToken;points.push({math:item.math});continue}
   for(let offset=0;offset<item.node.data.length;offset++){
    const character=item.node.data[offset];
    if(/\s/.test(character)){
     if(!text.endsWith(' ')){text+=' ';points.push({node:item.node,offset})}
    }else{text+=character;points.push({node:item.node,offset})}
   }
  }
 }
 const candidates=[];prefix=normalize(prefix);suffix=normalize(suffix);
 let offset=text.indexOf(quote);
 while(offset>=0){
  const before=text.slice(0,offset).trimEnd(),after=text.slice(offset+quote.length).trimStart();
  if((!prefix||before.endsWith(prefix))&&(!suffix||after.startsWith(suffix)))candidates.push(offset);
  offset=text.indexOf(quote,offset+1);
 }
 if(!candidates.length){
  let count=0,first=-1;offset=text.indexOf(quote);
  while(offset>=0){count+=1;first=offset;offset=text.indexOf(quote,offset+1);}
  if(count===1)candidates.push(first);
 }
 if(candidates.length!==1)return null;const start=candidates[0];
 const first=points[start],last=points[start+quote.length-1];if(!first||!last)return null;
 const range=article.ownerDocument.createRange();
 if(first.math)range.setStartBefore(first.math);else range.setStart(first.node,first.offset);
 if(last.math)range.setEndAfter(last.math);else range.setEnd(last.node,last.offset+1);return range;
}
function quoteText(markdown){
 const container=document.createElement('div');container.innerHTML=root.ReaderMarkdown.render(markdown);
 for(const node of [...container.querySelectorAll(root.ReaderTextMap.mathSelector)])node.replaceWith(document.createTextNode(root.ReaderTextMap.mathToken));
 return container.textContent;
}
let highlighted=[],names=[];
function mount(article,records,onOpen){
 highlighted=[];const missing=[];
 if(!root.CSS?.highlights||!root.Highlight)return;
 for(const record of records){
  const range=locate(article,quoteText(record.quote),record.prefix,record.suffix);if(range)highlighted.push({range,id:record.id,color:/^#[0-9a-f]{6}$/i.test(record.color||"")?record.color:"#FCE7A1",underline:record.underline==="true"});else missing.push(record.id);
 }
 for(const name of names)root.CSS.highlights.delete(name);names=[];
 const styles=[];
 for(const item of highlighted){
  const name='note-'+item.color.slice(1).toLowerCase()+(item.underline?'-line':'');
  if(names.includes(name))continue;names.push(name);
  root.CSS.highlights.set(name,new root.Highlight(...highlighted.filter(x=>x.color.toLowerCase()===item.color.toLowerCase()&&x.underline===item.underline).map(x=>x.range)));
  styles.push('::highlight('+name+'){'+(item.underline?'text-decoration:underline dotted '+item.color:'background-color:'+item.color+'55')+';color:inherit}');
 }
 let style=article.ownerDocument.getElementById('annotation-colors');if(!style){style=article.ownerDocument.createElement('style');style.id='annotation-colors';article.ownerDocument.head.append(style)}style.textContent=styles.join('\n');
 article.onclick=event=>{
  if(!root.getSelection()?.isCollapsed||event.target.closest('a,button,.glossary-term'))return;
  let caret=article.ownerDocument.caretRangeFromPoint?.(event.clientX,event.clientY);
  if(!caret&&article.ownerDocument.caretPositionFromPoint){const position=article.ownerDocument.caretPositionFromPoint(event.clientX,event.clientY);if(position){caret=article.ownerDocument.createRange();caret.setStart(position.offsetNode,position.offset);caret.collapse(true)}}
  if(!caret)return;
  const found=highlighted.filter(x=>x.range.isPointInRange(caret.startContainer,caret.startOffset));
  if(found.length)onOpen(found.map(x=>x.id));
 };
 return missing;
}
root.ReaderAnnotations={locate,mount};
})(window);
