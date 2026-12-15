(function () {
  'use strict';

  const GALLERY_STORAGE_KEY = 'permuse_local_prints_v1';
  const READING_SIZE_STORAGE_KEY = 'permuse_chat_reading_size_v1';
  const READING_SIZES = ['standard', 'large', 'xlarge'];
  const READING_SIZE_LABELS = {
    standard: 'Standard',
    large: 'Large',
    xlarge: 'Extra large'
  };
  const MAX_QUOTE_CHARS = 240;
  const MAX_QUOTE_LINES = 4;
  const MAX_STORED_PRINTS = 12;
  const ALLOWED_IMAGE_MIMES = new Set(['image/png', 'image/jpeg', 'image/webp', 'image/gif']);

  const EXPLORE_PROMPTS = [
    {
      kicker: 'Local weather',
      title: 'Today in detail',
      desc: 'Current conditions, temperature range, and whether to pack rain gear.',
      prompt: 'What is the current local weather and forecast for the rest of today?'
    },
    {
      kicker: 'Writing',
      title: 'Editorial polish',
      desc: 'Tighten a draft for clarity, pacing, and directness without changing your voice.',
      prompt: 'Act as a sharp editor. Ask me for a draft, then tighten it for clarity while keeping my tone.'
    },
    {
      kicker: 'Reasoning',
      title: 'Decision memo',
      desc: 'Weigh two options with trade-offs, blind spots, and a concrete recommendation.',
      prompt: 'Help me compare two options I am deciding between. Ask me for the options and constraints first.'
    },
    {
      kicker: 'Code',
      title: 'Debug with precision',
      desc: 'Isolate a bug from symptoms, logs, or a short snippet step by step.',
      prompt: 'Help me diagnose a bug methodically. Ask for the symptom, expected behavior, and relevant code.'
    },
    {
      kicker: 'Reading',
      title: 'Distill a long text',
      desc: 'Extract core arguments, open questions, and concrete takeaways.',
      prompt: 'I will paste a passage or article. Summarize its main thesis, key evidence, and any gaps.'
    }
  ];

  /* Bridge State */
  let nextRequestId = 1;
  const pendingCalls = new Map();

  function bridgeAvailable() {
    return Boolean(window.Permuse && typeof window.Permuse.invoke === 'function');
  }

  window.permuseResult = function permuseResult(id, ok, value) {
    const numericId = Number(id);
    const entry = pendingCalls.get(numericId);
    if (!entry) return;
    pendingCalls.delete(numericId);
    if (ok) {
      entry.resolve(value);
    } else {
      const message = typeof value === 'string' && value.trim()
        ? value.trim()
        : (value && typeof value.message === 'string' ? value.message : 'Request failed');
      entry.reject(new Error(message));
    }
  };

  function invokeNative(op, args) {
    return new Promise((resolve, reject) => {
      if (!bridgeAvailable()) {
        reject(new Error('Native Android bridge is unavailable in this environment.'));
        return;
      }
      const id = nextRequestId++;
      pendingCalls.set(id, { resolve, reject, op });
      try {
        window.Permuse.invoke(JSON.stringify({ id, op, args: args || {} }));
      } catch (err) {
        pendingCalls.delete(id);
        reject(err instanceof Error ? err : new Error(String(err)));
      }
    });
  }

  /* App State */
  const appState = {
    activeView: 'chat',
    drawerOpen: false,
    readingSize: 'standard',
    imeVisible: false,
    nativeInsetsApplied: false,
    name: '',
    base: '',
    model: '',
    imageModel: '',
    hasKey: false,
    autoLocation: false,
    threads: [],
    activeThreadId: '',
    sending: false,
    pendingUserMessage: null,
    generatingImage: false,
    fetchingModels: false,
    models: [],
    prints: [],
    currentPrintId: '',
    sidebarQuery: '',
    libraryQuery: '',
    libraryFilter: 'all',
    armedDeleteId: '',
    armedDeleteTimer: 0,
    toastTimer: 0
  };

  /* DOM References */
  const dom = {
    menuToggleBtn: document.getElementById('menuToggleBtn'),
    topbarTitle: document.getElementById('topbarTitle'),
    routePillBtn: document.getElementById('routePillBtn'),
    routeDot: document.getElementById('routeDot'),
    routeLabel: document.getElementById('routeLabel'),
    topNewChatBtn: document.getElementById('topNewChatBtn'),
    toastBanner: document.getElementById('toastBanner'),

    drawerBackdrop: document.getElementById('drawerBackdrop'),
    sidebarDrawer: document.getElementById('sidebarDrawer'),
    drawerCloseBtn: document.getElementById('drawerCloseBtn'),
    drawerNewChatBtn: document.getElementById('drawerNewChatBtn'),
    sidebarSearchInput: document.getElementById('sidebarSearchInput'),
    sidebarSearchClear: document.getElementById('sidebarSearchClear'),
    drawerThreadCount: document.getElementById('drawerThreadCount'),
    drawerThreadList: document.getElementById('drawerThreadList'),
    drawerProvidersBtn: document.getElementById('drawerProvidersBtn'),
    drawerProviderName: document.getElementById('drawerProviderName'),
    drawerProviderSub: document.getElementById('drawerProviderSub'),

    viewPanels: Array.from(document.querySelectorAll('.view-panel')),
    floatingNavWrap: document.getElementById('floatingNavWrap'),
    navButtons: Array.from(document.querySelectorAll('.nav-pill-btn')),
    readingSizeGroups: Array.from(document.querySelectorAll('[role="radiogroup"]')),
    readingSizeButtons: Array.from(document.querySelectorAll('[data-reading-size]')),

    chatScroll: document.getElementById('chatScroll'),
    chatWelcome: document.getElementById('chatWelcome'),
    chatSetupCallout: document.getElementById('chatSetupCallout'),
    chatOpenProvidersBtn: document.getElementById('chatOpenProvidersBtn'),
    chatStarterGrid: document.getElementById('chatStarterGrid'),
    chatTranscript: document.getElementById('chatTranscript'),
    chatComposerForm: document.getElementById('chatComposerForm'),
    chatInput: document.getElementById('chatInput'),
    weatherQuickBtn: document.getElementById('weatherQuickBtn'),
    composerModelHint: document.getElementById('composerModelHint'),
    chatStopBtn: document.getElementById('chatStopBtn'),
    chatSendBtn: document.getElementById('chatSendBtn'),

    imageForm: document.getElementById('imageForm'),
    imagePromptInput: document.getElementById('imagePromptInput'),
    imageModelInput: document.getElementById('imageModelInput'),
    imageFetchModelsBtn: document.getElementById('imageFetchModelsBtn'),
    imageModelDefaultHint: document.getElementById('imageModelDefaultHint'),
    imageGenerateBtn: document.getElementById('imageGenerateBtn'),
    imageStopBtn: document.getElementById('imageStopBtn'),
    currentPrintCard: document.getElementById('currentPrintCard'),
    currentPrintImg: document.getElementById('currentPrintImg'),
    currentPrintPrompt: document.getElementById('currentPrintPrompt'),
    currentPrintModel: document.getElementById('currentPrintModel'),
    currentPrintTime: document.getElementById('currentPrintTime'),
    currentPrintDownload: document.getElementById('currentPrintDownload'),
    currentPrintReuseBtn: document.getElementById('currentPrintReuseBtn'),
    galleryTitle: document.getElementById('galleryTitle'),
    clearGalleryBtn: document.getElementById('clearGalleryBtn'),
    galleryEmptyCard: document.getElementById('galleryEmptyCard'),
    imageGalleryGrid: document.getElementById('imageGalleryGrid'),

    exploreLocationToggle: document.getElementById('exploreLocationToggle'),
    exploreWeatherDesc: document.getElementById('exploreWeatherDesc'),
    exploreCheckWeatherBtn: document.getElementById('exploreCheckWeatherBtn'),
    exploreForecastBtn: document.getElementById('exploreForecastBtn'),
    exploreFetchModelsBtn: document.getElementById('exploreFetchModelsBtn'),
    exploreModelsStatus: document.getElementById('exploreModelsStatus'),
    exploreModelsList: document.getElementById('exploreModelsList'),
    explorePromptGrid: document.getElementById('explorePromptGrid'),

    librarySearchInput: document.getElementById('librarySearchInput'),
    librarySearchClear: document.getElementById('librarySearchClear'),
    libraryFilterBtns: Array.from(document.querySelectorAll('[data-lib-filter]')),
    libraryList: document.getElementById('libraryList'),

    providerForm: document.getElementById('providerForm'),
    providerNameInput: document.getElementById('providerNameInput'),
    providerBaseInput: document.getElementById('providerBaseInput'),
    providerModelInput: document.getElementById('providerModelInput'),
    providerImageModelInput: document.getElementById('providerImageModelInput'),
    providerFetchModelsBtn: document.getElementById('providerFetchModelsBtn'),
    providerModelsChips: document.getElementById('providerModelsChips'),
    providerKeyBadge: document.getElementById('providerKeyBadge'),
    providerKeyInput: document.getElementById('providerKeyInput'),
    toggleKeyVisibilityBtn: document.getElementById('toggleKeyVisibilityBtn'),
    providerSaveBtn: document.getElementById('providerSaveBtn'),
    providerClearKeyBtn: document.getElementById('providerClearKeyBtn'),
    providerLocationToggle: document.getElementById('providerLocationToggle'),
    providerModelsDatalist: document.getElementById('providerModelsDatalist')
  };

  /* Helpers */
  function showToast(message, isError) {
    window.clearTimeout(appState.toastTimer);
    dom.toastBanner.textContent = message;
    dom.toastBanner.classList.toggle('error', Boolean(isError));
    dom.toastBanner.hidden = false;
    appState.toastTimer = window.setTimeout(() => {
      dom.toastBanner.hidden = true;
    }, isError ? 4600 : 2800);
  }

  function formatTimestamp(at) {
    if (!at) return '';
    const date = typeof at === 'number' ? new Date(at) : new Date(String(at));
    if (Number.isNaN(date.getTime())) return '';
    const now = new Date();
    const sameDay = date.toDateString() === now.toDateString();
    if (sameDay) {
      return date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    }
    return date.toLocaleDateString([], { month: 'short', day: 'numeric' });
  }

  function sanitizeMime(mime) {
    const normalized = typeof mime === 'string' ? mime.trim().toLowerCase() : '';
    return ALLOWED_IMAGE_MIMES.has(normalized) ? normalized : 'image/png';
  }

  function extensionForMime(mime) {
    if (mime === 'image/jpeg') return 'jpg';
    if (mime === 'image/webp') return 'webp';
    if (mime === 'image/gif') return 'gif';
    return 'png';
  }

  function printDataUrl(print) {
    return 'data:' + sanitizeMime(print.mime) + ';base64,' + print.base64;
  }

  function isProviderConfigured() {
    return Boolean(appState.base && appState.base.trim().toLowerCase().startsWith('https://'));
  }

  function getActiveThread() {
    if (!appState.activeThreadId) return null;
    return appState.threads.find((t) => t.id === appState.activeThreadId) || null;
  }

  function autoResizeTextarea(el) {
    el.style.height = 'auto';
    el.style.height = Math.min(el.scrollHeight, 168) + 'px';
  }

  function loadReadingSize() {
    try {
      const saved = window.localStorage.getItem(READING_SIZE_STORAGE_KEY);
      if (saved && READING_SIZES.includes(saved)) return saved;
    } catch (_) {
      /* ignore storage errors */
    }
    return 'standard';
  }

  function persistReadingSize(size) {
    try {
      window.localStorage.setItem(READING_SIZE_STORAGE_KEY, size);
    } catch (_) {
      /* ignore storage errors */
    }
  }

  function applyReadingSize(size, options) {
    const opts = options || {};
    const normalized = READING_SIZES.includes(size) ? size : 'standard';
    appState.readingSize = normalized;
    if (normalized === 'standard') {
      document.documentElement.removeAttribute('data-reading-size');
    } else {
      document.documentElement.setAttribute('data-reading-size', normalized);
    }
    dom.readingSizeButtons.forEach((btn) => {
      const active = btn.dataset.readingSize === normalized;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-checked', active ? 'true' : 'false');
      btn.tabIndex = active ? 0 : -1;
    });
    if (opts.persist) {
      persistReadingSize(normalized);
    }
    if (opts.announce) {
      showToast('Chat reading size: ' + READING_SIZE_LABELS[normalized], false);
    }
    if (dom.chatInput) {
      autoResizeTextarea(dom.chatInput);
    }
  }

  function setImeVisibility(visible) {
    const isOpen = Boolean(visible);
    const changed = appState.imeVisible !== isOpen;
    appState.imeVisible = isOpen;
    document.body.classList.toggle('ime-open', isOpen);
    if (dom.floatingNavWrap) {
      dom.floatingNavWrap.setAttribute('aria-hidden', isOpen ? 'true' : 'false');
      if ('inert' in dom.floatingNavWrap) {
        dom.floatingNavWrap.inert = isOpen;
      }
    }
    dom.navButtons.forEach((btn) => {
      btn.tabIndex = isOpen ? -1 : 0;
    });
    if (isOpen && changed) {
      const focused = document.activeElement;
      if (focused === dom.chatInput) {
        scrollChatToBottom();
      } else if (focused && (focused.tagName === 'INPUT' || focused.tagName === 'TEXTAREA') && typeof focused.scrollIntoView === 'function') {
        window.requestAnimationFrame(() => {
          focused.scrollIntoView({ block: 'nearest' });
        });
      }
    }
  }

  window.permuseInsets = function permuseInsets(topPx, rightPx, bottomPx, leftPx, imeBottomPx, imeOpen, density) {
    appState.nativeInsetsApplied = true;
    const dpr = (window.devicePixelRatio && window.devicePixelRatio > 0)
      ? window.devicePixelRatio
      : (Number(density) > 0 ? Number(density) : 1);
    const toCssPx = (px) => (Math.max(0, Number(px) || 0) / dpr).toFixed(2) + 'px';
    const rootStyle = document.documentElement.style;
    rootStyle.setProperty('--safe-top', toCssPx(topPx));
    rootStyle.setProperty('--safe-right', toCssPx(rightPx));
    rootStyle.setProperty('--safe-bottom', toCssPx(bottomPx));
    rootStyle.setProperty('--safe-left', toCssPx(leftPx));
    rootStyle.setProperty('--ime-bottom', toCssPx(imeBottomPx));
    setImeVisibility(Boolean(imeOpen));
  };

  function setupVisualViewportFallback() {
    if (!window.visualViewport) return;
    const syncFromViewport = () => {
      if (appState.nativeInsetsApplied) return;
      const vv = window.visualViewport;
      const diff = Math.max(0, window.innerHeight - vv.height - vv.offsetTop);
      const imeOpen = diff > 100;
      document.documentElement.style.setProperty('--ime-bottom', (imeOpen ? diff : 0).toFixed(2) + 'px');
      setImeVisibility(imeOpen);
    };
    window.visualViewport.addEventListener('resize', syncFromViewport);
    window.visualViewport.addEventListener('scroll', syncFromViewport);
  }

  function buildQuotedExcerpt(content, speakerLabel) {
    const cleaned = String(content || '')
      .replace(/\r\n?/g, '\n')
      .replace(/\n{3,}/g, '\n\n')
      .trim();
    if (!cleaned) return '';

    let truncated = false;
    let lines = cleaned.split('\n').map((line) => line.replace(/[ \t]+$/g, ''));
    if (lines.length > MAX_QUOTE_LINES) {
      lines = lines.slice(0, MAX_QUOTE_LINES);
      truncated = true;
    }

    let excerpt = lines.join('\n').trim();
    if (excerpt.length > MAX_QUOTE_CHARS) {
      let cut = excerpt.slice(0, MAX_QUOTE_CHARS).trimEnd();
      const lastSpace = cut.lastIndexOf(' ');
      if (lastSpace > MAX_QUOTE_CHARS * 0.65) {
        cut = cut.slice(0, lastSpace).trimEnd();
      }
      excerpt = cut;
      truncated = true;
    }
    if (truncated && !excerpt.endsWith('…')) {
      excerpt = excerpt.replace(/[.,;:!?\-–—\s]+$/, '') + '…';
    }

    const header = '> Quoted (' + speakerLabel + '):';
    const body = excerpt
      .split('\n')
      .map((line) => (line.length > 0 ? '> ' + line : '>'))
      .join('\n');
    return header + '\n' + body;
  }

  function quoteMessageIntoReply(msg, btn) {
    if (!msg || !msg.content || !msg.content.trim()) return;
    const speakerLabel = msg.role === 'user' ? 'You' : (appState.name || 'Permuse');
    const block = buildQuotedExcerpt(msg.content, speakerLabel);
    if (!block) return;

    const existing = dom.chatInput.value;
    let nextValue;
    if (existing.trim().length === 0) {
      nextValue = block + '\n\n';
    } else if (existing.endsWith('\n\n')) {
      nextValue = existing + block + '\n\n';
    } else if (existing.endsWith('\n')) {
      nextValue = existing + '\n' + block + '\n\n';
    } else {
      nextValue = existing + '\n\n' + block + '\n\n';
    }

    dom.chatInput.value = nextValue;
    autoResizeTextarea(dom.chatInput);
    dom.chatSendBtn.disabled = appState.sending || !dom.chatInput.value.trim();
    dom.chatInput.focus();
    const endPos = dom.chatInput.value.length;
    try {
      dom.chatInput.setSelectionRange(endPos, endPos);
    } catch (_) {
      /* ignore selection errors */
    }
    dom.chatInput.scrollTop = dom.chatInput.scrollHeight;

    if (btn) {
      const prev = btn.textContent;
      btn.textContent = 'Quoted';
      window.setTimeout(() => {
        btn.textContent = prev;
      }, 1200);
    }
    showToast('Added quote to reply draft', false);
  }

  function loadStoredPrints() {
    try {
      const raw = window.localStorage.getItem(GALLERY_STORAGE_KEY);
      if (!raw) return [];
      const parsed = JSON.parse(raw);
      if (!Array.isArray(parsed)) return [];
      return parsed.filter((item) => item && typeof item.base64 === 'string' && item.base64.length > 0);
    } catch (_) {
      return [];
    }
  }

  function persistPrints() {
    const list = appState.prints.slice(0, MAX_STORED_PRINTS);
    while (list.length > 0) {
      try {
        window.localStorage.setItem(GALLERY_STORAGE_KEY, JSON.stringify(list));
        return;
      } catch (_) {
        list.pop();
      }
    }
    try {
      window.localStorage.removeItem(GALLERY_STORAGE_KEY);
    } catch (_) {
      /* ignore storage errors */
    }
  }

  /* State Sync */
  function applyNativeState(raw, options) {
    const opts = options || {};
    const data = raw && typeof raw === 'object' ? raw : {};
    appState.name = typeof data.name === 'string' ? data.name : '';
    appState.base = typeof data.base === 'string' ? data.base : '';
    appState.model = typeof data.model === 'string' ? data.model : '';
    appState.imageModel = typeof data.imageModel === 'string' ? data.imageModel : '';
    appState.hasKey = Boolean(data.hasKey);
    appState.autoLocation = Boolean(data.autoLocation);

    const threads = Array.isArray(data.threads) ? data.threads : [];
    appState.threads = threads
      .filter((t) => t && typeof t.id === 'string')
      .map((t) => ({
        id: t.id,
        title: typeof t.title === 'string' && t.title.trim() ? t.title.trim() : 'Untitled chat',
        at: t.at || 0,
        messages: Array.isArray(t.messages)
          ? t.messages.map((m) => ({
              role: m && typeof m.role === 'string' ? m.role : 'assistant',
              content: m && typeof m.content === 'string' ? m.content : ''
            }))
          : []
      }))
      .sort((a, b) => Number(b.at || 0) - Number(a.at || 0));

    if (appState.activeThreadId && !appState.threads.some((t) => t.id === appState.activeThreadId)) {
      appState.activeThreadId = '';
    }

    if (!opts.preserveProviderInputs) {
      syncProviderFormFromState();
    }
    renderAll();
  }

  function syncProviderFormFromState() {
    dom.providerNameInput.value = appState.name;
    dom.providerBaseInput.value = appState.base;
    dom.providerModelInput.value = appState.model;
    dom.providerImageModelInput.value = appState.imageModel;
    dom.providerKeyInput.value = '';
    dom.providerKeyInput.placeholder = appState.hasKey
      ? 'Saved in Android Keystore (leave blank to keep)'
      : 'sk-...';
  }

  async function refreshState(options) {
    const fresh = await invokeNative('state', {});
    applyNativeState(fresh, options);
    return fresh;
  }

  /* View & Drawer Navigation */
  window.permuseBack = () => {
    if (appState.drawerOpen) { setDrawerOpen(false); return true; }
    if (appState.activeView !== 'chat') { setActiveView('chat'); return true; }
    return false;
  };
  function setActiveView(viewName) {
    appState.activeView = viewName;
    dom.viewPanels.forEach((panel) => {
      const match = panel.dataset.view === viewName;
      panel.hidden = !match;
      panel.classList.toggle('active', match);
    });
    dom.navButtons.forEach((btn) => {
      const match = btn.dataset.nav === viewName;
      btn.classList.toggle('active', match);
      btn.setAttribute('aria-selected', match ? 'true' : 'false');
      if (match) {
        btn.setAttribute('aria-current', 'page');
      } else {
        btn.removeAttribute('aria-current');
      }
    });
    renderTopbar();
    if (viewName === 'library') renderLibrary();
    if (viewName === 'images') renderImagesView();
  }

  function setDrawerOpen(open) {
    appState.drawerOpen = Boolean(open);
    dom.sidebarDrawer.classList.toggle('open', appState.drawerOpen);
    dom.sidebarDrawer.setAttribute('aria-hidden', appState.drawerOpen ? 'false' : 'true');
    dom.drawerBackdrop.hidden = !appState.drawerOpen;
    dom.menuToggleBtn.setAttribute('aria-expanded', appState.drawerOpen ? 'true' : 'false');
    if (appState.drawerOpen) {
      dom.drawerCloseBtn.focus();
    } else {
      clearArmedDelete();
    }
  }

  function clearArmedDelete() {
    window.clearTimeout(appState.armedDeleteTimer);
    appState.armedDeleteId = '';
  }

  /* Rendering */
  function renderAll() {
    renderTopbar();
    renderSidebar();
    renderChatView();
    renderImagesView();
    renderExploreView();
    renderLibrary();
    renderProviderView();
  }

  function renderTopbar() {
    const titles = {
      chat: getActiveThread() ? getActiveThread().title : 'Permuse',
      images: 'Images',
      explore: 'Explore',
      library: 'Library',
      providers: 'Providers'
    };
    dom.topbarTitle.textContent = titles[appState.activeView] || 'Permuse';

    const ready = isProviderConfigured();
    dom.routeDot.classList.toggle('ready', ready);
    if (ready) {
      const parts = [];
      if (appState.name) parts.push(appState.name);
      if (appState.model) parts.push(appState.model);
      dom.routeLabel.textContent = parts.length ? parts.join(' · ') : appState.base.replace(new RegExp('^https://', 'i'), '');
    } else {
      dom.routeLabel.textContent = 'Configure provider';
    }

    dom.composerModelHint.textContent = appState.model || (ready ? 'default model' : 'no provider');
  }

  function renderSidebar() {
    const q = appState.sidebarQuery.trim().toLowerCase();
    dom.sidebarSearchClear.hidden = !q;

    const filtered = appState.threads.filter((thread) => {
      if (!q) return true;
      if (thread.title.toLowerCase().includes(q)) return true;
      return thread.messages.some((m) => m.content.toLowerCase().includes(q));
    });

    dom.drawerThreadCount.textContent = q
      ? filtered.length + ' matching ' + (filtered.length === 1 ? 'chat' : 'chats')
      : 'Recent conversations (' + appState.threads.length + ')';

    dom.drawerThreadList.textContent = '';
    if (filtered.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'drawer-empty';
      empty.textContent = q
        ? 'No conversations match "' + appState.sidebarQuery.trim() + '".'
        : 'Your conversations will appear here once you send a message.';
      dom.drawerThreadList.appendChild(empty);
    } else {
      filtered.forEach((thread) => {
        const row = document.createElement('div');
        row.className = 'thread-row' + (thread.id === appState.activeThreadId ? ' active' : '');
        row.setAttribute('role', 'listitem');

        const openBtn = document.createElement('button');
        openBtn.type = 'button';
        openBtn.className = 'thread-open-btn';
        openBtn.addEventListener('click', () => {
          appState.activeThreadId = thread.id;
          setDrawerOpen(false);
          setActiveView('chat');
          renderChatView();
          renderSidebar();
          scrollChatToBottom();
        });

        const titleEl = document.createElement('span');
        titleEl.className = 'thread-title';
        titleEl.textContent = thread.title;

        const metaEl = document.createElement('span');
        metaEl.className = 'thread-meta';
        const msgCount = thread.messages.length;
        const timeStr = formatTimestamp(thread.at);
        metaEl.textContent = [timeStr, msgCount + ' ' + (msgCount === 1 ? 'msg' : 'msgs')]
          .filter(Boolean)
          .join(' · ');

        openBtn.appendChild(titleEl);
        openBtn.appendChild(metaEl);

        const delBtn = document.createElement('button');
        delBtn.type = 'button';
        const isArmed = appState.armedDeleteId === thread.id;
        delBtn.className = 'thread-delete-btn' + (isArmed ? ' armed' : '');
        delBtn.setAttribute('aria-label', isArmed ? 'Confirm delete ' + thread.title : 'Delete ' + thread.title);
        delBtn.textContent = isArmed ? 'Delete?' : '×';
        delBtn.addEventListener('click', (e) => {
          e.stopPropagation();
          handleDeleteThreadClick(thread.id);
        });

        row.appendChild(openBtn);
        row.appendChild(delBtn);
        dom.drawerThreadList.appendChild(row);
      });
    }

    dom.drawerProviderName.textContent = appState.name || (isProviderConfigured() ? 'Saved provider' : 'No provider set');
    dom.drawerProviderSub.textContent = isProviderConfigured()
      ? (appState.model || appState.base)
      : 'Tap to configure HTTPS endpoint';
  }

  function renderChatView() {
    const thread = getActiveThread();
    const hasMessages = Boolean((thread && thread.messages.length > 0) || appState.pendingUserMessage);

    dom.chatWelcome.hidden = hasMessages;
    dom.chatTranscript.hidden = !hasMessages;
    dom.chatSetupCallout.hidden = isProviderConfigured();

    dom.chatStopBtn.hidden = !appState.sending;
    dom.chatSendBtn.hidden = appState.sending;
    dom.chatSendBtn.disabled = appState.sending || !dom.chatInput.value.trim();
    dom.weatherQuickBtn.disabled = appState.sending;

    if (!hasMessages) {
      dom.chatTranscript.textContent = '';
      return;
    }

    dom.chatTranscript.textContent = '';
    const messages = thread ? thread.messages.slice() : [];
    if (appState.pendingUserMessage) {
      messages.push({ role: 'user', content: appState.pendingUserMessage, pending: true });
    }

    messages.forEach((msg) => {
      const isUser = msg.role === 'user';
      const article = document.createElement('article');
      article.className = 'message ' + (isUser ? 'user' : 'assistant');

      const roleEl = document.createElement('div');
      roleEl.className = 'message-role';
      roleEl.textContent = isUser ? 'You' : (appState.name || 'Permuse');

      const bubble = document.createElement('div');
      bubble.className = 'message-bubble';
      bubble.textContent = msg.content;

      article.appendChild(roleEl);
      article.appendChild(bubble);

      if (!msg.pending && msg.content && msg.content.trim()) {
        const actions = document.createElement('div');
        actions.className = 'message-actions';

        const quoteBtn = document.createElement('button');
        quoteBtn.type = 'button';
        quoteBtn.className = 'msg-action-btn';
        quoteBtn.textContent = 'Quote';
        quoteBtn.setAttribute('aria-label', isUser ? 'Quote your message in reply' : 'Quote reply in draft');
        quoteBtn.addEventListener('click', () => quoteMessageIntoReply(msg, quoteBtn));
        actions.appendChild(quoteBtn);

        const copyBtn = document.createElement('button');
        copyBtn.type = 'button';
        copyBtn.className = 'msg-action-btn';
        copyBtn.textContent = 'Copy';
        copyBtn.setAttribute('aria-label', isUser ? 'Copy your message' : 'Copy reply');
        copyBtn.addEventListener('click', () => copyText(msg.content, copyBtn));
        actions.appendChild(copyBtn);

        article.appendChild(actions);
      }

      dom.chatTranscript.appendChild(article);
    });

    if (appState.sending) {
      const waiting = document.createElement('div');
      waiting.className = 'message assistant';

      const roleEl = document.createElement('div');
      roleEl.className = 'message-role';
      roleEl.textContent = appState.name || 'Permuse';

      const row = document.createElement('div');
      row.className = 'thinking-row';

      const dots = document.createElement('span');
      dots.className = 'thinking-dots';
      dots.setAttribute('aria-hidden', 'true');
      dots.appendChild(document.createElement('span'));
      dots.appendChild(document.createElement('span'));
      dots.appendChild(document.createElement('span'));

      const label = document.createElement('span');
      label.textContent = 'Waiting for reply...';

      row.appendChild(dots);
      row.appendChild(label);
      waiting.appendChild(roleEl);
      waiting.appendChild(row);
      dom.chatTranscript.appendChild(waiting);
    }
  }

  function scrollChatToBottom() {
    window.requestAnimationFrame(() => {
      dom.chatScroll.scrollTop = dom.chatScroll.scrollHeight;
    });
  }

  function renderImagesView() {
    dom.imageModelDefaultHint.textContent = appState.imageModel
      ? 'Default image model: ' + appState.imageModel
      : 'Leave blank to use your saved default image model.';

    dom.imageGenerateBtn.disabled = appState.generatingImage;
    dom.imageGenerateBtn.textContent = appState.generatingImage ? 'Generating...' : 'Generate print';
    dom.imageStopBtn.hidden = !appState.generatingImage;

    const current = appState.prints.find((p) => p.id === appState.currentPrintId) || appState.prints[0] || null;
    if (current) {
      const dataUrl = printDataUrl(current);
      dom.currentPrintCard.hidden = false;
      dom.currentPrintImg.src = dataUrl;
      dom.currentPrintImg.alt = current.prompt || 'Generated image print';
      dom.currentPrintPrompt.textContent = current.prompt;
      dom.currentPrintModel.textContent = current.model || appState.imageModel || 'default model';
      dom.currentPrintTime.textContent = formatTimestamp(current.at);
      dom.currentPrintDownload.href = dataUrl;
      dom.currentPrintDownload.download = 'permuse-print.' + extensionForMime(sanitizeMime(current.mime));
    } else {
      dom.currentPrintCard.hidden = true;
    }

    dom.galleryTitle.textContent = 'Local prints (' + appState.prints.length + ')';
    dom.clearGalleryBtn.hidden = appState.prints.length === 0;
    dom.galleryEmptyCard.hidden = appState.prints.length > 0;
    dom.imageGalleryGrid.hidden = appState.prints.length === 0;
    dom.imageGalleryGrid.textContent = '';

    appState.prints.forEach((print) => {
      const item = document.createElement('button');
      item.type = 'button';
      item.className = 'gallery-item';
      item.addEventListener('click', () => {
        appState.currentPrintId = print.id;
        renderImagesView();
        dom.currentPrintCard.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      });

      const img = document.createElement('img');
      img.src = printDataUrl(print);
      img.alt = print.prompt || 'Saved print';

      const caption = document.createElement('span');
      caption.className = 'gallery-item-caption';
      caption.textContent = print.prompt || 'Untitled print';

      item.appendChild(img);
      item.appendChild(caption);
      dom.imageGalleryGrid.appendChild(item);
    });
  }

  function renderExploreView() {
    dom.exploreLocationToggle.setAttribute('aria-checked', appState.autoLocation ? 'true' : 'false');
    dom.exploreWeatherDesc.textContent = appState.autoLocation
      ? 'Automatic location is on. Weather questions in chat use your device location with Open-Meteo.'
      : 'Automatic location is off. Enable it so weather questions in chat include your local Open-Meteo conditions.';

    dom.exploreFetchModelsBtn.disabled = appState.fetchingModels;
    dom.exploreFetchModelsBtn.textContent = appState.fetchingModels ? 'Loading...' : 'Refresh';

    dom.exploreModelsList.textContent = '';
    if (appState.models.length === 0) {
      dom.exploreModelsStatus.textContent = isProviderConfigured()
        ? 'Tap Refresh to load available models from ' + (appState.name || appState.base) + '.'
        : 'Configure a provider first to discover live models.';
    } else {
      dom.exploreModelsStatus.textContent = 'Tap any model below to set it as your active chat model.';
      appState.models.slice(0, 24).forEach((modelId) => {
        const chip = document.createElement('button');
        chip.type = 'button';
        chip.className = 'model-chip' + (modelId === appState.model ? ' active' : '');
        chip.textContent = modelId;
        chip.addEventListener('click', () => selectActiveChatModel(modelId));
        dom.exploreModelsList.appendChild(chip);
      });
    }

    if (dom.explorePromptGrid.childElementCount === 0) {
      EXPLORE_PROMPTS.forEach((item) => {
        const card = document.createElement('button');
        card.type = 'button';
        card.className = 'explore-card';
        card.addEventListener('click', () => startNewChatWithPrompt(item.prompt));

        const kicker = document.createElement('span');
        kicker.className = 'starter-kicker';
        kicker.textContent = item.kicker;

        const title = document.createElement('span');
        title.className = 'explore-card-title';
        title.textContent = item.title;

        const desc = document.createElement('span');
        desc.className = 'explore-card-desc';
        desc.textContent = item.desc;

        card.appendChild(kicker);
        card.appendChild(title);
        card.appendChild(desc);
        dom.explorePromptGrid.appendChild(card);
      });
    }
  }

  function renderLibrary() {
    const q = appState.libraryQuery.trim().toLowerCase();
    dom.librarySearchClear.hidden = !q;

    dom.libraryFilterBtns.forEach((btn) => {
      const active = btn.dataset.libFilter === appState.libraryFilter;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-selected', active ? 'true' : 'false');
    });

    const items = [];
    if (appState.libraryFilter === 'all' || appState.libraryFilter === 'chats') {
      appState.threads.forEach((thread) => {
        const lastMsg = thread.messages[thread.messages.length - 1];
        const snippet = lastMsg ? lastMsg.content : '';
        const haystack = (thread.title + ' ' + thread.messages.map((m) => m.content).join(' ')).toLowerCase();
        if (!q || haystack.includes(q)) {
          items.push({
            type: 'chat',
            at: Number(thread.at || 0),
            thread,
            snippet
          });
        }
      });
    }

    if (appState.libraryFilter === 'all' || appState.libraryFilter === 'prints') {
      appState.prints.forEach((print) => {
        const haystack = ((print.prompt || '') + ' ' + (print.model || '')).toLowerCase();
        if (!q || haystack.includes(q)) {
          items.push({
            type: 'print',
            at: Number(print.at || 0),
            print
          });
        }
      });
    }

    items.sort((a, b) => b.at - a.at);

    dom.libraryList.textContent = '';
    if (items.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'empty-card';

      const title = document.createElement('p');
      title.className = 'empty-title';
      title.textContent = q ? 'No matching entries' : 'Your library is ready';

      const body = document.createElement('p');
      body.className = 'empty-body';
      body.textContent = q
        ? 'Try a different keyword or switch filters.'
        : 'Saved conversations and generated image prints will be indexed here automatically.';

      empty.appendChild(title);
      empty.appendChild(body);
      dom.libraryList.appendChild(empty);
      return;
    }

    items.forEach((entry) => {
      const card = document.createElement('button');
      card.type = 'button';
      card.className = 'library-card';

      if (entry.type === 'print') {
        const thumb = document.createElement('img');
        thumb.className = 'library-thumb';
        thumb.src = printDataUrl(entry.print);
        thumb.alt = entry.print.prompt || 'Saved print';
        card.appendChild(thumb);
      }

      const body = document.createElement('div');
      body.className = 'library-card-body';

      const title = document.createElement('span');
      title.className = 'library-card-title';
      title.textContent = entry.type === 'chat' ? entry.thread.title : (entry.print.prompt || 'Generated print');

      const snippet = document.createElement('span');
      snippet.className = 'library-card-snippet';
      snippet.textContent = entry.type === 'chat'
        ? (entry.snippet || 'Empty thread')
        : ('Model: ' + (entry.print.model || 'default'));

      const meta = document.createElement('span');
      meta.className = 'library-card-meta';
      const kind = entry.type === 'chat'
        ? 'Chat · ' + entry.thread.messages.length + ' ' + (entry.thread.messages.length === 1 ? 'message' : 'messages')
        : 'Image print';
      const timeStr = formatTimestamp(entry.at);
      meta.textContent = [kind, timeStr].filter(Boolean).join(' · ');

      body.appendChild(title);
      body.appendChild(snippet);
      body.appendChild(meta);
      card.appendChild(body);

      card.addEventListener('click', () => {
        if (entry.type === 'chat') {
          appState.activeThreadId = entry.thread.id;
          setActiveView('chat');
          renderChatView();
          renderSidebar();
          scrollChatToBottom();
        } else {
          appState.currentPrintId = entry.print.id;
          setActiveView('images');
          renderImagesView();
        }
      });

      dom.libraryList.appendChild(card);
    });
  }

  function renderProviderView() {
    dom.providerKeyBadge.textContent = appState.hasKey ? 'Key saved' : 'Not saved';
    dom.providerKeyBadge.classList.toggle('saved', appState.hasKey);
    dom.providerClearKeyBtn.hidden = !appState.hasKey;
    dom.providerLocationToggle.setAttribute('aria-checked', appState.autoLocation ? 'true' : 'false');

    dom.providerFetchModelsBtn.disabled = appState.fetchingModels;
    dom.providerFetchModelsBtn.textContent = appState.fetchingModels ? 'Fetching...' : 'Fetch models';
    dom.imageFetchModelsBtn.disabled = appState.fetchingModels;

    dom.providerModelsDatalist.textContent = '';
    dom.providerModelsChips.textContent = '';

    if (appState.models.length > 0) {
      dom.providerModelsChips.hidden = false;
      appState.models.forEach((modelId) => {
        const opt = document.createElement('option');
        opt.value = modelId;
        dom.providerModelsDatalist.appendChild(opt);
      });
      appState.models.slice(0, 16).forEach((modelId) => {
        const chip = document.createElement('button');
        chip.type = 'button';
        chip.className = 'model-chip' + (modelId === dom.providerModelInput.value.trim() ? ' active' : '');
        chip.textContent = modelId;
        chip.addEventListener('click', () => {
          dom.providerModelInput.value = modelId;
          renderProviderView();
          showToast('Selected chat model: ' + modelId, false);
        });
        dom.providerModelsChips.appendChild(chip);
      });
    } else {
      dom.providerModelsChips.hidden = true;
    }
  }

  /* Actions */
  async function copyText(content, btn) {
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(content);
      } else {
        const temp = document.createElement('textarea');
        temp.value = content;
        temp.setAttribute('readonly', '');
        temp.style.position = 'fixed';
        temp.style.opacity = '0';
        document.body.appendChild(temp);
        temp.select();
        document.execCommand('copy');
        document.body.removeChild(temp);
      }
      const prev = btn.textContent;
      btn.textContent = 'Copied';
      window.setTimeout(() => {
        btn.textContent = prev;
      }, 1500);
    } catch (_) {
      showToast('Unable to copy text', true);
    }
  }

  function startNewChat() {
    appState.activeThreadId = '';
    appState.pendingUserMessage = null;
    setDrawerOpen(false);
    setActiveView('chat');
    renderChatView();
    renderSidebar();
    dom.chatInput.focus();
  }

  function startNewChatWithPrompt(promptText) {
    appState.activeThreadId = '';
    setDrawerOpen(false);
    setActiveView('chat');
    renderChatView();
    renderSidebar();
    sendChatMessage(promptText);
  }

  async function sendChatMessage(rawText) {
    const text = (rawText || '').trim();
    if (!text || appState.sending) return;

    if (!isProviderConfigured()) {
      showToast('Configure an HTTPS provider first.', true);
      setActiveView('providers');
      dom.providerBaseInput.focus();
      return;
    }

    appState.sending = true;
    appState.pendingUserMessage = text;
    dom.chatInput.value = '';
    autoResizeTextarea(dom.chatInput);
    renderChatView();
    scrollChatToBottom();

    try {
      const result = await invokeNative('send', {
        threadId: appState.activeThreadId || '',
        text
      });
      if (result && typeof result.threadId === 'string' && result.threadId) {
        appState.activeThreadId = result.threadId;
      }
      appState.pendingUserMessage = null;
      appState.sending = false;
      await refreshState({ preserveProviderInputs: true });
      scrollChatToBottom();
    } catch (err) {
      appState.sending = false;
      appState.pendingUserMessage = null;
      dom.chatInput.value = text;
      autoResizeTextarea(dom.chatInput);
      renderChatView();
      showToast(err.message || 'Message failed to send', true);
    }
  }

  async function handleCancelActiveRequest() {
    try {
      await invokeNative('cancel', {});
      showToast('Stopped request', false);
    } catch (err) {
      showToast(err.message || 'Could not cancel request', true);
    } finally {
      appState.sending = false;
      appState.pendingUserMessage = null;
      appState.generatingImage = false;
      renderChatView();
      renderImagesView();
    }
  }

  async function handleDeleteThreadClick(threadId) {
    if (appState.armedDeleteId !== threadId) {
      clearArmedDelete();
      appState.armedDeleteId = threadId;
      renderSidebar();
      appState.armedDeleteTimer = window.setTimeout(() => {
        appState.armedDeleteId = '';
        renderSidebar();
      }, 3200);
      return;
    }

    clearArmedDelete();
    try {
      const fresh = await invokeNative('deleteThread', { id: threadId });
      if (appState.activeThreadId === threadId) {
        appState.activeThreadId = '';
      }
      applyNativeState(fresh, { preserveProviderInputs: true });
      showToast('Conversation deleted', false);
    } catch (err) {
      showToast(err.message || 'Failed to delete conversation', true);
    }
  }

  async function handleSaveProvider(event) {
    event.preventDefault();
    const name = dom.providerNameInput.value.trim();
    const base = dom.providerBaseInput.value.trim();
    const model = dom.providerModelInput.value.trim();
    const imageModel = dom.providerImageModelInput.value.trim();
    const typedKey = dom.providerKeyInput.value.trim();

    if (!base) {
      showToast('Enter an HTTPS base URL.', true);
      dom.providerBaseInput.focus();
      return;
    }
    if (!base.toLowerCase().startsWith('https://')) {
      showToast('Provider Base URL must start with https://', true);
      dom.providerBaseInput.focus();
      return;
    }

    const args = { name, base, model, imageModel };
    if (typedKey.length > 0) {
      args.key = typedKey;
    }

    dom.providerSaveBtn.disabled = true;
    try {
      const fresh = await invokeNative('saveProvider', args);
      applyNativeState(fresh);
      showToast('Provider settings saved', false);
    } catch (err) {
      showToast(err.message || 'Failed to save provider', true);
    } finally {
      dom.providerSaveBtn.disabled = false;
    }
  }

  async function handleClearSavedKey() {
    const args = {
      name: dom.providerNameInput.value.trim() || appState.name,
      base: dom.providerBaseInput.value.trim() || appState.base,
      model: dom.providerModelInput.value.trim() || appState.model,
      imageModel: dom.providerImageModelInput.value.trim() || appState.imageModel,
      key: ''
    };
    try {
      const fresh = await invokeNative('saveProvider', args);
      applyNativeState(fresh);
      showToast('Saved API key cleared', false);
    } catch (err) {
      showToast(err.message || 'Could not clear API key', true);
    }
  }

  async function selectActiveChatModel(modelId) {
    if (!isProviderConfigured()) {
      showToast('Configure an HTTPS provider first.', true);
      return;
    }
    try {
      const fresh = await invokeNative('saveProvider', {
        name: appState.name,
        base: appState.base,
        model: modelId,
        imageModel: appState.imageModel
      });
      applyNativeState(fresh);
      showToast('Active chat model set to ' + modelId, false);
    } catch (err) {
      showToast(err.message || 'Could not update model', true);
    }
  }

  async function handleFetchModels() {
    if (appState.fetchingModels) return;
    if (!isProviderConfigured()) {
      showToast('Save an HTTPS provider first to fetch models.', true);
      setActiveView('providers');
      return;
    }

    appState.fetchingModels = true;
    renderProviderView();
    renderExploreView();

    try {
      const list = await invokeNative('models', {});
      appState.models = Array.isArray(list)
        ? list.filter((m) => typeof m === 'string' && m.trim().length > 0)
        : [];
      if (appState.models.length === 0) {
        showToast('Provider returned no models.', false);
      } else {
        showToast('Loaded ' + appState.models.length + ' models', false);
      }
    } catch (err) {
      showToast(err.message || 'Failed to fetch models', true);
    } finally {
      appState.fetchingModels = false;
      renderProviderView();
      renderExploreView();
    }
  }

  async function handleToggleLocation() {
    const next = !appState.autoLocation;
    try {
      const fresh = await invokeNative('setLocation', { enabled: next });
      applyNativeState(fresh, { preserveProviderInputs: true });
      showToast(appState.autoLocation ? 'Automatic local weather enabled' : 'Automatic local weather disabled', false);
    } catch (err) {
      showToast(err.message || 'Could not update location setting', true);
    }
  }

  async function handleGenerateImage(event) {
    event.preventDefault();
    if (appState.generatingImage) return;

    const prompt = dom.imagePromptInput.value.trim();
    const model = dom.imageModelInput.value.trim() || appState.imageModel || '';

    if (!prompt) {
      showToast('Enter a prompt to generate a print.', true);
      dom.imagePromptInput.focus();
      return;
    }
    if (!isProviderConfigured()) {
      showToast('Configure an HTTPS provider first.', true);
      setActiveView('providers');
      return;
    }

    appState.generatingImage = true;
    renderImagesView();

    try {
      const res = await invokeNative('image', { prompt, model });
      if (!res || typeof res.base64 !== 'string' || !res.base64.trim()) {
        throw new Error('Provider returned an empty image.');
      }
      const newPrint = {
        id: 'print-' + Date.now() + '-' + Math.random().toString(36).slice(2, 7),
        prompt,
        model: model || appState.imageModel || '',
        mime: sanitizeMime(res.mime),
        base64: res.base64.trim(),
        at: Date.now()
      };
      appState.prints.unshift(newPrint);
      appState.currentPrintId = newPrint.id;
      persistPrints();
      showToast('Image print ready', false);
    } catch (err) {
      showToast(err.message || 'Image generation failed', true);
    } finally {
      appState.generatingImage = false;
      renderImagesView();
      renderLibrary();
    }
  }

  /* Event Bindings */
  function bindEvents() {
    dom.menuToggleBtn.addEventListener('click', () => setDrawerOpen(!appState.drawerOpen));
    dom.drawerCloseBtn.addEventListener('click', () => setDrawerOpen(false));
    dom.drawerBackdrop.addEventListener('click', () => setDrawerOpen(false));
    dom.topNewChatBtn.addEventListener('click', startNewChat);
    dom.drawerNewChatBtn.addEventListener('click', startNewChat);

    dom.routePillBtn.addEventListener('click', () => setActiveView('providers'));
    dom.chatOpenProvidersBtn.addEventListener('click', () => setActiveView('providers'));
    dom.drawerProvidersBtn.addEventListener('click', () => {
      setDrawerOpen(false);
      setActiveView('providers');
    });

    dom.navButtons.forEach((btn) => {
      btn.addEventListener('click', () => setActiveView(btn.dataset.nav));
    });

    dom.readingSizeButtons.forEach((btn) => {
      btn.addEventListener('click', () => {
        applyReadingSize(btn.dataset.readingSize, { persist: true, announce: true });
      });
    });

    dom.readingSizeGroups.forEach((group) => {
      const groupBtns = Array.from(group.querySelectorAll('[data-reading-size]'));
      if (groupBtns.length === 0) return;
      group.addEventListener('keydown', (e) => {
        const currentIdx = groupBtns.indexOf(document.activeElement);
        if (currentIdx === -1) return;
        let nextIdx = currentIdx;
        if (e.key === 'ArrowRight' || e.key === 'ArrowDown') {
          nextIdx = (currentIdx + 1) % groupBtns.length;
        } else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') {
          nextIdx = (currentIdx - 1 + groupBtns.length) % groupBtns.length;
        } else if (e.key === 'Home') {
          nextIdx = 0;
        } else if (e.key === 'End') {
          nextIdx = groupBtns.length - 1;
        } else {
          return;
        }
        e.preventDefault();
        const target = groupBtns[nextIdx];
        applyReadingSize(target.dataset.readingSize, { persist: true, announce: true });
        target.focus();
      });
    });

    dom.sidebarSearchInput.addEventListener('input', () => {
      appState.sidebarQuery = dom.sidebarSearchInput.value;
      renderSidebar();
    });
    dom.sidebarSearchClear.addEventListener('click', () => {
      appState.sidebarQuery = '';
      dom.sidebarSearchInput.value = '';
      renderSidebar();
      dom.sidebarSearchInput.focus();
    });

    dom.chatStarterGrid.addEventListener('click', (e) => {
      const card = e.target.closest('[data-prompt]');
      if (!card) return;
      sendChatMessage(card.getAttribute('data-prompt') || '');
    });

    dom.chatInput.addEventListener('input', () => {
      autoResizeTextarea(dom.chatInput);
      dom.chatSendBtn.disabled = appState.sending || !dom.chatInput.value.trim();
    });
    dom.chatInput.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && !e.shiftKey) {
        e.preventDefault();
        if (!appState.sending && dom.chatInput.value.trim()) {
          sendChatMessage(dom.chatInput.value);
        }
      }
    });
    dom.chatComposerForm.addEventListener('submit', (e) => {
      e.preventDefault();
      sendChatMessage(dom.chatInput.value);
    });
    dom.chatStopBtn.addEventListener('click', handleCancelActiveRequest);
    dom.weatherQuickBtn.addEventListener('click', () => {
      sendChatMessage('What is the current local weather and forecast for today?');
    });

    dom.imageForm.addEventListener('submit', handleGenerateImage);
    dom.imageStopBtn.addEventListener('click', handleCancelActiveRequest);
    dom.imageFetchModelsBtn.addEventListener('click', handleFetchModels);
    dom.currentPrintReuseBtn.addEventListener('click', () => {
      const current = appState.prints.find((p) => p.id === appState.currentPrintId) || appState.prints[0];
      if (!current) return;
      dom.imagePromptInput.value = current.prompt;
      if (current.model) dom.imageModelInput.value = current.model;
      dom.imagePromptInput.focus();
    });
    dom.clearGalleryBtn.addEventListener('click', () => {
      appState.prints = [];
      appState.currentPrintId = '';
      persistPrints();
      renderImagesView();
      renderLibrary();
      showToast('Local prints cleared', false);
    });

    dom.exploreLocationToggle.addEventListener('click', handleToggleLocation);
    dom.providerLocationToggle.addEventListener('click', handleToggleLocation);
    dom.exploreCheckWeatherBtn.addEventListener('click', () => {
      startNewChatWithPrompt('What is the current local weather and forecast for today?');
    });
    dom.exploreForecastBtn.addEventListener('click', () => {
      startNewChatWithPrompt('Give me the local weather outlook for the next few days and the weekend.');
    });
    dom.exploreFetchModelsBtn.addEventListener('click', handleFetchModels);

    dom.librarySearchInput.addEventListener('input', () => {
      appState.libraryQuery = dom.librarySearchInput.value;
      renderLibrary();
    });
    dom.librarySearchClear.addEventListener('click', () => {
      appState.libraryQuery = '';
      dom.librarySearchInput.value = '';
      renderLibrary();
      dom.librarySearchInput.focus();
    });
    dom.libraryFilterBtns.forEach((btn) => {
      btn.addEventListener('click', () => {
        appState.libraryFilter = btn.dataset.libFilter || 'all';
        renderLibrary();
      });
    });

    dom.providerForm.addEventListener('submit', handleSaveProvider);
    dom.providerFetchModelsBtn.addEventListener('click', handleFetchModels);
    dom.providerClearKeyBtn.addEventListener('click', handleClearSavedKey);
    dom.toggleKeyVisibilityBtn.addEventListener('click', () => {
      const showing = dom.providerKeyInput.type === 'text';
      dom.providerKeyInput.type = showing ? 'password' : 'text';
      dom.toggleKeyVisibilityBtn.setAttribute('aria-pressed', showing ? 'false' : 'true');
      dom.toggleKeyVisibilityBtn.setAttribute('aria-label', showing ? 'Show API key' : 'Hide API key');
    });

    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && appState.drawerOpen) {
        setDrawerOpen(false);
      }
    });
  }

  /* Bootstrap */
  async function init() {
    applyReadingSize(loadReadingSize());
    setupVisualViewportFallback();
    appState.prints = loadStoredPrints();
    if (appState.prints.length > 0) {
      appState.currentPrintId = appState.prints[0].id;
    }
    bindEvents();
    renderAll();

    if (!bridgeAvailable()) {
      showToast('Waiting for Android native host bridge.', true);
      return;
    }

    try {
      await refreshState();
    } catch (err) {
      showToast(err.message || 'Failed to load state from device', true);
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
