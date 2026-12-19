"use strict";
const readerStorage=ReaderCourseContext.storage(window.localStorage,window.READER_SOURCE_ID||'standalone',window.READER_LEGACY===true,window.READER_LEGACY_STATE||{});
const readerSessionStorage=ReaderCourseContext.storage(window.sessionStorage,window.READER_SOURCE_ID||'standalone');

const $ = (id) => document.getElementById(id);
const appearancePreview = typeof window.READER_APPEARANCE_PREVIEW === "string";
const DATA_SOURCE = ReaderDataSource.createReaderDataSource(window.READER_DATA_MODE || "api");
const SIDEBAR_TREE = ReaderSidebarTree;
const PINNED_FILES = ReaderPinnedFiles;

let FILES = { notes: [], exercises: [] };
let SEARCH_SECTIONS = [];
let searchState = "loading";
let selectedSearchResult = -1;
let active = null;
let documentPaths = {note:{},exercise:{}};

let zoom = parseFloat(readerStorage.getItem("reader_zoom") || "1") || 1;
let sidebarOpen = !window.matchMedia("(max-width: 860px)").matches;
let immersive = readerStorage.getItem("reader_immersive") === "1";
let focusParagraph = readerStorage.getItem("reader_focus_paragraph") === "1";
let focusParagraphFrame = 0;
let collapsed = JSON.parse(readerStorage.getItem("reader_collapsed") || "{}");
const legacyPinnedFiles = PINNED_FILES.parsePinned(readerStorage.getItem("reader_pinned_files"));
let pinnedFiles = legacyPinnedFiles;
let searchText = "";
const savedOutline = readerStorage.getItem("reader_outline");
let outlineOpen = savedOutline === null
  ? !window.matchMedia("(max-width: 1160px)").matches
  : savedOutline !== "0";
let rightPanel = readerStorage.getItem("reader_right_panel") || "outline";
let outlineWidth = parseFloat(readerStorage.getItem("reader_outline_width") || "420") || 420;
let restoreScrollTop = 0;
let activeHeadingID = null;
let headingMetrics = [];
const outlineButtons = new Map();
let cachedMaxScrollTop = 0;
let scrollMetricsValid = false;
let articleMetricsObserver = null;
let scrollFrame = 0;
let scrollSaveTimer = 0;
let headingPublishTimer = 0;
let headingPublishPending = false;
let lastScrollAt = 0;
let progressScale = -1;
let nativeProgressKey = "";
let graphView = null;
let studyQuestions=[];
const navigation = new ReaderNavigation(history, readerStorage, readerSessionStorage);
let navigationRequest = 0;
let navigationAbort = null;
let documentRenderQueue = Promise.resolve();
let documentRendering = false;
let hostBridge = null;
const READING_BLOCKS = '.prose h1,.prose h2,.prose h3,.prose h4,.prose p:not(.preview-status),.prose li,.prose pre';

function captureReadingPosition() {
  const article = $('article');
  const blocks = [...article.querySelectorAll(READING_BLOCKS)];
  const edge = article.getBoundingClientRect().top;
  const index = blocks.findIndex(block => block.getBoundingClientRect().bottom > edge);
  return { top: article.scrollTop, block: index,
    offset: index >= 0 ? blocks[index].getBoundingClientRect().top - edge : 0,
    references: [...article.querySelectorAll('.ref-toggle.open')].map(button => button.textContent.trim()) };
}

function updateNavigation() {
  $('backPage').disabled = !navigation.canBack;
  $('forwardPage').disabled = !navigation.canForward;
  const query = $('historySearch').value.trim().toLowerCase();
  const list = $('historyList');
  list.replaceChildren();
  for (const record of navigation.records) {
    const pool = record.kind === 'note' ? FILES.notes : FILES.exercises;
    const currentPath = documentPaths[record.kind]?.[record.path] || record.path;
    const file = pool.find(item => item.path === currentPath);
    const label = file ? sidebarLabel(file) : record.path.split('/').pop();
    if (!`${label} ${record.path}`.toLowerCase().includes(query)) continue;
    const button = document.createElement('button');
    button.className = 'history-item';
    const title = document.createElement('span');title.textContent = label;
    const detail = document.createElement('small');
    detail.textContent = `${record.kind === 'note' ? '笔记' : '练习'}：${record.path.split('/')[0]}，${new Date(record.time).toLocaleString('zh-CN')}${file ? '' : '（文件已不存在）'}`;
    button.append(title, detail);
    button.onclick = () => {
      $('historyPanel').hidePopover();
      selectFile(record.kind, record.path, '', { snapshot: record.snapshot });
    };
    list.append(button);
  }
  if (!list.children.length) list.textContent = query ? '没有匹配的记录' : '暂无阅读记录';
  hostBridge?.publish();
}

let mathTypesetQueue = Promise.resolve();
let checkpointView=null;
let choiceView=null;
let choiceReviewPosted=false;
let glossaryView=null,glossaryGeneration=0,vocabularyView=null,vocabularyGeneration=0;
const nativeTermPanels=Boolean(window.READER_NATIVE_PANELS||window.READER_NATIVE_TERM_PANELS);
const glossaryReady=appearancePreview ? null : fetch(DATA_SOURCE.glossaryUrl()).then(response=>{if(!response.ok)throw new Error('HTTP '+response.status);return response.json();}).then(data=>({data}),error=>({error}));
const vocabularyReady=appearancePreview ? null : fetch(DATA_SOURCE.vocabularyUrl()).then(response=>{if(!response.ok)throw new Error('HTTP '+response.status);return response.json();}).then(data=>({data}),error=>({error}));
let glossaryMode=window.READER_GLOSSARY_MODE||readerStorage.getItem('reader_glossary_mode')||'once';
$('glossaryMode').value=glossaryMode;
function changeGlossaryMode(value){
  glossaryMode=value;readerStorage.setItem('reader_glossary_mode',value);$('glossaryMode').value=value;
  const article=$('article').firstElementChild;
  if(article) attachGlossary(article).then(()=>{if(article.isConnected && article.ownerDocument.contains(article))return attachVocabulary(article);});
  hostBridge?.publish();
}
$('glossaryMode').onchange=()=>changeGlossaryMode($('glossaryMode').value);
$('glossaryLibrary').onclick=()=>glossaryView?.openLibrary();
async function attachGlossary(article){
  if (appearancePreview) return;
  const ticket=++glossaryGeneration;
  article.querySelector('.glossary-error')?.remove();
  glossaryView?.dispose();glossaryView=null;
  try{
    const result=await glossaryReady;if(result.error)throw result.error;
    if(ticket!==glossaryGeneration||!article.isConnected)return;
    const view=await ReaderGlossaryUI.mount(article,{library:result.data,mode:glossaryMode,typeset,onPresent:nativeTermPanels?ids=>window.webkit?.messageHandlers?.mathReader?.postMessage({type:'glossary',ids}):null,onPresentLibrary:nativeTermPanels?()=>window.webkit?.messageHandlers?.mathReader?.postMessage({type:'glossary',ids:[]}):null,onModeChange:changeGlossaryMode,onNavigate:note=>selectFile(note.kind,note.path,note.anchor)});
    if(ticket!==glossaryGeneration||!article.isConnected){view.dispose();return;}
    glossaryView=view;
  }catch(error){
    if(ticket!==glossaryGeneration||!article.isConnected)return;
    const message=document.createElement('p');message.className='glossary-error err';message.textContent='术语库读取失败：'+error.message;article.prepend(message);
  }
}
async function attachVocabulary(article){
  if (appearancePreview) return;
  const ticket=++vocabularyGeneration;
  vocabularyView?.dispose();vocabularyView=null;
  try{
    const result=await vocabularyReady;if(result.error)throw result.error;
    if(ticket!==vocabularyGeneration||!article.isConnected)return;
    if(!window.ReaderVocabularyUI)throw new Error('词汇标注模块未加载');
    const view=window.ReaderVocabularyUI.mount(article,{library:result.data,onPresent:nativeTermPanels?ids=>window.webkit?.messageHandlers?.mathReader?.postMessage({type:'vocabulary',ids}):null});
    if(ticket!==vocabularyGeneration||!article.isConnected){view?.dispose?.();return;}
    vocabularyView=view;
  }catch(error){
    if(ticket!==vocabularyGeneration||!article.isConnected)return;
    console.warn('词汇表读取失败：',error);
  }
}

