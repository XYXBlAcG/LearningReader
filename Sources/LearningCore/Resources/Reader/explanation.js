(function(root) {
  'use strict';
  function identity(current, article) {
    return current && typeof current.source === 'string' && article && article.getAttribute('aria-busy') !== 'true' ? current.kind + ':' + current.path : '';
  }

  function surroundingContext(article, range) {
    try {
      const selector = 'p,li,h1,h2,h3,h4,h5,h6,blockquote,pre,td,th,figcaption,dd,dt';
      let node = range.startContainer;
      if (!node || !article.contains(node)) return '';
      if (node.nodeType !== 1) node = node.parentElement;
      if (!node) return '';
      let focus = node.closest(selector);
      if (!focus || !article.contains(focus)) {
        focus = node;
        while (focus && focus.parentElement && focus.parentElement !== article && article.contains(focus.parentElement)) {
          focus = focus.parentElement;
        }
      }
      if (!focus || !article.contains(focus)) return '';
      const parts = [];
      const push = (el, limit) => {
        if (!el || !article.contains(el)) return;
        const text = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
        if (!text) return;
        parts.push(text.length > limit ? text.slice(0, limit) + '…' : text);
      };
      const parent = focus.parentElement;
      const siblings = parent ? Array.from(parent.children) : [];
      const index = siblings.indexOf(focus);
      if (index >= 0) {
        if (index > 0) push(siblings[index - 1], 800);
        push(focus, 1200);
        if (index + 1 < siblings.length) push(siblings[index + 1], 800);
      } else {
        push(focus, 1200);
      }
      if (!parts.length) push(focus, 1200);
      let text = parts.join('\n\n').trim();
      if (text.length > 2400) text = text.slice(0, 2400) + '…';
      return text;
    } catch (error) {
      return '';
    }
  }

  function course(current, article, title, sourceRange = null) {
    const id = identity(current, article);
    if (!id || !article) return null;
    let range = sourceRange;
    if (range) {
      if (range.collapsed) return null;
    } else {
      const selection = article.ownerDocument.getSelection();
      if (!selection?.rangeCount || selection.isCollapsed) return null;
      range = selection.getRangeAt(0);
    }
    if (!article.contains(range.startContainer) || !article.contains(range.endContainer)) return null;
    const text = ReaderSelectionCopy.selectionMarkdown(article, range);
    if (!text?.trim()) return null;
    const item=typeof ReaderStudyQuestions!=='undefined'?ReaderStudyQuestions.selected(article,current.questions||[],range):null;
    let prefix='',suffix='';
    if(root.ReaderTextMap){
      for(const run of root.ReaderTextMap.collect(article,{math:'token'})){
        const start=run.nodes.find(n=>n.node===range.startContainer),end=run.nodes.find(n=>n.node===range.endContainer);
        if(start&&end){prefix=run.text.slice(Math.max(0,start.start+range.startOffset-60),start.start+range.startOffset);suffix=run.text.slice(end.start+range.endOffset,end.start+range.endOffset+60);break;}
      }
    }
    const context = surroundingContext(article, range);
    return {identity:id,text,title,document:current.source,question:item?.question||text,anchor:item?.anchor||'',prefix,suffix,context};
  }

  function webpage(document, sourceRange = null) {
    const body = document.body;
    let range = sourceRange;
    if (range) {
      if (range.collapsed) return null;
    } else {
      const selection = document.getSelection();
      if (!body || !selection?.rangeCount || selection.isCollapsed) return null;
      range = selection.getRangeAt(0);
    }
    if (!body || !body.contains(range.startContainer) || !body.contains(range.endContainer)) return null;
    if (document.activeElement?.matches('input,textarea,select,[contenteditable="true"]')) return null;
    const text = range.toString();
    if (!text.trim()) return null;
    const content = body.cloneNode(true);
    content.querySelectorAll('[data-math-source]').forEach(node => node.replaceWith(document.createTextNode(node.dataset.mathSource)));
    content.querySelectorAll('annotation[encoding="application/x-tex"]').forEach(node => {
      const formula = node.closest('.katex') || node.closest('math');
      if (formula) formula.replaceWith(document.createTextNode('$' + node.textContent + '$'));
    });
    content.querySelectorAll('script[type^="math/tex"]').forEach(node => {
      const block = node.type.includes('mode=display');
      node.replaceWith(document.createTextNode(block ? '\n$$\n' + node.textContent + '\n$$\n' : '$' + node.textContent + '$'));
    });
    content.querySelectorAll('script,style,noscript,iframe,canvas,svg,input,textarea,select,button,[hidden],[aria-hidden="true"]').forEach(node => node.remove());
    content.querySelectorAll('p,div,section,article,h1,h2,h3,h4,h5,h6,li,blockquote,pre,br,tr').forEach(node => { node.before('\n'); node.after('\n'); });
    content.querySelectorAll('td,th').forEach(node => node.append('\t'));
    return {identity:document.location.href, title:document.title, text, document:content.textContent};
  }

  function bindCourse(current, article, title) {
    let snapshot=null;
    function captureSelection(owner, id) {
      const selection=article.ownerDocument.getSelection();
      if(!selection?.rangeCount||selection.isCollapsed)return;
      const range=selection.getRangeAt(0);
      if(!article.contains(range.startContainer)||!article.contains(range.endContainer))return;
      snapshot={owner,identity:id,range:range.cloneRange(),value:undefined};
    }
    function capture() {
      const owner=current(),id=identity(owner,article);
      if(!id){snapshot=null;return;}
      if(snapshot&&(snapshot.identity!==id||snapshot.owner!==owner))snapshot=null;
      captureSelection(owner,id);
    }
    function material() {
      const owner=current(),id=identity(owner,article);
      if(!id){snapshot=null;return null;}
      if(snapshot&&(snapshot.identity!==id||snapshot.owner!==owner))snapshot=null;
      if(!snapshot)captureSelection(owner,id);
      if(!snapshot)return null;
      if(!snapshot.range.startContainer.isConnected||!snapshot.range.endContainer.isConnected){snapshot=null;return null;}
      if(snapshot.value===undefined)snapshot.value=course(owner,article,title(),snapshot.range);
      return snapshot.value;
    }
    article.ownerDocument.addEventListener('selectionchange',capture);
    return {material,dispose(){article.ownerDocument.removeEventListener('selectionchange',capture);snapshot=null;}};
  }

  function bindWebpage(document) {
    let snapshot=null;
    function capture() {
      const href=document.location.href,body=document.body;
      if(snapshot&&snapshot.identity!==href)snapshot=null;
      const selection=document.getSelection();
      if(!body||!selection?.rangeCount||selection.isCollapsed)return;
      const range=selection.getRangeAt(0);
      if(!body.contains(range.startContainer)||!body.contains(range.endContainer))return;
      snapshot={identity:href,range:range.cloneRange()};
    }
    function material() {
      if(snapshot&&(snapshot.identity!==document.location.href||!snapshot.range.startContainer.isConnected||!snapshot.range.endContainer.isConnected))snapshot=null;
      if(!snapshot)capture();
      if(!snapshot)return null;
      return webpage(document,snapshot.range);
    }
    document.addEventListener('selectionchange',capture);
    return {material,dispose(){document.removeEventListener('selectionchange',capture);snapshot=null;}};
  }

  root.ReaderExplanation = {identity, course, webpage, bindCourse, bindWebpage, surroundingContext};
})(window);
