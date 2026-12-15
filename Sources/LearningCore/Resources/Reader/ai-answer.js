(function(root) {
  'use strict';
  const article = document.getElementById('article');
  const turns = new Map();
  let glossaryView = null;
  let previous = null, pending = null, rendering = null, first = true, scrollTimer;
  let isChat = false;

  window.addEventListener('scroll', () => {
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(() => window.webkit?.messageHandlers?.studyPosition?.postMessage(window.scrollY), 300);
  });
  ReaderSelectionCopy.bind(article);
  window.ReaderSelectionHighlight?.bind(article);
  if (window.ResizeObserver && window.webkit?.messageHandlers?.studyHeight) {
    new ResizeObserver(() => window.webkit.messageHandlers.studyHeight.postMessage(article.getBoundingClientRect().height + 32)).observe(article);
  }

  function replaceBlocks(state, value) {
    const template = document.createElement('template');
    template.innerHTML = ReaderMarkdown.render(value);
    const nodes = [...template.content.childNodes].filter(node => node.nodeType !== 3 || node.textContent.trim());
    const content = nodes.map(node => node.outerHTML ?? node.textContent);
    let unchanged = 0;
    while (unchanged < content.length && unchanged < state.blocks.length && state.blocks[unchanged].source === content[unchanged]) {
      unchanged += 1;
    }
    const removed = state.blocks.splice(unchanged).map(block => block.node);
    if (removed.length) MathJax.typesetClear(removed);
    removed.forEach(node => node.remove());
    return nodes.slice(unchanged).map((node, index) => {
      const block = document.createElement('div');
      block.className = 'chat-markdown-block';
      block.append(node);
      state.content.append(block);
      state.blocks.push({source: content[index + unchanged], node: block});
      ReaderCodeBlocks.enhance(block);
      return block;
    });
  }

  function mountQuiz(state, message) {
    const quiz = message.quiz;
    const key = JSON.stringify([quiz ? message.quizKey : null, message.quizInvalid]);
    if (key === state.quizKey) return false;
    state.quizView?.dispose();
    MathJax.typesetClear([state.quiz]);
    state.quiz.replaceChildren();
    state.quizKey = key;
    if (message.quizInvalid) {
      const error = document.createElement('p');
      error.className = 'chat-quiz-error';
      error.textContent = '选择题未能生成可作答版本。';
      state.quiz.append(error);
    }
    if (!quiz) return false;
    const history = Object.assign({}, message.quizHistory);
    const items = quiz.questions.map((question, index) => {
      const id = message.quizKey + '-' + (index + 1);
      const label = '第 ' + (index + 1) + ' 题';
      const card = document.createElement('section');
      card.className = 'chat-quiz-question';
      const number = document.createElement('div');
      number.className = 'chat-quiz-number';
      number.textContent = label;
      const stem = document.createElement('div');
      stem.innerHTML = ReaderMarkdown.render(question.stem);
      const options = document.createElement('ul');
      options.dataset.studyQuestion = id;
      const letters = question.options.map((option, offset) => {
        const letter = 'ABCDEF'[offset];
        const row = document.createElement('li');
        const mark = document.createElement('strong');
        mark.textContent = letter + '.';
        const content = document.createElement('span');
        content.innerHTML = ReaderMarkdown.render(option);
        row.append(mark, content);
        options.append(row);
        return letter;
      });
      const correct = question.correct.map(offset => letters[offset]).sort();
      const body = question.stem + '\n\n' + question.options.map((option, index) => '- ' + letters[index] + '. ' + option).join('\n');
      card.append(number, stem, options);
      state.quiz.append(card);
      return {id, label, question:body, answer:'参考答案：' + correct.join('、') + '。\n\n' + question.explanation, correct};
    });
    state.quizView = ReaderStudyChoices.mount(state.quiz, items, {
      render: ReaderMarkdown.render,
      typeset: nodes => MathJax.typesetPromise(nodes).then(() => window.ReaderMathSelection?.decorateAll(nodes)),
      store: {load: () => history, save: value => Object.assign(history, value)},
      onAnswered: (item, attempts) => window.webkit?.messageHandlers?.studyQuiz?.postMessage({...item, attempts})
    });
    return true;
  }

  async function updateChat(messages, streaming) {
    const ids = new Set(messages.map(message => message.id));
    for (const [id, state] of turns) {
      if (ids.has(id)) continue;
      state.quizView?.dispose();
      MathJax.typesetClear([state.container]);
      state.container.remove();
      turns.delete(id);
    }
    let anchor = article.firstElementChild;
    const changed = [];
    for (const [index, message] of messages.entries()) {
      let state = turns.get(message.id);
      if (!state) {
        const container = document.createElement('section');
        container.dataset.role = message.role;
        container.className = 'chat-turn';
        const label = document.createElement('div');
        label.dataset.copyIgnore = 'true';
        label.className = 'chat-role-label';
        label.textContent = message.role === 'user' ? '你' : '知序';
        const content = document.createElement('div');
        content.className = 'chat-turn-content';
        const quiz = document.createElement('div');
        container.append(label, content, quiz);
        state = {container, content, quiz, blocks: [], value: null};
        turns.set(message.id, state);
      }
      if (anchor !== state.container) article.insertBefore(state.container, anchor);
      anchor = state.container.nextElementSibling;
      const selected = streaming && index === messages.length - 1 && message.role === 'assistant';
      const value = selected ? ReaderMarkdown.streamPrefix(message.text) : message.text;
      if (state.value !== value) {
        changed.push(...replaceBlocks(state, value));
        state.value = value;
      }
      if (mountQuiz(state, message)) changed.push(state.quiz);
    }
    if (changed.length) await MathJax.typesetPromise(changed);
    window.ReaderMathSelection?.decorateAll(changed);
    window.ReaderSelectionHighlight?.refresh();
  }

  async function run() {
    await MathJax.startup.promise;
    while (pending !== null) {
      const next = pending;
      pending = null;
      const following = window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 80;
      const position = window.scrollY;
      const chat = Array.isArray(next.messages);
      const priorTurns = turns.size;
      if (chat !== isChat) {
        glossaryView?.dispose();
        glossaryView = null;
        MathJax.typesetClear([article]);
        article.replaceChildren();
        turns.clear();
        previous = null;
        isChat = chat;
        document.documentElement.classList.toggle('chat-transcript', chat);
      }
      if (chat) {
        await updateChat(next.messages, next.streaming);
      } else {
        const value = next.streaming ? ReaderMarkdown.streamPrefix(next.source) : next.source;
        if (value === previous) continue;
        glossaryView?.dispose();
        glossaryView = null;
        MathJax.typesetClear([article]);
        article.innerHTML = ReaderMarkdown.render(value);
        ReaderCodeBlocks.enhance(article);
        await MathJax.typesetPromise([article]);
        window.ReaderMathSelection?.decorate(article);
        window.ReaderSelectionHighlight?.refresh();
        if (next.glossary) {
          const library = JSON.parse(next.glossary);
          glossaryView = await ReaderGlossaryUI.mount(article, {
            library, mode: next.mode,
            onPresent: ids => window.webkit?.messageHandlers?.studyTerm?.postMessage(ids),
            typeset: nodes => MathJax.typesetPromise(nodes).then(() => window.ReaderMathSelection?.decorateAll(nodes)),
            onNavigate: note => window.webkit?.messageHandlers?.studyTerm?.postMessage({kind: note.kind, path: note.path, anchor: note.anchor})
          });
        }
        previous = value;
      }
      const grew = chat && turns.size > priorTurns;
      window.scrollTo(0, first ? (chat ? document.documentElement.scrollHeight : next.position)
        : next.follow && (following || grew) ? document.documentElement.scrollHeight : position);
      first = false;
    }
  }

  function update(source, follow = true, position = 0, glossary = '', mode = 'off', streaming = false, messages = null) {
    pending = {source, follow, position, glossary, mode, streaming, messages};
    if (rendering === null) rendering = run().finally(() => { rendering = null; });
    return rendering;
  }

  root.AIAnswer = {update, selectedText: () => ReaderSelectionCopy.selectionMarkdown(article)};
})(window);