function escHtml(s) {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
          .replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

ReaderSelectionCopy.bind($('article'));

function typeset(nodes = [$("article"), $("outline")]) {
  if (window.MathJax && MathJax.typesetPromise) {
    mathTypesetQueue = mathTypesetQueue
      .then(() => MathJax.typesetPromise(nodes))
      .then(() => { invalidateScrollMetrics(); })
      .then(() => scheduleAnnotationRefresh())
      .catch((e) => console.warn("MathJax:", e));
    return mathTypesetQueue;
  }
  return Promise.resolve();
}

function choiceStore(path = active?.path) {
  const key = "reader_choices:" + (window.READER_SOURCE_ID || "") + ":exercise:" + (path || "");
  return {
    load(){try{return JSON.parse(readerStorage.getItem(key) || "{}") || {}}catch{return {};}},
    save(value){try{readerStorage.setItem(key, JSON.stringify(value));}catch{}}
  };
}

function postChoiceRecords(path, records) {
  if (window.READER_NATIVE_PANELS && records.length) {
    window.webkit?.messageHandlers?.mathReader?.postMessage({type:"choiceRecords", path, records});
  }
}

async function importChoiceHistory(paths) {
  const renamedPaths = Object.entries(paths.exercise || {});
  for (const file of FILES.exercises || []) {
    const previous = renamedPaths.filter(([, current]) => current === file.path).map(([old]) => old);
    const saved = [...new Set([file.path, ...previous])].map(path => choiceStore(path).load());
    if (!saved.some(records => Object.keys(records).length)) continue;
    try {
      const response = await fetch(DATA_SOURCE.fileUrl("exercise", file.path));
      if (!response.ok) continue;
      const article = document.createElement("div");
      article.innerHTML = ReaderMarkdown.render(ReaderKnowledgeGraph.renderWikiLinks(await response.text()), ReaderExerciseCopy.formatSubquestions);
      const items = ReaderStudyQuestions.build(article, {includeUnanswered:true});
      postChoiceRecords(file.path, saved.flatMap(records => ReaderStudyChoices.records(article, items, {load:()=>records})));
    } catch (error) {
      console.warn("无法读取选择题记录", file.path, error);
    }
  }
}

function afterChoiceAnswered(){
  const summary=choiceView?.summary?.();
  if(!summary || !summary.total || summary.answered < summary.total) return;
  showChoiceReviewButton();
  postChoiceReview(false);
}

function showChoiceReviewButton(){
  if(!window.READER_NATIVE_PANELS) return;
  if(document.getElementById("choiceReviewButton")) return;
  const host=($("article")?.querySelector(".prose"))||$("article");
  if(!host) return;
  const button=document.createElement("button");
  button.id="choiceReviewButton";
  button.type="button";
  button.className="chip-btn choice-review-trigger";
  button.textContent="AI 复盘本页选择题";
  button.onclick=()=>postChoiceReview(true);
  host.appendChild(button);
}

function postChoiceReview(force){
  const summary=choiceView?.summary?.();
  if(!summary || !summary.total || summary.answered < summary.total) return;
  if(choiceReviewPosted && !force) return;
  choiceReviewPosted=true;
  const bridge=window.webkit?.messageHandlers?.mathReader;
  if(!window.READER_NATIVE_PANELS || !bridge) return;
  bridge.postMessage({
    type:"choiceReview",
    title: active?.title || "",
    path: active?.path || "",
    total: summary.total,
    wrong: summary.results.filter(item=>!item.okay).map(item=>({
      request: item.request,
      selected: item.selected,
      correct: item.correct,
      attempts: item.attempts,
      comparison: item.comparison
    }))
  });
}

function closeEmbedFullscreen() {
  document.querySelectorAll("dialog.interactive-panel[open]").forEach((panel) => {
    if (panel.matches(":modal")) panel.close();
  });
  try { window.webkit?.messageHandlers?.mathReader?.postMessage({ type: "embedFullscreen", active: false }); } catch {}
}

async function renderMarkdown(md, anchor = "", snapshot = null) {
  closeEmbedFullscreen();
  const linkedSource = ReaderKnowledgeGraph.renderWikiLinks(md);
  const isExercise = active && active.kind === "exercise";
  const html = ReaderMarkdown.render(linkedSource, source => isExercise ? ReaderExerciseCopy.formatSubquestions(source) : source);
  const proseClass = isExercise ? "prose exercise-prose" : "prose";
  glossaryView?.dispose();glossaryView=null;vocabularyView?.dispose();vocabularyView=null;
  ReaderProblemPreviews.dispose();
  checkpointView?.dispose();
  choiceView?.dispose();choiceView=null;
  $("article").innerHTML = '<div class="' + proseClass + '">' + html + "</div>";
  activeHeadingID = null;
  const owner=active,article=$("article").firstElementChild;
  observeArticleMetrics(article);
  invalidateScrollMetrics();
  try{
    const view=await ReaderCheckpointUI.mount(article,{courseID:window.READER_SOURCE_ID||location.origin,typeset});
    if(owner!==active||!article.isConnected){view.dispose();return;}
    checkpointView=view;
  }catch(error){
    const message=document.createElement('p');message.className='checkpoint-error';message.textContent='自测记录无法读取：'+error.message;article.prepend(message);
  }
  if(owner!==active||!article.isConnected)return;
  studyQuestions=isExercise?ReaderStudyQuestions.build($("article").firstElementChild,{includeUnanswered:!!window.READER_NATIVE_PANELS}):[];
  if(active)active.questions=studyQuestions;

  ReaderExerciseCopy.enhance($("article").firstElementChild, isExercise);
  choiceReviewPosted=false;
  if(isExercise&&studyQuestions.length){
    try{
      const history = choiceStore(owner.path);
      const records = ReaderStudyChoices.records(article, studyQuestions, history);
      choiceView=ReaderStudyChoices.mount(article, studyQuestions, {
        render: value=>ReaderMarkdown.render(value),
        typeset: nodes=>typeset(nodes),
        openAnswer: window.READER_NATIVE_PANELS ? (id=>{const button=document.createElement('button');openReferenceStudy(button,id);}) : null,
        store: history,
        onAnswered: (item, attempts) => {
          const result = choiceView.summary().results.find(result => result.id === item.id);
          if (result) postChoiceRecords(owner.path, [{id:item.id, label:item.label, question:item.question, answer:item.answer, correct:result.correct, attempts}]);
          afterChoiceAnswered();
        }
      });
      postChoiceRecords(owner.path, records);
    }catch(error){console.warn("选择题渲染失败：",error);}
  }
  if(window.READER_NATIVE_PANELS)for(const item of studyQuestions){
    const target=document.getElementById(item.anchor)?.parentElement;
    if(!target)continue;
    const button=document.createElement('button');button.type='button';button.className='study-open text-btn';ReaderIOSPresentation.actionIcon(button,'compare');
    button.onclick=()=>openReferenceStudy(button,item.id);
    const actions=document.createElement('span');actions.className='question-actions';actions.dataset.copyIgnore='true';
    const copy=target.querySelector(':scope > .question-copy');actions.append(button);
    const assessment=document.createElement('button');assessment.type='button';assessment.className='text-btn question-assessment';ReaderIOSPresentation.assessmentState(assessment);
    assessment.dataset.questionID=item.id;
    assessment.onclick=()=>openReferenceStudy(assessment,item.id,'assessment');
    actions.append(assessment);
    if(ReaderStudyQuestions.isIndefiniteIntegral(item.request)){
      const menu=document.createElement('button');menu.type='button';menu.className='question-copy';
      copy?.remove();
      ReaderIOSPresentation.actionIcon(menu,'more');
      menu.setAttribute('aria-label','题目操作');
      menu.onclick=()=>openReferenceStudy(menu,item.id,'questionActions');
      actions.append(menu);
    }else if(copy){
      ReaderIOSPresentation.actionIcon(copy,'copy');
      actions.append(copy);
    }
    const tools=document.createElement('button');tools.type='button';tools.className='text-btn question-tools';ReaderIOSPresentation.actionIcon(tools,'tools');tools.hidden=!ReaderIOSPresentation.toolsVisible()||!(Number.isSafeInteger(item.number)&&item.number>0);tools.setAttribute('aria-label','查看关联工具');tools.onclick=()=>{const request=ReaderIOSPresentation.toolRequest(item.number);if(request)window.webkit.messageHandlers.mathReader.postMessage(request);};actions.insertBefore(tools,actions.querySelector('.question-copy'));
    target.prepend(actions);
  }
  if(window.READER_NATIVE_PANELS)void refreshAssessmentStates();
  ReaderCodeBlocks.enhance($("article"));
  enhanceLocalMedia($("article"));
  setupCollapsibleReferences($("article"));
  if (snapshot) {
    const savedReferences = new Set((snapshot.references || []).map(normalizedReferenceLabel));
    for (const button of $('article').querySelectorAll('.ref-toggle')) {
      const body = referenceBody(button);
      if (body && savedReferences.has(normalizedReferenceLabel(button.textContent))) setReferenceOpen(button, body, true);
    }
  }
  ReaderProblemPreviews.enhance($("article"));
  setupHeadings($("article"));
  await typeset();
  await attachGlossary(article);
  await attachVocabulary(article);
  refreshAnnotations();
  if(owner!==active||!article.isConnected)return;
  await new Promise((resolve) => requestAnimationFrame(() => {
    const target = anchor ? document.getElementById(anchor) : null;
    if (snapshot) {
      const blocks = [...$('article').querySelectorAll(READING_BLOCKS)];
      const block = blocks[snapshot.block];
      $('article').scrollTop = snapshot.top || 0;
      if (block) $('article').scrollTop += block.getBoundingClientRect().top - $('article').getBoundingClientRect().top - snapshot.offset;
    } else if (target) target.scrollIntoView({ behavior: "instant", block: "start" });
    else $("article").scrollTop = restoreScrollTop;
    updateReadingProgress();
    updateActiveHeading();
    updateFocusParagraph(true);
    ReaderProblemPreviews.activate();
    resolve();
  }));
}

let assessmentRequest = 0;
async function refreshAssessmentStates() {
  const bridge=window.webkit?.messageHandlers?.readerAssessments, owner=active;
  if(!bridge||owner?.kind!=='exercise'||!studyQuestions.length)return;
  const serial=++assessmentRequest;
  try{
    const questions=studyQuestions.map(({id,label,request,anchor})=>({id,label,request,anchor}));
    const states=await bridge.postMessage({path:owner.path,questions});
    if(serial!==assessmentRequest||active!==owner)return;
    document.querySelectorAll('.question-assessment').forEach(button=>{
      ReaderIOSPresentation.assessmentState(button,states?.[button.dataset.questionID]);
    });
  }catch{}
}

/* ---------- 本地图片、视频与交互可视化 ---------- */
function encodeMediaPath(path) {
  return "/media/" + path.split("/").map(encodeURIComponent).join("/");
}

async function openReferenceStudy(button,selectedID='',action='comparison'){
  button.disabled=true;
  const owner=active;
  try{
    const questions=action==='comparison'
      ? await Promise.all(studyQuestions.map(async item=>({...item,question:await studyAssets(item.question),answer:await studyAssets(item.answer)})))
      : studyQuestions.filter(item=>item.id===selectedID).map(item=>({...item,answer:action==='assessment'?'':item.answer}));
    if(owner===active)window.webkit.messageHandlers.mathReader.postMessage({type:'study',questions,document:action==='comparison'?active.source:'',selectedID,action});
  }catch(error){showNavigationError(String(error));}
  finally{button.disabled=false;}
}

function studyAssets(markdown){return ReaderStudyQuestions.assets(markdown,src=>{if(src.startsWith('/media/'))return src;const path=localMediaPath(src);return path?encodeMediaPath(path):null;});}

function localMediaPath(src,owner=active) {
  if (!src || /^(?:https?:|data:|blob:|#)/i.test(src)) return null;
  let value;
  try { value = decodeURIComponent(src.split(/[?#]/)[0]); }
  catch { value = src.split(/[?#]/)[0]; }
  if (value.startsWith('/media/') || value.startsWith('/')) return null;
  return ReaderCourseContext.normalize((owner?.path.split('/').slice(0,-1).join('/')||'')+'/'+value);
}

function interactiveEmbed(img, path) {
  const box = document.createElement("figure");
  box.className = "interactive-embed";
  if (/\/visualizations\/demos\//.test(path)) box.classList.add("psl-visualization");
  const caption = document.createElement("figcaption");
  const label = img.alt || "交互可视化";
  const panel = document.createElement("dialog");
  panel.className = "interactive-panel";
  panel.setAttribute("open", "");
  panel.setAttribute("aria-label", label);
  caption.innerHTML = '<span>✦ ' + escHtml(label) + '</span><a target="_blank" rel="noopener">新窗口打开 ↗</a>';
  const suffix = img.getAttribute("src").match(/[?#].*$/)?.[0] || "";
  const url = encodeMediaPath(path) + suffix;
  const isProblemPreview = path.endsWith("/三维题目预览.html");
  const isGeometryPreview = isProblemPreview || /空间直线与平面|二次曲面与截痕/.test(path);
  if (isGeometryPreview) box.classList.add('geometry-preview');
  if (isProblemPreview) box.classList.add("problem-preview");
  caption.querySelector("a").href = url;
  const fullButton = document.createElement("button");
  fullButton.type = "button";
  fullButton.className = "embed-fullscreen";
  fullButton.textContent = "全屏";
  fullButton.setAttribute("aria-label", "全屏查看交互图");
  const frame = document.createElement("iframe");
  if (isGeometryPreview) frame.dataset.previewSrc = url;
  else frame.src = url;
  frame.title = label;
  frame.loading = "lazy";
  frame.allowFullscreen = true;
  frame.setAttribute("sandbox", "allow-scripts allow-forms allow-pointer-lock allow-downloads");
  const viewport = document.createElement("div");
  viewport.className = "interactive-viewport";
  viewport.title = "拖动右下角调整图的显示高度";
  const status = document.createElement("div");
  status.className = "interactive-status";
  status.textContent = "正在加载交互图…";
  viewport.append(frame, status);
  caption.append(fullButton);
  panel.append(caption, viewport);
  box.append(panel);
  img.replaceWith(box);

  let modal = false;
  let suppressClose = false;
  const setNativeFullscreen = (active) => {
    try { window.webkit?.messageHandlers?.mathReader?.postMessage({ type: "embedFullscreen", active: active }); } catch {}
  };
  const enterFullscreen = () => {
    if (modal) return;
    if (panel.open) {
      suppressClose = true;
      panel.close();
    }
    panel.showModal();
    modal = true;
    fullButton.textContent = "退出全屏";
    fullButton.setAttribute("aria-label", "退出交互图全屏");
    setNativeFullscreen(true);
  };
  const exitFullscreen = () => {
    if (modal) panel.close();
  };
  fullButton.addEventListener("click", () => {
    if (modal) exitFullscreen();
    else enterFullscreen();
  });
  panel.addEventListener("close", () => {
    if (suppressClose) { suppressClose = false; return; }
    if (!modal) return;
    modal = false;
    panel.show();
    fullButton.textContent = "全屏";
    fullButton.setAttribute("aria-label", "全屏查看交互图");
    setNativeFullscreen(false);
  });
  frame.addEventListener("load", () => status.remove());
  frame.addEventListener("error", () => { status.textContent = "交互图加载失败，可尝试新窗口打开。"; });
}

function enhanceLocalMedia(root) {
  root.querySelectorAll("img[src]").forEach((img) => {
    const path = localMediaPath(img.getAttribute("src"));
    if (!path) return;
    if (/\.html?$/i.test(path)) interactiveEmbed(img, path);
    else img.src = encodeMediaPath(path);
  });
  root.querySelectorAll("video[src], audio[src], source[src], iframe[src]").forEach((el) => {
    const path = localMediaPath(el.getAttribute("src"));
    if (path) el.src = encodeMediaPath(path);
  });
}

/* ---------- 本页目录与阅读进度 ---------- */
function headingId(text, used) {
  const base = (text || "section").trim().toLowerCase()
    .replace(/\s+/g, "-").replace(/[^a-z0-9\u4e00-\u9fff-]/g, "") || "section";
  let id = base, n = 2;
  while (used.has(id)) id = base + "-" + n++;
  used.add(id);
  return id;
}

function setupHeadings(root) {
  const list = $("outlineList");
  list.innerHTML = "";
  outlineButtons.clear();
  const used = new Set();
  const headings = [...root.querySelectorAll(".prose h1, .prose h2, .prose h3, .prose h4")];
  headings.forEach((h) => {
    const content = h.cloneNode(true);
    content.querySelectorAll("button").forEach((button) => button.remove());
    h.id = headingId(content.textContent, used);
    const title = window.ReaderIOSPresentation ? ReaderIOSPresentation.outlineTitle(h) : content.textContent.trim();
    const b = document.createElement("button");
    b.className = "outline-item level-" + h.tagName[1];
    b.textContent = title;
    b.title = title;
    b.setAttribute("aria-label", title);
    b.dataset.target = h.id;
    b.onclick = () => selectFile(active.kind, active.path, h.id);
    outlineButtons.set(h.id, b);
    list.appendChild(b);
  });
  list.classList.toggle("empty", headings.length < 2);
  invalidateScrollMetrics();
}

function invalidateScrollMetrics() {
  scrollMetricsValid = false;
}

function observeArticleMetrics(article) {
  if (!window.ResizeObserver || !article) return;
  articleMetricsObserver?.disconnect();
  const content = article.matches?.(".prose") ? article : article.querySelector(".prose");
  if (!content) return;
  articleMetricsObserver = new ResizeObserver(() => invalidateScrollMetrics());
  articleMetricsObserver.observe(content);
}

function ensureScrollMetrics() {
  if (scrollMetricsValid) return;
  const article = $("article");
  if (!article) return;
  const scrollTop = article.scrollTop;
  cachedMaxScrollTop = Math.max(0, article.scrollHeight - article.clientHeight);
  headingMetrics = [...article.querySelectorAll(".prose h1[id], .prose h2[id], .prose h3[id], .prose h4[id]")].map((h) => ({
    id: h.id,
    trigger: h.getBoundingClientRect().top + scrollTop - 110,
  }));
  scrollMetricsValid = true;
}

function publishNativeReadingProgress(value) {
  if (!window.READER_NATIVE_TERM_PANELS) return;
  const path = active?.path || "";
  const rounded = Math.round(Math.min(1, Math.max(0, value)) * 100);
  const key = path + ":" + rounded;
  if (key === nativeProgressKey) return;
  nativeProgressKey = key;
  try {
    window.webkit?.messageHandlers?.mathReader?.postMessage({ type: "readingProgress", value: rounded / 100, path });
  } catch {}
}

function updateReadingProgress() {
  ensureScrollMetrics();
  const article = $("article");
  const value = cachedMaxScrollTop > 0
    ? Math.min(1, Math.max(0, article.scrollTop / cachedMaxScrollTop))
    : 1;
  publishNativeReadingProgress(value);
  const rounded = Math.round(value * 10000) / 10000;
  if (rounded === progressScale) return;
  progressScale = rounded;
  const bar = $("readingProgress").firstElementChild;
  if (bar) bar.style.transform = "scaleX(" + rounded.toFixed(4) + ")";
}

function flushHeadingPublish() {
  headingPublishTimer = 0;
  if (!headingPublishPending) return;
  const elapsed = Date.now() - lastScrollAt;
  if (elapsed < 160) {
    headingPublishTimer = setTimeout(flushHeadingPublish, 160 - elapsed);
    return;
  }
  headingPublishPending = false;
  hostBridge?.publish();
}

function updateActiveHeading() {
  ensureScrollMetrics();
  const article = $("article");
  let current = headingMetrics[0] || null;
  for (const item of headingMetrics) {
    if (article.scrollTop >= item.trigger) current = item;
    else break;
  }
  const nextID = current ? current.id : null;
  if (nextID === activeHeadingID) return;
  if (activeHeadingID) outlineButtons.get(activeHeadingID)?.classList.remove("active");
  if (nextID) outlineButtons.get(nextID)?.classList.add("active");
  activeHeadingID = nextID;
  headingPublishPending = true;
  if (!headingPublishTimer) headingPublishTimer = setTimeout(flushHeadingPublish, 180);
}

function scrollKey(item = active) {
  return item ? "reader_scroll:" + item.kind + ":" + item.path : "";
}

function saveScroll() {
  if (active && !documentRendering) {
    readerStorage.setItem(scrollKey(), String($("article").scrollTop));
    if (navigation.current?.kind === active.kind && navigation.current?.path === active.path) navigation.checkpoint(captureReadingPosition());
  }
}

/* ---------- 侧栏：搜索 / 折叠 / 互跳 ---------- */
function highlight(s) {
  if (!searchText) return escHtml(s);
  const terms = searchText.trim().split(/\s+/).filter(Boolean)
    .map((term) => term.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  if (!terms.length) return escHtml(s);
  return escHtml(s).replace(new RegExp("(" + terms.join("|") + ")", "ig"), "<mark>$1</mark>");
}

function findCounterpart(kind,path) {
  const section=window.COURSE?.sections.find(item=>item.kind===kind);
  const otherKind=kind==='note'?'exercise':'note';
  const otherSection=window.COURSE?.sections.find(item=>item.kind===otherKind);
  if(!section||!otherSection)return null;
  const prefix=section.path==='.'?'':section.path+'/';
  if(!path.startsWith(prefix))return null;
  const target=(otherSection.path==='.'?'':otherSection.path+'/')+path.slice(prefix.length);
  return ReaderCourseContext.resolve(target,null,FILES);
}

function updateCounterpart() {
  const btn = $("counterpartBtn");
  if (!active) { btn.hidden = true; return; }
  const cp = findCounterpart(active.kind, active.path);
  if (!cp) { btn.hidden = true; return; }
  btn.hidden = false;
  btn.textContent = active.kind === "note" ? "⇄ 对应题目" : "⇄ 对应笔记";
  btn.onclick = () => selectFile(cp.kind, cp.path);
}

function activePool() {
  if (!active) return [];
  return active.kind === "note" ? FILES.notes : FILES.exercises;
}

function updateFileNavigation() {
  const pool = activePool();
  const index = active ? pool.findIndex((f) => f.path === active.path) : -1;
  $("prevFile").disabled = index <= 0;
  $("nextFile").disabled = index < 0 || index >= pool.length - 1;
  $("prevFile").title = index > 0 ? "上一篇：" + pool[index - 1].label + "（[）" : "已经是第一篇";
  $("nextFile").title = index >= 0 && index < pool.length - 1
    ? "下一篇：" + pool[index + 1].label + "（]）" : "已经是最后一篇";
}

function moveFile(delta) {
  const pool = activePool();
  const index = active ? pool.findIndex((f) => f.path === active.path) : -1;
  const next = pool[index + delta];
  if (next) selectFile(active.kind, next.path);
}

/* ---------- 参考答案自动收起（点击展开） ---------- */
function normalizedReferenceLabel(value) {
  return String(value || "").trim()
    .replace(/^打开(.+)对照$/, "$1")
    .replace(/^(展开|收起)参考答案$/, "参考答案");
}
function referenceBody(button) {
  const bar = button.closest && button.closest(".ref-bar");
  return bar ? bar.nextElementSibling : button.nextElementSibling;
}
function setReferenceOpen(button, body, open) {
  if (!button || !body) return;
  body.classList.toggle("open", open);
  button.classList.toggle("open", open);
  button.setAttribute("aria-expanded", String(open));
}
function setupCollapsibleReferences(root) {
  const headings = [...root.querySelectorAll("h1, h2, h3, h4")];
  headings.forEach((h, index) => {
    if (!/^参考/.test((h.textContent || "").trim())) return;
    const level = +h.tagName[1];
    const label = (h.textContent || "").trim();
    const body = document.createElement("div");
    body.className = "ref-body";
    body.id = "reference-body-" + index;
    let el = h.nextElementSibling;
    while (el && !(/^H[1-4]$/.test(el.tagName) && +el.tagName[1] <= level)) {
      const next = el.nextElementSibling;
      body.appendChild(el);
      el = next;
    }
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "ref-toggle";
    btn.setAttribute("aria-controls", body.id);
    btn.setAttribute("aria-expanded", "false");
    btn.innerHTML = '<span class="caret" aria-hidden="true"><svg viewBox="0 0 16 16" fill="none"><path d="M6 3.5 10.5 8 6 12.5" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span><span class="ref-label">' +
      escHtml(label) + "</span>";
    btn.onclick = () => {
      setReferenceOpen(btn, body, !body.classList.contains("open"));
      saveScroll();
    };
    const bar = document.createElement("div");
    bar.className = "ref-bar";
    bar.append(btn);
    if (window.READER_NATIVE_PANELS && studyQuestions.length) {
      const compare = document.createElement("button");
      compare.type = "button";
      compare.className = "text-btn ref-compare";
      compare.textContent = "逐题对照";
      compare.setAttribute("aria-label", "逐题对照" + label);
      compare.onclick = () => openReferenceStudy(compare);
      bar.append(compare);
    }
    h.replaceWith(bar);
    bar.after(body);
  });
}

async function locateHeading(anchor) {
  const target = anchor ? document.getElementById(anchor) : null;
  if (!target) return false;
  target.scrollIntoView({ behavior: "instant", block: "start" });
  updateReadingProgress();
  updateActiveHeading();
  return true;
}

async function openHostDocument(payload) {
  const kind = payload?.kind;
  const path = documentPaths[kind]?.[payload?.path] || payload?.path;
  if (!["note", "exercise"].includes(kind) || !(kind === "note" ? FILES.notes : FILES.exercises).some(file => file.path === path)) {
    showNavigationError("原题文件已移除或不可用，已保存的讲解仍可阅读。");
    return false;
  }
  const anchor = payload?.anchor || "";
  if (active && active.kind === kind && active.path === path) {
    if (!anchor) {
      $("article").scrollTop = 0;
      updateReadingProgress();
      updateActiveHeading();
      return true;
    }
    if (!await locateHeading(anchor)) {
      showNavigationError("未找到该目录位置，仍停留在当前页。");
      return false;
    }
    return true;
  }
  const ok = await selectFile(kind, path, anchor);
  if (!ok) return false;
  if (anchor && !document.getElementById(anchor)) {
    showNavigationError("未找到该目录位置，已打开本篇开头。");
    return false;
  }
  return true;
}

async function selectFile(kind, path, anchor = "", options = {}) {
  clearTimeout(scrollSaveTimer);
  if (!options.traversal) saveScroll();
  const previousPath = path;
  path = documentPaths[kind]?.[path] || path;
  const request = ++navigationRequest;
  navigationAbort?.abort();
  navigationAbort = new AbortController();
  $('article').setAttribute('aria-busy', 'true');
  try {
    const pool = kind === 'note' ? FILES.notes : FILES.exercises;
    if (!pool.some(file => file.path === path)) throw new Error('文件已不存在：' + path);
    const r = await fetch(DATA_SOURCE.fileUrl(kind, path), { signal: navigationAbort.signal });
    if (!r.ok) throw new Error('无法读取文件（HTTP ' + r.status + '）：' + path);
    const markdown = await r.text();
    documentRenderQueue = documentRenderQueue.catch(() => {}).then(async () => {
      if (request !== navigationRequest) return;
      documentRendering = true;
      try {
        active = { kind, path, source: markdown };
        restoreScrollTop = Number(readerStorage.getItem(scrollKey()) || 0);
        document.querySelectorAll('.file-item').forEach(el => {
          el.classList.toggle('active', el.dataset.kind === kind && el.dataset.path === path);
          if (el.dataset.kind === kind && el.dataset.path === path) {
            for (let parent = el.parentElement; parent; parent = parent.parentElement) {
              if (parent.matches('details.chapter-folder')) parent.open = true;
            }
          }
        });
        $('crumb').textContent = (kind === 'note' ? '📒 ' : '✏️ ') + path;
        updateCounterpart();updatePinButton();updateFileNavigation();
        graphView?.showDocument(kind, path);
        const initialPosition = options.snapshot || { top: anchor ? 0 : restoreScrollTop, references: [] };
        if (options.traversal) {
          navigation.current = { ...navigation.current, kind, path, snapshot: initialPosition };
          navigation.checkpoint(initialPosition);
        } else navigation.visit({ kind, path, anchor }, initialPosition, {remember:options.remember !== false});
        const entry = navigation.current;
        updateNavigation();
        await renderMarkdown(markdown, anchor, options.snapshot || null);
        if (navigation.current === entry) {
          navigation.checkpoint(captureReadingPosition());
          if (options.remember !== false) navigation.remember(navigation.current);
        }
        if (request !== navigationRequest) return;
        readerStorage.setItem('reader_last', JSON.stringify({kind:active.kind,path:active.path}));
        if (previousPath !== path) showNavigationError('文件已改名，当前打开：' + path);
        updateNavigation();
      } finally { documentRendering = false; }
    });
    await documentRenderQueue;
    return true;
  } catch (e) {
    if (request !== navigationRequest || e.name === 'AbortError') return false;
    if (options.traversal) {
      active = null;
      ReaderProblemPreviews.dispose();
      $('article').replaceChildren();
      $('outlineList').replaceChildren();
      $('crumb').textContent = path;
      graphView?.showDocument(kind, path);
      document.querySelectorAll('.file-item.active').forEach(el => el.classList.remove('active'));
      updateCounterpart();updatePinButton();updateFileNavigation();
    }
    showNavigationError(String(e.message || e));
    updateNavigation();
    return false;
  } finally {
    if (request === navigationRequest) $('article').removeAttribute('aria-busy');
  }
}

function showNavigationError(message) {
  $('navigationMessage')?.remove();
  const notice = document.createElement('div');
  notice.id = 'navigationMessage';notice.className = 'navigation-message';notice.setAttribute('role', 'status');
  const text = document.createElement('span');text.textContent = message;
  const close = document.createElement('button');close.type = 'button';close.className = 'text-btn';close.textContent = '关闭';close.onclick = () => notice.remove();
  notice.append(text, close);$('article').prepend(notice);
}

/* ---------- 侧栏 ---------- */
function sidebarSection(file) {
  const parts=file.path.split('/');
  return parts.length===1?{key:'entry',label:'入口'}:{key:parts[0],label:parts[0]};
}

function sidebarLabel(file) {
  return file.label || file.path;
}

function createFileItem(file, kind, depth = 0, pinned = false) {
  const b = document.createElement("button");
  b.className = "file-item" + (pinned ? " pinned-file-item" : "");
  b.innerHTML = (pinned ? '<span class="pin-marker">📌</span>' : "") +
    highlight(sidebarLabel(file));
  b.title = file.path;
  b.dataset.kind = kind;
  b.dataset.path = file.path;
  b.dataset.depth = String(depth);
  b.classList.toggle("active", !!active && active.kind === kind && active.path === file.path);
  b.onclick = () => selectFile(kind, file.path);
  return b;
}

function renderPinnedGroup() {
  const resolved = PINNED_FILES.resolvePinned(pinnedFiles, FILES);
  if (!resolved.length) return;
  const sec = document.createElement("div");
  sec.className = "group pinned-group";
  const head = document.createElement("div");
  head.className = "group-title";
  head.innerHTML = '<span class="pin-marker">📌</span><span>置顶</span><span class="count">' +
    resolved.length + "</span>";
  sec.appendChild(head);
  const list = document.createElement("div");
  list.className = "file-list pinned-files";
  resolved.forEach(({ kind, file }) => list.appendChild(createFileItem(file, kind, 0, true)));
  sec.appendChild(list);
  $("groups").appendChild(sec);
}

function renderGroup(title, items, kind) {
  const q = searchText.trim().toLowerCase();
  const filtered = q
    ? items.filter((f) => f.label.toLowerCase().includes(q) || f.path.toLowerCase().includes(q))
    : items;
  const sec = document.createElement("div");
  sec.className = "group";
  sec.dataset.expansionKey = kind;
  const isCollapsed = !q && !!collapsed[kind];
  sec.classList.toggle("collapsed", isCollapsed);

  const head = document.createElement("button");
  head.className = "group-title";
  head.innerHTML = '<span class="caret">▾</span><span>' + escHtml(title) + "</span>" +
    '<span class="count">' + (q ? filtered.length + "/" + items.length : items.length) + "</span>";
  head.onclick = () => {
    if (q) return;
    collapsed[kind] = !collapsed[kind];
    readerStorage.setItem("reader_collapsed", JSON.stringify(collapsed));
    sec.classList.toggle("collapsed", collapsed[kind]);
  };
  sec.appendChild(head);

  const list = document.createElement("div");
  list.className = "file-list";
  const sections = new Map();
  filtered.forEach((file) => {
    const meta = sidebarSection(file);
    if (!sections.has(meta.key)) sections.set(meta.key, { ...meta, files: [] });
    sections.get(meta.key).files.push(file);
  });
  sections.forEach((subgroup) => {
    const wrap = document.createElement("div");
    wrap.className = "subgroup";
    const stateKey = kind + ":" + subgroup.key;
    wrap.dataset.expansionKey = stateKey;
    const subgroupCollapsed = !q && !!collapsed[stateKey];
    wrap.classList.toggle("collapsed", subgroupCollapsed);
    const subhead = document.createElement("button");
    subhead.className = "subgroup-title";
    subhead.innerHTML = '<span class="caret">▾</span><span>' + escHtml(subgroup.label) +
      '</span><span class="count">' + subgroup.files.length + "</span>";
    subhead.onclick = () => {
      if (q) return;
      collapsed[stateKey] = !collapsed[stateKey];
      readerStorage.setItem("reader_collapsed", JSON.stringify(collapsed));
      wrap.classList.toggle("collapsed", collapsed[stateKey]);
    };
    wrap.appendChild(subhead);
    const files = document.createElement("div");
    files.className = "subgroup-files";
    const renderNodes = (nodes, target) => {
      nodes.forEach((node) => {
        if (!node.file) {
          const folder = document.createElement('details');
          folder.className = 'chapter-folder';
          const folderKey = kind + ':folder:' + node.path;
          folder.dataset.expansionKey = folderKey;
          folder.open = !!q || SIDEBAR_TREE.folderIsOpen(collapsed, folderKey, node.path, active?.path);
          folder.addEventListener('toggle', () => {
            if (searchText.trim()) return;
            collapsed[folderKey] = !folder.open;
            readerStorage.setItem('reader_collapsed', JSON.stringify(collapsed));
          });
          const summary = document.createElement('summary');
          summary.textContent = node.label;
          folder.append(summary);
          renderNodes(node.children, folder);
          target.append(folder);
          return;
        }
        target.appendChild(createFileItem(node.file, kind, node.depth));
        renderNodes(node.children, target);
      });
    };
    renderNodes(SIDEBAR_TREE.buildFolderTree(subgroup.files), files);
    wrap.appendChild(files);
    list.appendChild(wrap);
  });
  sec.appendChild(list);
  $("groups").appendChild(sec);
}

function setSidebarExpanded(expanded) {
  const nodes = [...$('groups').querySelectorAll('[data-expansion-key]')];
  SIDEBAR_TREE.setExpansion(collapsed, nodes.map(node => node.dataset.expansionKey), expanded);
  for (const node of nodes) {
    if (node.tagName === 'DETAILS') node.open = expanded;
    else node.classList.toggle('collapsed', !expanded);
  }
  readerStorage.setItem('reader_collapsed', JSON.stringify(collapsed));
}

$('expandAll').onclick = () => setSidebarExpanded(true);
$('collapseAll').onclick = () => setSidebarExpanded(false);

function setSelectedSearchResult(index) {
  const results = [...document.querySelectorAll(".search-result")];
  if (!results.length) {
    selectedSearchResult = -1;
    return;
  }
  selectedSearchResult = (index + results.length) % results.length;
  results.forEach((item, position) => {
    const selected = position === selectedSearchResult;
    item.classList.toggle("selected", selected);
    item.setAttribute("aria-selected", selected ? "true" : "false");
  });
  results[selectedSearchResult].scrollIntoView({ block: "nearest" });
}

function clearSearch() {
  $("searchInput").value = "";
  searchText = "";
  selectedSearchResult = -1;
  buildSidebar();
}

function renderSearchResults() {
  const root = $("groups");
  const status = document.createElement("div");
  status.className = "search-status";
  if (searchState === "loading") {
    status.textContent = "正在建立全文索引…";
    root.appendChild(status);
    return;
  }
  if (searchState === "error") {
    status.textContent = "全文索引暂时不可用，正在匹配文件名";
    root.appendChild(status);
    renderGroup(window.COURSE?.sections.find(s=>s.kind==='note')?.title||"课程", FILES.notes, "note");
    if(FILES.exercises.length)renderGroup(window.COURSE?.sections.find(s=>s.kind==='exercise')?.title||"练习", FILES.exercises, "exercise");
    return;
  }
  const results = ReaderSearch.searchSections(SEARCH_SECTIONS, searchText);
  status.textContent = results.length ? "找到 " + results.length + " 个相关位置" : "没有找到相关概念";
  root.appendChild(status);
  const list = document.createElement("div");
  list.className = "search-results";
  list.setAttribute("role", "listbox");
  results.forEach((result, index) => {
    const button = document.createElement("button");
    button.className = "search-result";
    button.setAttribute("role", "option");
    button.setAttribute("aria-selected", "false");
    button.dataset.index = String(index);
    button.innerHTML = '<span class="search-result-kind">' +
      (result.kind === "note" ? "笔记" : "题目") + '</span><span class="search-result-location">' +
      highlight(result.documentLabel) + " › " + highlight(result.heading) +
      '</span><span class="search-result-snippet">' + highlight(result.snippet) + "</span>";
    button.onclick = () => {
      const target = { kind: result.kind, path: result.path, anchor: result.anchor || "" };
      clearSearch();
      selectFile(target.kind, target.path, target.anchor);
    };
    button.onmouseenter = () => setSelectedSearchResult(index);
    list.appendChild(button);
  });
  root.appendChild(list);
}

function buildSidebar() {
  $("groups").innerHTML = "";
  if (searchText.trim()) {
    renderSearchResults();
    return;
  }
  renderPinnedGroup();
  renderGroup(window.COURSE?.sections.find(s=>s.kind==='note')?.title||"课程", FILES.notes, "note");
  if(FILES.exercises.length)renderGroup(window.COURSE?.sections.find(s=>s.kind==='exercise')?.title||"练习", FILES.exercises, "exercise");
}

function updatePinButton() {
  const button = $("pinFileBtn");
  button.disabled = !active;
  const pinned = !!active && pinnedFiles.includes(PINNED_FILES.documentKey(active.kind, active.path));
  button.classList.toggle("active", pinned);
  button.setAttribute("aria-pressed", pinned ? "true" : "false");
  button.setAttribute("aria-label", pinned ? "取消置顶当前课程" : "置顶当前课程");
  button.title = (pinned ? "取消置顶当前课程" : "置顶当前课程") + "（Shift+P）";
  hostBridge?.publish();
}

function toggleActivePin() {
  if (active) toggleDocumentPin(active.kind,active.path);
}

function toggleDocumentPin(kind,path) {
  if (window.READER_NATIVE_PANELS) {
    window.webkit.messageHandlers.mathReader.postMessage({type:'togglePin',kind,path});
    return;
  }
  pinnedFiles = PINNED_FILES.togglePinned(pinnedFiles,PINNED_FILES.documentKey(kind,path));
  readerStorage.setItem("reader_pinned_files", JSON.stringify(pinnedFiles));
  updatePinButton();
  buildSidebar();
}

function setNativePinnedFiles(keys) {
  if (!window.READER_NATIVE_PANELS) return;
  pinnedFiles = keys;
  updatePinButton();
}

function applySidebar() {
  document.body.classList.toggle("sidebar-open", sidebarOpen);
  document.body.classList.toggle("sidebar-closed", !sidebarOpen);
  $("mask").classList.toggle("show", sidebarOpen && window.matchMedia("(max-width: 860px)").matches);
}

function toggleSidebar() {
  sidebarOpen = !sidebarOpen;
  applySidebar();
  hostBridge?.publish();
}

/* ---------- 缩放 / 主题 / 样式 / 沉浸 ---------- */
function fontScale() {
  const value = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--font-scale"));
  return Number.isFinite(value) && value > 0 ? value : 1;
}

function setZoom(v) {
  const nextZoom = Math.min(1.6, Math.max(0.7, v));
  const nextFontSize = (17 * nextZoom * fontScale()).toFixed(1) + "px";
  const zoomChanged = nextZoom !== zoom;
  const fontSizeChanged = document.documentElement.style.getPropertyValue("--fs") !== nextFontSize;
  zoom = nextZoom;
  const zoomLabel = Math.round(zoom * 100) + "%";
  if ($("zoomVal").textContent !== zoomLabel) $("zoomVal").textContent = zoomLabel;
  if (!zoomChanged && !fontSizeChanged) return;
  if (fontSizeChanged) document.documentElement.style.setProperty("--fs", nextFontSize);
  invalidateScrollMetrics();
  if (zoomChanged) readerStorage.setItem("reader_zoom", String(zoom));
  hostBridge?.publish();
}
window.addEventListener("reader-typography", () => setZoom(zoom));

function toggleShortcuts() {
  const settings = $('settingsPanel');
  if (!settings.matches(':popover-open')) settings.showPopover();
  $('shortcutsPanel').open = !$('shortcutsPanel').open;
}

function closeShortcuts() {
  if ($('settingsPanel').matches(':popover-open')) $('settingsPanel').hidePopover();
}

function setImmersive(on) {
  immersive = on;
  document.body.classList.toggle("immersive", on);
  $("exitImmersive").classList.toggle("show", on);
  readerStorage.setItem("reader_immersive", on ? "1" : "0");
  invalidateScrollMetrics();
  updateFocusParagraph(true);
  hostBridge?.publish();
}

function setFocusParagraph(on) {
  focusParagraph = on;
  document.body.classList.toggle("focus-paragraph", on);
  const toggle = $("focusParagraphToggle");
  if (toggle) { toggle.classList.toggle("active", on); toggle.setAttribute("aria-pressed", on ? "true" : "false"); }
  readerStorage.setItem("reader_focus_paragraph", on ? "1" : "0");
  invalidateScrollMetrics();
  updateFocusParagraph(true);
  hostBridge?.publish();
}

function clearFocusParagraph() {
  ReaderFocusReading?.clear($("article"));
}

function updateFocusParagraph(force = false) {
  ReaderFocusReading?.update($("article"), immersive && focusParagraph);
}

function scheduleFocusParagraph() {
  if (focusParagraphFrame) return;
  focusParagraphFrame = requestAnimationFrame(() => {
    focusParagraphFrame = 0;
    updateFocusParagraph();
  });
}

function setOutline(on, persist = true) {
  outlineOpen = on;
  document.body.classList.toggle("outline-closed", !on);
  $("outlineToggle").classList.toggle("active", on);
  if (persist) readerStorage.setItem("reader_outline", on ? "1" : "0");
  hostBridge?.publish();
  if (on && rightPanel === "graph" && graphView) {
    requestAnimationFrame(() => graphView.resize());
  }
}

function clampOutlineWidth(value) {
  return Math.min(720, Math.max(280, Math.min(value, window.innerWidth - 480)));
}

function setOutlineWidth(value, persist = false) {
  outlineWidth = clampOutlineWidth(value);
  document.documentElement.style.setProperty("--outline-width", outlineWidth + "px");
  $("outlineResize").setAttribute("aria-valuenow", String(Math.round(outlineWidth)));
  if (persist) readerStorage.setItem("reader_outline_width", String(Math.round(outlineWidth)));
  if (graphView && rightPanel === "graph") requestAnimationFrame(() => graphView.resize());
}

function setRightPanel(panel) {
  rightPanel = panel === "graph" ? "graph" : "outline";
  const graphActive = rightPanel === "graph";
  $("outlineTab").classList.toggle("active", !graphActive);
  $("graphTab").classList.toggle("active", graphActive);
  $("outlineTab").setAttribute("aria-selected", graphActive ? "false" : "true");
  $("graphTab").setAttribute("aria-selected", graphActive ? "true" : "false");
  $("outlinePanel").hidden = graphActive;
  $("graphPanel").hidden = !graphActive;
  readerStorage.setItem("reader_right_panel", rightPanel);
  hostBridge?.publish();
  if (graphActive) requestAnimationFrame(() => graphView.resize());
}

/* ---------- 内部 .md 链接跳转 ---------- */


$("article").addEventListener("click", (e) => {
  const a = e.target.closest("a[href]");
  if (!a) return;
  const directAnchor = a.getAttribute('href') || '';
  if (directAnchor.startsWith('#') && active) {
    e.preventDefault();
    selectFile(active.kind, active.path, directAnchor.slice(1) ? decodeURIComponent(directAnchor.slice(1)) : '',
      directAnchor === '#' ? { snapshot: { top: 0, references: [] } } : {});
    return;
  }
  let href;
  try {
    href = decodeURIComponent(a.getAttribute("href") || "");
  } catch {
    href = a.getAttribute("href") || "";
  }
  if (!/\.md(#.*)?$/i.test(href) || /^https?:|^#/.test(href)) return;
  e.preventDefault();
  const hrefParts = href.split("#");
  const raw = hrefParts[0].replace(/^\.\//, "");
  const anchor = hrefParts.length > 1 ? headingId(hrefParts.slice(1).join("#"), new Set()) : "";
  const destination=ReaderCourseContext.resolve(raw,active,FILES);
  if(destination)selectFile(destination.kind,destination.path,anchor);
  else showNavigationError("此文件不在课程阅读范围内，请检查课程清单或原仓库链接。");
});

/* ---------- 事件绑定 ---------- */
$("sidebarToggle").onclick = toggleSidebar;
$("sidebarClose").onclick = toggleSidebar;
$("mask").onclick = toggleSidebar;
$("searchInput").addEventListener("input", (e) => {
  searchText = e.target.value.trim();
  selectedSearchResult = -1;
  buildSidebar();
  if (active) {
    document.querySelectorAll(".file-item").forEach((el) => {
      el.classList.toggle("active",
        el.dataset.kind === active.kind && el.dataset.path === active.path);
    });
  }
});
$("zoomIn").onclick = () => setZoom(zoom + 0.05);
$("zoomOut").onclick = () => setZoom(zoom - 0.05);
$("prevFile").onclick = () => moveFile(-1);
$("nextFile").onclick = () => moveFile(1);
$('backPage').onclick = () => { saveScroll(); if (navigation.canBack) history.back(); };
$('forwardPage').onclick = () => { saveScroll(); if (navigation.canForward) history.forward(); };
$('historyPanel').addEventListener('beforetoggle', event => { if (event.newState === 'open') updateNavigation(); });
$('historySearch').addEventListener('input', updateNavigation);
$('clearHistory').onclick = () => {
  navigation.clear();updateNavigation();
};
window.addEventListener('popstate', event => {
  clearTimeout(scrollSaveTimer);
  const entry = navigation.adopt(event.state);
  if (entry) {
    active = null;
    selectFile(entry.kind, entry.path, '', { traversal: true, snapshot: entry.snapshot });
  }
  updateNavigation();
});
$("pinFileBtn").onclick = toggleActivePin;
const previewMedia = window.matchMedia('(max-width: 760px)');
function updatePreviewPreference() {
  const enabled = ReaderPreviewPreference.previewEnabled(readerStorage.getItem('reader_preview_enabled'), previewMedia.matches);
  ReaderProblemPreviews.setEnabled(enabled);
  $('previewToggle').setAttribute('aria-pressed', String(enabled));
  $('previewToggle').textContent = enabled ? '三维：开' : '三维：关';
  hostBridge?.publish();
}
function togglePreview() {
  readerStorage.setItem('reader_preview_enabled', String($('previewToggle').getAttribute('aria-pressed') !== 'true'));
  updatePreviewPreference();
}
$('previewToggle').onclick = togglePreview;
previewMedia.addEventListener('change', updatePreviewPreference);
updatePreviewPreference();
$("outlineToggle").onclick = () => setOutline(!outlineOpen);
$("outlineClose").onclick = () => setOutline(false);
$("outlineTab").onclick = () => setRightPanel("outline");
$("graphTab").onclick = () => setRightPanel("graph");
$("immersiveToggle").onclick = () => {
  setImmersive(!immersive);
  closeShortcuts();
};
$("exitImmersive").onclick = () => setImmersive(false);
$("focusParagraphToggle").onclick = () => {
  setFocusParagraph(!focusParagraph);
  closeShortcuts();
};


document.addEventListener("wheel", (e) => {
  if (!(e.ctrlKey || e.metaKey)) return;
  if (e.target.closest("#graphCanvas")) return;
  e.preventDefault();
  setZoom(zoom + (e.deltaY < 0 ? 0.05 : -0.05));
}, { passive: false });

$("graphCanvas").addEventListener("wheel", (e) => {
  if (!(e.ctrlKey || e.metaKey)) return;
  e.preventDefault();
  e.stopPropagation();
}, { passive: false });

$("outlineResize").addEventListener("pointerdown", (e) => {
  if (window.matchMedia("(max-width: 1160px)").matches) return;
  const startX = e.clientX;
  const startWidth = outlineWidth;
  const handle = e.currentTarget;
  handle.setPointerCapture(e.pointerId);
  document.body.classList.add("resizing-outline");

  handle.onpointermove = (moveEvent) => {
    setOutlineWidth(startWidth + startX - moveEvent.clientX);
  };
  handle.onpointerup = () => {
    handle.onpointermove = null;
    handle.onpointerup = null;
    handle.onpointercancel = null;
    document.body.classList.remove("resizing-outline");
    readerStorage.setItem("reader_outline_width", String(Math.round(outlineWidth)));
  };
  handle.onpointercancel = handle.onpointerup;
});

$("outlineResize").addEventListener("keydown", (e) => {
  if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(e.key)) return;
  e.preventDefault();
  if (e.key === "Home") setOutlineWidth(280, true);
  else if (e.key === "End") setOutlineWidth(720, true);
  else setOutlineWidth(outlineWidth + (e.key === "ArrowLeft" ? 20 : -20), true);
});

document.addEventListener("keydown", (e) => {
  const typing = /INPUT|TEXTAREA|SELECT/.test(document.activeElement.tagName) ||
    document.activeElement.isContentEditable;
  if (e.key === "Escape") {
    closeShortcuts();
    if (immersive) setImmersive(false);
  }
  if (e.key === "Escape" && document.activeElement === $("searchInput")) {
    clearSearch();
    $("searchInput").blur();
  }
  if (document.activeElement === $("searchInput") && e.key === "ArrowDown") {
    e.preventDefault();
    setSelectedSearchResult(selectedSearchResult + 1);
    return;
  }
  if (document.activeElement === $("searchInput") && e.key === "ArrowUp") {
    e.preventDefault();
    setSelectedSearchResult(selectedSearchResult - 1);
    return;
  }
  if (document.activeElement === $("searchInput") && e.key === "Enter") {
    const results = [...document.querySelectorAll(".search-result")];
    const target = results[selectedSearchResult >= 0 ? selectedSearchResult : 0];
    if (target) {
      e.preventDefault();
      target.click();
    }
    return;
  }
  if (!typing && (e.altKey || e.metaKey) && e.key === "ArrowLeft") {
    e.preventDefault();
    $('backPage').click();
  }
  if (!typing && (e.altKey || e.metaKey) && e.key === "ArrowRight") {
    e.preventDefault();
    $('forwardPage').click();
  }
  if (typing || e.metaKey || e.ctrlKey || e.altKey) return;
  if (e.key === "/") {
    e.preventDefault();
    if (!sidebarOpen) toggleSidebar();
    $("searchInput").focus();
  }
  if (e.key === "?") { e.preventDefault(); toggleShortcuts(); }
  if (e.key === "[") { e.preventDefault(); moveFile(-1); }
  if (e.key === "]") { e.preventDefault(); moveFile(1); }
  if (e.key.toLowerCase() === "j") $("article").scrollBy({ top: 150, behavior: "smooth" });
  if (e.key.toLowerCase() === "k") $("article").scrollBy({ top: -150, behavior: "smooth" });
  if (e.key.toLowerCase() === "b") toggleSidebar();
  if (e.key.toLowerCase() === "t") setOutline(!outlineOpen);
  if (e.key.toLowerCase() === "g") {
    if (!outlineOpen) setOutline(true);
    setRightPanel("graph");
  }
  if (e.shiftKey && e.key.toLowerCase() === "p") {
    e.preventDefault();
    toggleActivePin();
    return;
  }
  if (e.key.toLowerCase() === "p" && !$("counterpartBtn").hidden) $("counterpartBtn").click();
  if (e.key.toLowerCase() === "f" && e.shiftKey) setFocusParagraph(!focusParagraph);
  else if (e.key.toLowerCase() === "f") setImmersive(!immersive);
});

let resizeFrame = 0;
window.addEventListener("resize", () => {
  if (resizeFrame) return;
  resizeFrame = requestAnimationFrame(() => {
    resizeFrame = 0;
    if (document.body.classList.contains("native-desktop")) return;
    applySidebar();
    if (!window.matchMedia("(max-width: 1160px)").matches) setOutlineWidth(outlineWidth);
    invalidateScrollMetrics();
  });
});
$("article").addEventListener("scroll", () => {
  if (!scrollFrame) {
    scrollFrame = requestAnimationFrame(() => {
      scrollFrame = 0;
      lastScrollAt = Date.now();
      updateReadingProgress();
      updateActiveHeading();
      if (focusParagraph) scheduleFocusParagraph();
    });
  }
  clearTimeout(scrollSaveTimer);
  scrollSaveTimer = setTimeout(saveScroll, 180);
}, { passive: true });
window.addEventListener("beforeunload", saveScroll);

/* ---------- 初始化 ---------- */
setZoom(zoom);
setOutlineWidth(outlineWidth);
setImmersive(immersive);
setFocusParagraph(focusParagraph);
setOutline(outlineOpen);
if (!window.READER_NATIVE_PANELS) graphView = ReaderKnowledgeGraph.createView({
  container: $("graphCanvas"),
  empty: $("graphEmpty"),
  incoming: $("graphIncoming"),
  outgoing: $("graphOutgoing"),
  mode: $("graphMode"),
  onNavigate: (node) => selectFile(node.kind, node.path, node.anchor || ""),
  onRendered: () => typeset(),
});
setRightPanel(rightPanel);
applySidebar();

const selectionCapture=ReaderExplanation.bindCourse(()=>active,$('article'),()=>$('crumb').textContent);
hostBridge = ReaderHostBridge.install({
  paper:async options=>{
    const owner=active;
    if(!owner||owner.kind!=='exercise'||documentRendering)throw new Error('请先打开一套练习并等待加载完成。');
    const title=sidebarLabel(activePool().find(file=>file.path===owner.path)||{label:owner.path});
    return ReaderPaper.prepare(owner.source,{...options,title},src=>{
      if(src.startsWith('/media/'))return src;
      const path=localMediaPath(src,owner);return path?encodeMediaPath(path):null;
    });
  },
  prepareMaterial:async value=>value?{...value,question:await studyAssets(value.question||value.text)}:null,
  identity: () => ReaderExplanation.identity(active, $('article')),
  material: () => {
    const value=selectionCapture.material();
    if(!value)return null;
    return {...value,courseID:window.READER_SOURCE_ID||'',kind:active.kind,path:active.path};
  },
  selectionDetail: () => {
    const value=ReaderExplanation.course(active, $('article'), $('crumb')?.textContent?.trim()||'');
    if(!value)return null;
    return {text:value.text, prefix:value.prefix, suffix:value.suffix, anchor:value.anchor, context:value.context||''};
  },
  search: query => ReaderSearch.searchSections(SEARCH_SECTIONS,query),
  read: () => ({
    title: active ? sidebarLabel((activePool().find(file => file.path === active.path)) || { label: active.path }) : (window.COURSE?.title||'知序'),
    path: active?.path || '', hasDocument: !!active,
    documentKind:active?.kind || '',
    pinnedKeys:pinnedFiles,
    canUndoHistory:!!navigation.deleted,
    searchStatus:searchState,
    activeOutlineID:activeHeadingID,
    outlineItems:[...$('article').querySelectorAll('h1[id],h2[id],h3[id],h4[id]')].map(item=>({id:item.id,title:window.ReaderIOSPresentation?ReaderIOSPresentation.outlineTitle(item):item.textContent.trim(),level:Number(item.tagName.slice(1))})),
    canBack: navigation.canBack, canForward: navigation.canForward,
    pinned: !!active && pinnedFiles.includes(PINNED_FILES.documentKey(active.kind, active.path)),
    counterpart: active && findCounterpart(active.kind, active.path) ? (active.kind === 'note' ? '对应题目' : '对应笔记') : '',
    sidebar: sidebarOpen, outline: outlineOpen, panel: rightPanel, immersive, focusParagraph, zoom,
    glossaryMode,
    previews: $('previewToggle').getAttribute('aria-pressed') === 'true',
    history: navigation.records.map(record => {
      const path = documentPaths[record.kind]?.[record.path] || record.path;
      const pool = record.kind === 'note' ? FILES.notes : FILES.exercises;
      const file = pool.find(item => item.path === path);
      return { kind: record.kind, path: record.path, time: record.time,
        label: file ? sidebarLabel(file) : record.path.split('/').pop(), missing: !file };
    }),
  }),
  dispatch: (command, payload) => {
    switch (command) {
      case 'back': saveScroll(); if (navigation.canBack) history.back(); break;
      case 'forward': saveScroll(); if (navigation.canForward) history.forward(); break;
      case 'sidebar': toggleSidebar(); break;
      case 'pin': toggleActivePin(); break;
      case 'counterpart': {
        const target = active && findCounterpart(active.kind, active.path);
        if (target) selectFile(target.kind, target.path);
        break;
      }
      case 'outline': setOutline(!outlineOpen); break;
      case 'outlinePanel': setOutline(true); setRightPanel('outline'); break;
      case 'graph': setOutline(true); setRightPanel(rightPanel === 'graph' ? 'outline' : 'graph'); break;
      case 'immersive': setImmersive(!immersive); break;
      case 'focusParagraph': setFocusParagraph(!focusParagraph); break;
      case 'glossary': glossaryView?.openLibrary(); break;
      case 'glossaryMode': changeGlossaryMode(payload.mode); break;
      case 'previews': togglePreview(); break;
      case 'zoomIn': setZoom(zoom + .05); break;
      case 'zoomOut': setZoom(zoom - .05); break;
      case 'resetZoom': setZoom(1); break;
      case 'previous': moveFile(-1); break;
      case 'next': moveFile(1); break;
      case 'clearHistory': navigation.clear(); updateNavigation(); break;
      case 'redoChoices':
      case 'resetChoices': {
        const path = payload?.path || active?.path;
        if (!path) break;
        if (active?.path === path && active.kind === 'exercise') {
          const top = $('article').scrollTop;
          choiceView?.resetAll?.();
          requestAnimationFrame(() => { $('article').scrollTop = top; });
        }
        break;
      }
      case 'deleteHistory': navigation.remove(payload?.kind,payload?.path); updateNavigation(); break;
      case 'undoHistory': navigation.undo(); updateNavigation(); break;
      case 'discardHistoryUndo': navigation.deleted=null; break;
      case 'openDocument': return openHostDocument(payload);
      case 'pinDocument':
        if (['note','exercise'].includes(payload?.kind) && (payload.kind === 'note' ? FILES.notes : FILES.exercises).some(file=>file.path===payload.path)) {
          toggleDocumentPin(payload.kind,payload.path);
        }
        break;
      case 'openHistory': {
        const record = navigation.records.find(item => item.kind === payload?.kind && item.path === payload?.path);
        if (record) selectFile(record.kind, record.path, '', { snapshot: record.snapshot });
        break;
      }
    }
  },
});

if (hostBridge) {
  const connect = hostBridge.connect.bind(hostBridge);
  hostBridge.connect = () => {
    connect();
    // The desktop host defaults the web outline closed until the user opens it there.
    if (savedOutline === null && document.body.classList.contains("native-desktop")) setOutline(false);
  };
}

if (appearancePreview) {
  const classes = ["native-reader", "native-host", "reader-appearance-preview"];
  if (window.READER_APPEARANCE_MAC) classes.push("native-desktop");
  document.body.classList.add(...classes);
  const renderSample = async () => {
    await window.MathJax?.startup?.promise;
    await renderMarkdown(window.READER_APPEARANCE_PREVIEW);
  };
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", renderSample, { once: true });
  } else {
    void renderSample();
  }
} else {
if (!window.READER_NATIVE_PANELS) fetch(DATA_SOURCE.graphUrl())
  .then((response) => {
    if (!response.ok) throw new Error("HTTP " + response.status);
    return response.json();
  })
  .then((graph) => graphView.setData(graph))
  .catch((error) => {
    $("graphEmpty").hidden = false;
    $("graphEmpty").textContent = "知识图谱加载失败：" + String(error);
  });

fetch(DATA_SOURCE.searchUrl())
  .then((response) => {
    if (!response.ok) throw new Error("HTTP " + response.status);
    return response.json();
  })
  .then((index) => {
    SEARCH_SECTIONS = index.sections || [];
    searchState = "ready";
    hostBridge?.publish();
    if (searchText) buildSidebar();
  })
  .catch(() => {
    searchState = "error";
    hostBridge?.publish();
    if (searchText) buildSidebar();
  });

Promise.all([fetch(DATA_SOURCE.filesUrl()).then(r=>r.json()), fetch('/reader/document-paths.json').then(r=>r.json())])
  .then(([data, paths]) => {
    documentPaths = paths;
    const migratedPins = [...new Set((window.READER_NATIVE_PANELS ? legacyPinnedFiles : pinnedFiles).map(key => {
      const separator = key.indexOf(':');
      const kind = key.slice(0,separator);
      const old = key.slice(separator+1);
      return kind + ':' + (paths[kind]?.[old] || old);
    }))];
    for (const [kind, entries] of Object.entries(paths)) {
      for (const [old, current] of Object.entries(entries)) {
        const previous = 'reader_scroll:' + kind + ':' + old;
        const next = 'reader_scroll:' + kind + ':' + current;
        if (readerStorage.getItem(previous) !== null && readerStorage.getItem(next) === null) {
          readerStorage.setItem(next, readerStorage.getItem(previous));
          readerStorage.removeItem(previous);
        }
      }
    }
    FILES = data;
    if (window.READER_NATIVE_PANELS) {
      window.webkit.messageHandlers.mathReader.postMessage({type:'legacyPins',keys:migratedPins});
      void importChoiceHistory(paths);
    } else {
      pinnedFiles = migratedPins;
      readerStorage.setItem('reader_pinned_files', JSON.stringify(pinnedFiles));
    }
    document.title=window.COURSE?.title||'知序';
    const appName=document.querySelector('.app-name');if(appName)appName.textContent=document.title;
    buildSidebar();
    const query = new URLSearchParams(location.search);
    const requested = query.get("kind") && query.get("path")
      ? { kind: query.get("kind"), path: query.get("path"), anchor: query.get("anchor") || "" } : null;
    const last = requested || JSON.parse(readerStorage.getItem("reader_last") || "null");
    if (last) last.path = paths[last.kind]?.[last.path] || last.path;
    const pool = last && last.kind === "note" ? FILES.notes : FILES.exercises;
    if (last && pool.some((f) => f.path === last.path)) {
      const snapshot = navigation.current?.kind === last.kind && navigation.current?.path === last.path
        ? navigation.current.snapshot : null;
      selectFile(last.kind, last.path, last.anchor || "", { snapshot,remember:false });
    } else {
      const entry=ReaderCourseContext.resolve(window.COURSE?.entry||'',null,FILES);
      const first=entry||(FILES.notes[0]?{kind:'note',path:FILES.notes[0].path}:FILES.exercises[0]?{kind:'exercise',path:FILES.exercises[0].path}:null);
      if(first)selectFile(first.kind,first.path,'',{remember:false});
    }
  })
  .catch((err) => {
    $("article").innerHTML = '<div class="prose"><p class="err">加载文件列表失败：' +
      escHtml(String(err)) + "</p></div>";
  });
}

let annotationRefreshFrame = 0;
function scheduleAnnotationRefresh() {
  if (annotationRefreshFrame) return;
  annotationRefreshFrame = requestAnimationFrame(() => {
    annotationRefreshFrame = 0;
    refreshAnnotations();
  });
}

function refreshAnnotations(){
 if(!active||!window.ReaderAnnotations)return;
 const article=document.getElementById('article');
 const records=(window.ReaderSavedAnnotations||[]).filter(x=>x.path===active.path&&x.kind===active.kind);
 return ReaderAnnotations.mount(article,records,ids=>window.webkit?.messageHandlers?.mathReader?.postMessage({type:'annotation',ids}));
}
