import Foundation

enum WebAnnotationsScript {
    static let source = #"""
    (function(root){
     'use strict';
     let saved=null,names=[],clickHandler=null;
     const normalize=value=>String(value||'').replace(/\s+/g,' ').trim();
     function textMap(){
      const points=[];let text='';
      const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT,{acceptNode(node){
       const parent=node.parentElement;
       if(!parent||parent.closest('script,style,noscript,textarea,input,select,button,[hidden],[aria-hidden="true"]'))return NodeFilter.FILTER_REJECT;
       return node.nodeValue&&node.nodeValue.trim()?NodeFilter.FILTER_ACCEPT:NodeFilter.FILTER_REJECT;
      }});
      while(walker.nextNode()){
       const node=walker.currentNode;
       if(text&&!text.endsWith(' ')){text+=' ';points.push(null)}
       for(let i=0;i<node.nodeValue.length;i++){
        const ch=node.nodeValue[i];
        if(/\s/.test(ch)){if(!text.endsWith(' ')){text+=' ';points.push({node,offset:i})}}
        else{text+=ch;points.push({node,offset:i})}
       }
      }
      return {text,points};
     }
     function locate(quote,prefix,suffix){
      quote=normalize(quote);if(!quote)return null;
      const {text,points}=textMap(),candidates=[];prefix=normalize(prefix);suffix=normalize(suffix);
      let offset=text.indexOf(quote);
      while(offset>=0){
       const before=text.slice(0,offset).trimEnd(),after=text.slice(offset+quote.length).trimStart();
       if((!prefix||before.endsWith(prefix))&&(!suffix||after.startsWith(suffix)))candidates.push(offset);
       offset=text.indexOf(quote,offset+1);
      }
      if(!candidates.length){
       let count=0,first=-1;offset=text.indexOf(quote);
       while(offset>=0){count+=1;first=offset;offset=text.indexOf(quote,offset+1)}
       if(count===1)candidates.push(first);
      }
      if(candidates.length!==1)return null;
      const start=candidates[0],first=points[start],last=points[start+quote.length-1];
      if(!first||!last)return null;
      const range=document.createRange();range.setStart(first.node,first.offset);range.setEnd(last.node,last.offset+1);return range;
     }
     function capture(){
      const selection=document.getSelection();
      if(!selection||!selection.rangeCount||selection.isCollapsed)return null;
      const range=selection.getRangeAt(0);
      if(!document.body.contains(range.startContainer)||!document.body.contains(range.endContainer))return null;
      const text=selection.toString().trim();if(!text)return null;
      const {text:plain,points}=textMap();let prefix='',suffix='';
      for(let i=0;i<points.length;i++){const point=points[i];if(point&&point.node===range.startContainer&&point.offset===range.startOffset){prefix=plain.slice(Math.max(0,i-60),i);break}}
      for(let i=points.length-1;i>=0;i--){const point=points[i];if(point&&point.node===range.endContainer&&point.offset===range.endOffset-1){suffix=plain.slice(i+1,i+61);break}}
      return {identity:location.href,path:location.href,kind:'html',courseID:'local-html',title:document.title,text,document:document.body.innerText,prefix,suffix};
     }
     function snapshot(){saved=capture();return saved}
     function material(){const value=saved||capture();saved=null;return value}
     function apply(records){
      const list=records||[];
      if(!root.CSS?.highlights||!root.Highlight)return [];
      for(const name of names)root.CSS.highlights.delete(name);names=[];
      const relevant=list.filter(record=>!record.path||normalize(record.path)===normalize(location.href));
      const highlights=[];
      for(const record of relevant){
       const range=locate(record.quote,record.prefix,record.suffix);if(!range)continue;
       highlights.push({range,id:record.id,color:/^#[0-9a-f]{6}$/i.test(record.color||'')?record.color:'#FCE7A1',underline:record.underline==='true'});
      }
      const styles=[];
      for(const item of highlights){
       const name='web-note-'+item.color.slice(1).toLowerCase()+(item.underline?'-line':'');
       if(names.includes(name))continue;names.push(name);
       root.CSS.highlights.set(name,new root.Highlight(...highlights.filter(x=>x.color.toLowerCase()===item.color.toLowerCase()&&x.underline===item.underline).map(x=>x.range)));
       styles.push('::highlight('+name+'){'+(item.underline?'text-decoration:underline dotted '+item.color:'background-color:'+item.color+'55')+';color:inherit}');
      }
      let style=document.getElementById('web-annotation-colors');
      if(!style){style=document.createElement('style');style.id='web-annotation-colors';document.head.append(style)}
      style.textContent=styles.join('\n');
      if(clickHandler)document.removeEventListener('click',clickHandler);
      clickHandler=event=>{
       if(!root.getSelection()?.isCollapsed||event.target.closest('a,button,input,textarea,select'))return;
       let caret=document.caretRangeFromPoint?.(event.clientX,event.clientY);
       if(!caret&&document.caretPositionFromPoint){const position=document.caretPositionFromPoint(event.clientX,event.clientY);if(position){caret=document.createRange();caret.setStart(position.offsetNode,position.offset);caret.collapse(true)}}
       if(!caret)return;
       const found=highlights.filter(x=>x.range.isPointInRange(caret.startContainer,caret.startOffset));
       if(found.length)root.webkit?.messageHandlers?.webAnnotation?.postMessage({type:'webAnnotation',ids:found.map(x=>x.id)});
      };
      document.addEventListener('click',clickHandler);
      return highlights.map(x=>x.id);
     }
     root.WebAnnotations={apply,snapshot,material};
    })(window);
    """#
}
