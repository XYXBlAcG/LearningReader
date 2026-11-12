const {test}=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {JSDOM}=require('jsdom');

const swift=readFileSync('Apps/iOS/Web/WebAnnotations.swift','utf8');
const start=swift.indexOf('#"""')+4;
const end=swift.indexOf('"""#',start);
const source=swift.slice(start,end);

function page(html,url='file:///tmp/page.html'){
    const dom=new JSDOM(html,{url,runScripts:'outside-only'});
    const window=dom.window;
    window.CSS=window.CSS||{};
    window.CSS.highlights=new Map();
    window.Highlight=class {constructor(...ranges){this.ranges=ranges;}};
    window.eval(source);
    return window;
}

function record(overrides={}){
    return {id:'note-1',path:'html:doc/page.html',quote:'怎么用：先读各节',prefix:'',suffix:'',color:'#FFD166',underline:'false',...overrides};
}

test('finds a quote that crosses inline formatting elements',()=>{
    const window=page('<p><strong>怎么用</strong>：先读各节，然后只看加粗的条件与公式。</p>');
    const ids=window.WebAnnotations.apply([record()],'html:doc/page.html');
    assert.deepEqual([...ids],['note-1']);
    const ranges=[...window.CSS.highlights.values()].flatMap(item=>item.ranges);
    assert.equal(ranges.length,1);
    assert.equal(ranges[0].toString(),'怎么用：先读各节');
});

test('uses normalized context when the saved prefix contains artificial spaces',()=>{
    const window=page('<p>前文 六题：连续性 进考场前 5 分钟：只检查这些 怎么用：先读各节，然后只看加粗的条件与公式。题号 分值 核心任务</p>');
    const ids=window.WebAnnotations.apply([record({prefix:'六题：连续性 进考场前 5 分钟：只检查这些 ',suffix:' 题号 分值 核心任务'})],'html:doc/page.html');
    assert.deepEqual([...ids],['note-1']);
});

test('posts the annotation id when the highlighted text is clicked',()=>{
    const window=page('<p><strong>怎么用</strong>：先读各节，然后只看加粗的条件与公式。</p>');
    window.WebAnnotations.apply([record()],'html:doc/page.html');
    const highlight=[...window.CSS.highlights.values()][0];
    const range=highlight.ranges[0];
    window.document.caretRangeFromPoint=()=>{
        const caret=window.document.createRange();
        caret.setStart(range.startContainer,range.startOffset);
        caret.collapse(true);
        return caret;
    };
    let posted=null;
    window.webkit={messageHandlers:{webAnnotation:{postMessage:value=>{posted=value;}}}};
    range.startContainer.parentElement.dispatchEvent(new window.MouseEvent('click',{bubbles:true,clientX:10,clientY:10}));
    assert.equal(posted.type,'webAnnotation');
    assert.deepEqual([...posted.ids],['note-1']);
});
