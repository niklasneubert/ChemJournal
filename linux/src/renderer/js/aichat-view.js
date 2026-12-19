// KI-Chat-Oberfläche für Linux (1:1-Parität zu macOS 1.6.2):
// - Mehrere benannte Gespräche für alle Agenten (Antigravity, Claude Code, Codex)
// - Ordner-Freigaben + individueller Opt-in-Schalter für Shell/Python pro Agent + aktive Warn-Pill
// - Shift+Enter Zeilenumbruch (auto-growing ohne Springen/Scroll-Jump)
// - Sichere Inline-Darstellung lokaler Bilder/Plots + Klick zum Öffnen
// - Überlaufsichere Blasen & MathJax-Formeln
import { html, CJ, api, t, useState, useEffect, useRef, uuid } from './lib.js';
import { Icon } from './icons.js';
import { ask, Sheet } from './ui.js';

const ORIGINAL_ID = '72473B04-F674-4D7B-AAE6-634C588CBF13';

function extractMediaTargets(text) {
  const targets = new Set();
  const s = String(text || '');
  for (const m of s.matchAll(/!\[[^\]]*\]\((?:<([^>\n]+)>|([^)\n]+))\)/g)) {
    const tgt = (m[1] || m[2] || '').trim();
    if (tgt) targets.add(tgt);
  }
  for (const m of s.matchAll(/\[[^\]]+\]\((file:\/\/[^)\s]+)\)/g)) {
    if (m[1]) targets.add(m[1]);
  }
  return Array.from(targets);
}

export function AIChatTab({ agentId = 'antigravity', aiSettings, onUpdateAISettings }) {
  const [agents, setAgents] = useState([]);
  const [index, setIndex] = useState({ ids: [ORIGINAL_ID], names: {}, selected: ORIGINAL_ID });
  const [chat, setChat] = useState({ session: null, digest: null, messages: [], draft: '' });
  const [isRunning, setIsRunning] = useState(false);
  const [mediaMap, setMediaMap] = useState({});
  const [showSources, setShowSources] = useState(false);
  const [activeSourceCount, setActiveSourceCount] = useState(0);
  const scrollRef = useRef(null);
  const composerRef = useRef(null);
  const chatRef = useRef(chat);
  chatRef.current = chat;
  const indexRef = useRef(index);
  indexRef.current = index;
  const caps = (aiSettings.aiCapabilities && aiSettings.aiCapabilities[agentId]) || {
    sharedFiles: true,
    labTools: true,
    allowShell: agentId === 'antigravity' ? aiSettings.allowShellForSharedFiles === true : false,
    inlineImages: true,
  };
  const allowShell = caps.sharedFiles && caps.allowShell === true;
  const setCap = (name, val) => onUpdateAISettings({ aiCapabilities: { [agentId]: { [name]: val } } });
  const agentInfo = agents.find(a => a.id === agentId) || { id: agentId, title: agentId === 'claudeCode' ? 'Claude Code' : agentId === 'codex' ? 'Codex' : 'Antigravity', installed: false };

  useEffect(() => {
    api.aiListAgents().then(setAgents);
    api.aiListSources(agentId).then(list => setActiveSourceCount((list || []).filter(x => x.isEnabled).length));
    api.aiListConversations(agentId).then(idx => {
      setIndex(idx);
      return api.aiLoadChat(agentId, idx.selected);
    }).then(c => setChat(c));
  }, [agentId]);

  // Lokale Bilder asynchron über sicheren Main-Process auflösen
  useEffect(() => {
    if (!caps.inlineImages) return;
    const targets = new Set();
    for (const m of chat.messages) {
      if (m.role !== 'user') extractMediaTargets(m.text).forEach(x => targets.add(x));
    }
    const missing = Array.from(targets).filter(x => !(x in mediaMap));
    if (!missing.length) return;
    let alive = true;
    Promise.all(missing.map(tgt => api.aiResolveImage(agentId, tgt).then(res => [tgt, res]))).then(pairs => {
      if (!alive) return;
      setMediaMap(prev => {
        const next = { ...prev };
        for (const [k, v] of pairs) next[k] = v || null;
        return next;
      });
    });
    return () => { alive = false; };
  }, [chat.messages, agentId, caps.inlineImages]);

  // Streaming-Events
  useEffect(() => {
    const off = api.on('aichat:event', ev => {
      if (ev.conversationId !== indexRef.current.selected) return;
      if (ev.type === 'delta') {
        setChat(c => {
          const msgs = c.messages.slice();
          const last = msgs[msgs.length - 1];
          if (last && last.role === 'assistant' && last.isStreaming) {
            msgs[msgs.length - 1] = { ...last, text: last.text + ev.text };
          }
          return { ...c, messages: msgs };
        });
      } else if (ev.type === 'reset') {
        setChat(c => {
          const msgs = c.messages.slice();
          const last = msgs[msgs.length - 1];
          if (last && last.role === 'assistant' && last.isStreaming) msgs[msgs.length - 1] = { ...last, text: '' };
          return { ...c, messages: msgs };
        });
      } else if (ev.type === 'notice') {
        setChat(c => {
          const msgs = c.messages.slice();
          const idx = msgs.findIndex(m => m.role === 'assistant' && m.isStreaming);
          const item = { id: uuid(), role: 'notice', text: ev.text, isStreaming: false };
          if (idx >= 0) msgs.splice(idx, 0, item); else msgs.push(item);
          return { ...c, messages: msgs };
        });
      } else if (ev.type === 'error') {
        setIsRunning(false);
        setChat(c => {
          const msgs = c.messages.filter(m => !(m.role === 'assistant' && m.isStreaming && !m.text));
          msgs.push({ id: uuid(), role: 'notice', text: ev.text, isStreaming: false });
          const next = { ...c, messages: msgs };
          api.aiSaveChat(agentId, indexRef.current.selected, next);
          return next;
        });
      } else if (ev.type === 'done') {
        setIsRunning(false);
        setChat(c => {
          const msgs = c.messages.slice();
          const last = msgs[msgs.length - 1];
          if (last && last.role === 'assistant' && last.isStreaming) {
            msgs[msgs.length - 1] = { ...last, text: ev.text || last.text, isStreaming: false };
          }
          const next = { ...c, session: ev.session || c.session, digest: ev.digest || c.digest, messages: msgs };
          api.aiSaveChat(agentId, indexRef.current.selected, next);
          return next;
        });
      }
    });
    return off;
  }, [agentId]);

  // MathJax nach Abschluss einer Antwort
  useEffect(() => {
    if (!isRunning && scrollRef.current && window.MathJax?.typesetPromise) {
      window.MathJax.typesetPromise([scrollRef.current]).catch(() => {});
    }
    if (scrollRef.current) {
      const el = scrollRef.current;
      if (el.scrollHeight - el.scrollTop - el.clientHeight < 120) el.scrollTop = el.scrollHeight;
    }
  }, [chat.messages, isRunning]);

  // Höhe des Eingabefelds seiteneffektfrei anpassen (max 10 Zeilen)
  useEffect(() => {
    const ta = composerRef.current;
    if (!ta) return;
    const prevTop = ta.scrollTop;
    ta.style.height = 'auto';
    const nextH = Math.min(200, Math.max(30, ta.scrollHeight));
    ta.style.height = `${nextH}px`;
    ta.style.overflowY = ta.scrollHeight > 200 ? 'auto' : 'hidden';
    if (ta.scrollHeight <= 200) ta.scrollTop = 0;
    else ta.scrollTop = prevTop;
  }, [chat.draft]);

  const selectConversation = async id => {
    await api.aiSaveChat(agentId, index.selected, chatRef.current);
    const next = { ...index, selected: id };
    setIndex(next);
    await api.aiSaveConversations(agentId, next);
    setChat(await api.aiLoadChat(agentId, id));
    setIsRunning(false);
  };

  const addConversation = async () => {
    await api.aiSaveChat(agentId, index.selected, chatRef.current);
    const id = uuid();
    const next = { ...index, ids: [id, ...index.ids], selected: id };
    setIndex(next);
    await api.aiSaveConversations(agentId, next);
    setChat({ session: null, digest: null, messages: [], draft: '' });
    setIsRunning(false);
  };

  const renameConversation = async id => {
    const cur = index.names?.[id] || '';
    const answer = window.prompt(t('Gespräch umbenennen'), cur);
    if (!answer || !answer.trim()) return;
    const next = { ...index, names: { ...(index.names || {}), [id]: answer.trim() } };
    setIndex(next);
    await api.aiSaveConversations(agentId, next);
  };

  const send = async () => {
    const q = chat.draft.trim();
    if (!q || isRunning) return;
    const userMsg = { id: uuid(), role: 'user', text: q, isStreaming: false };
    const replyMsg = { id: uuid(), role: 'assistant', text: '', isStreaming: true };
    const next = { ...chat, draft: '', messages: [...chat.messages, userMsg, replyMsg] };
    setChat(next);
    setIsRunning(true);
    await api.aiSaveChat(agentId, index.selected, next);
    await api.aiSendTurn({ agentId, conversationId: index.selected, question: q });
  };

  const stop = () => {
    api.aiStopTurn(index.selected);
    setIsRunning(false);
  };

  const onComposerKeyDown = e => {
    const action = CJ.ChatMarkdown.resolveComposerKey({
      key: e.key,
      shiftKey: e.shiftKey,
      altKey: e.altKey,
      ctrlKey: e.ctrlKey,
      metaKey: e.metaKey,
      isComposing: e.nativeEvent?.isComposing || e.isComposing,
    });
    if (action === 'send') {
      e.preventDefault();
      send();
    } else if (action === 'newline') {
      // Standard-Verhalten der Textarea fügt `\n` sauber an Cursor/Markierung ein
      return;
    }
  };

  const onBubbleClick = e => {
    const target = e.target.closest('img.chat-image[data-path], a.local-file[data-path]');
    if (!target) return;
    e.preventDefault();
    api.aiOpenImage(agentId, target.dataset.path);
  };

  return html`<div class="ai-chat-shell">
    <aside class="ai-sidebar">
      <div class="ai-sidebar-title"><${Icon} name="folder" /> ChemJournal-Laborjournal</div>
      <button class="btn ai-new-btn" onClick=${addConversation}><${Icon} name="square.and.pencil" /> ${t('Neues Gespräch')}</button>
      <div class="ai-conv-list">
        ${index.ids.map(id => {
          const label = index.names?.[id] || (id === index.selected ? chat.messages.find(m => m.role === 'user')?.text : null) || t('Neues Gespräch');
          return html`<div key=${id} class=${'ai-conv-row' + (id === index.selected ? ' active' : '')}
            onClick=${() => selectConversation(id)} onDoubleClick=${() => renameConversation(id)} title=${label}>
            <${Icon} name="bubble.left" /><span>${label}</span>
          </div>`;
        })}
      </div>
      <div class="ai-sidebar-footer">
        <button class="link-button" disabled=${!caps.sharedFiles} onClick=${() => setShowSources(true)}>
          <${Icon} name="folder.badge.gearshape" /> ${activeSourceCount > 0 ? t('Freigaben ({0}) …', activeSourceCount) : t('Freigaben bearbeiten …')}
        </button>
        <label class="ai-shell-toggle" title=${t('Erlaubt run_command, Shell und Python nur zum Auflisten freigegebener Ordner, Entpacken in Temp/Scratch und Auslesen/Plotten (inkl. Bruker fid/1r). Originaldateien bleiben unverändert.')}>
          <input type="checkbox" disabled=${!caps.sharedFiles} checked=${caps.allowShell === true}
            onChange=${e => setCap('allowShell', e.target.checked)} />
          <span>${t('Shell / Python für Auswertung freigegebener Dateien erlauben')}</span>
        </label>
      </div>
    </aside>
    <div class="ai-main">
      <div class="ai-transcript" ref=${scrollRef} onClick=${onBubbleClick}>
        <div class="ai-chat-inner">
          ${chat.messages.length === 0 && html`<div class="ai-empty">
            <div class="ai-empty-icon"><${Icon} name="sparkles" /></div>
            <h2>${agentInfo.title}</h2>
            <p class="secondary">${agentInfo.installed
              ? t('Dein Gespräch wird auf diesem Rechner gespeichert. Beim nächsten Öffnen kannst du hier weiterfragen.')
              : t('{0} wurde auf diesem Rechner nicht gefunden.', agentInfo.title)}</p>
          </div>`}
          ${chat.messages.map(m => {
            if (m.role === 'user') {
              return html`<div key=${m.id} class="ai-msg user"><div class="ai-bubble">${m.text}</div></div>`;
            }
            const rendered = CJ.ChatMarkdown.render(m.text, tgt => (caps.inlineImages ? (mediaMap[tgt] || null) : null));
            return html`<div key=${m.id} class=${'ai-msg ' + m.role}>
              <div class="ai-bubble" dangerouslySetInnerHTML=${{ __html: rendered || (m.isStreaming ? '<span class="ai-dots"><i></i><i></i><i></i></span>' : '') }}></div>
            </div>`;
          })}
        </div>
      </div>
      <div class="ai-footer">
        <div class="ai-context-row">
          <span class="caption secondary">${t('Journaltexte werden für diesen Chat mit {0} geteilt.', agentInfo.title)}</span>
          ${allowShell && html`<span class="ai-shell-pill">
            <${Icon} name="terminal" /> ${t('Shell / Python aktiv')}
            <button type="button" title=${t('Shell-/Python-Freigabe deaktivieren')}
              onClick=${() => setCap('allowShell', false)}><${Icon} name="xmark.circle.fill" /></button>
          </span>`}
        </div>
        <div class="ai-composer">
          <textarea ref=${composerRef} rows="1" class="ai-input" placeholder=${t('Frage an {0} …', agentInfo.title)}
            value=${chat.draft} onKeyDown=${onComposerKeyDown}
            onInput=${e => setChat(c => ({ ...c, draft: e.target.value }))}></textarea>
          ${isRunning
            ? html`<button class="icon-button" title=${t('Antwort abbrechen')} onClick=${stop}><${Icon} name="stop.circle.fill" /></button>`
            : html`<button class="icon-button blue" disabled=${!chat.draft.trim()} title=${t('Senden (↩) – neue Zeile mit ⇧↩ oder ⌥↩')} onClick=${send}><${Icon} name="arrow.up.circle.fill" /></button>`}
        </div>
      </div>
    </div>
    ${showSources && html`<${SharedSourcesModal} agentId=${agentId} agentTitle=${agentInfo.title} onClose=${() => setShowSources(false)} onCount=${setActiveSourceCount} />`}
  </div>`;
}

function SharedSourcesModal({ agentId, agentTitle, onClose, onCount }) {
  const [entries, setEntries] = useState([]);
  const [zoteroMeta, setZoteroMeta] = useState({});
  const [defaultZotero, setDefaultZotero] = useState({ directory: '', valid: false });
  const [errorMsg, setErrorMsg] = useState('');

  const loadZoteroMeta = async list => {
    const zEntries = (list || []).filter(e => e.kind === 'zotero' && e.exists);
    if (!zEntries.length) return;
    const pairs = await Promise.all(zEntries.map(async e => [e.expandedPath, await api.zoteroInspect(e.expandedPath)]));
    setZoteroMeta(prev => {
      const next = { ...prev };
      for (const [k, v] of pairs) if (v && v.ok) next[k] = v;
      return next;
    });
  };

  useEffect(() => {
    api.zoteroDefaultInfo().then(info => { if (info) setDefaultZotero(info); });
    api.aiListSources(agentId).then(list => {
      const arr = list || [];
      setEntries(arr);
      onCount(arr.filter(x => x.isEnabled).length);
      loadZoteroMeta(arr);
    });
  }, [agentId]);

  const persist = async next => {
    const saved = await api.aiSaveSources(agentId, next);
    const arr = saved || [];
    setEntries(arr);
    setErrorMsg('');
    onCount(arr.filter(x => x.isEnabled).length);
    loadZoteroMeta(arr);
  };
  const keyOf = e => (e.kind === 'zotero' ? `zotero:${e.expandedPath}` : `path:${e.expandedPath}`);
  const toggle = k => persist(entries.map(e => (keyOf(e) === k ? { ...e, isEnabled: !e.isEnabled } : e)));
  const setCollection = (k, colKey) => persist(entries.map(e => (keyOf(e) === k ? { ...e, collectionKey: colKey || null } : e)));
  const remove = k => persist(entries.filter(e => keyOf(e) !== k));
  const add = async dirs => {
    const picked = await api.aiPickSources(dirs);
    if (!picked || !picked.length) return;
    const next = entries.slice();
    for (const p of picked) {
      const existing = next.find(e => e.kind !== 'zotero' && e.expandedPath === p);
      if (existing) existing.isEnabled = true;
      else next.push({ path: p, expandedPath: p, kind: 'folderOrFile', isEnabled: true });
    }
    await persist(next);
  };
  const addZotero = async dirInfo => {
    if (!dirInfo) return;
    if (!dirInfo.valid) { setErrorMsg(t('Im gewählten Ordner wurde keine zotero.sqlite gefunden.')); return; }
    const next = entries.slice();
    const existing = next.find(e => e.kind === 'zotero' && e.expandedPath === dirInfo.directory);
    if (existing) existing.isEnabled = true;
    else next.push({ path: dirInfo.directory, expandedPath: dirInfo.directory, kind: 'zotero', isEnabled: true, collectionKey: null });
    await persist(next);
  };
  const activeCount = entries.filter(e => e.isEnabled).length;

  return html`<${Sheet} onClose=${onClose} width=${540}>
    <div style="display:flex;align-items:baseline;gap:8px;margin-bottom:4px">
      <div style="flex:1">
        <div class="title2" style="font-weight:700;font-size:17px">${t('Freigaben verwalten')}</div>
        <div class="caption secondary">${t('Ordner, Dateien und Zotero-Bibliotheken für {0}. Per Schalter zulassen oder entziehen.', agentTitle)}</div>
      </div>
      <span class=${'ai-src-pill' + (activeCount > 0 ? ' active' : '')}>${t('{0} aktiv', activeCount)}</span>
    </div>
    <div class="ai-src-list">
      ${entries.length === 0 && html`<div class="ai-src-empty secondary">
        <div>${t('Noch keine Ordner, Dateien oder Zotero-Bibliotheken freigegeben.')}</div>
        <div class="caption">${t('Wähle unten eine Quelle aus – keine Pfadangabe nötig.')}</div>
      </div>`}
      ${entries.map(e => {
        const k = keyOf(e);
        const zm = e.kind === 'zotero' ? zoteroMeta[e.expandedPath] : null;
        return html`<div key=${k} class=${'ai-src-row' + (e.isEnabled ? '' : ' disabled')}>
          <input type="checkbox" checked=${e.isEnabled} title=${e.isEnabled ? t('Zugriff erlaubt – klicken zum Entziehen') : t('Zugriff entzogen – klicken zum Zulassen')} onChange=${() => toggle(k)} />
          <span class=${'ai-src-icon' + (!e.exists ? ' missing' : '')}><${Icon} name=${e.kind === 'zotero' ? 'books.vertical' : (e.isDirectory ? 'folder' : 'doc.text')} /></span>
          <div class="ai-src-info">
            <div class="ai-src-name">
              <span>${e.name}</span>
              ${!e.exists ? html`<span class="ai-src-tag missing">${t('fehlt')}</span>` : (!e.isEnabled ? html`<span class="ai-src-tag">${t('entzogen')}</span>` : null)}
            </div>
            <div class="caption2 secondary ai-src-path">${zm && zm.stats ? `${e.shortPath} · ${zm.stats.publications} Einträge · ${zm.stats.pdfs} PDFs` : e.shortPath}</div>
            ${zm && zm.collections && zm.collections.length > 0 && html`<select class="field" style="margin-top:4px;font-size:11.5px;padding:2px 6px;max-width:290px"
              value=${e.collectionKey || ''} onChange=${ev => setCollection(k, ev.target.value)}>
              <option value="">${t('Alle Sammlungen')}</option>
              ${zm.collections.map(c => html`<option key=${c.key} value=${c.key}>${c.displayPath} (${c.itemCount})</option>`)}
            </select>`}
          </div>
          <button type="button" class="icon-button" disabled=${!e.exists} title=${t('Im Dateimanager zeigen')} onClick=${() => api.showItem(e.expandedPath)}><${Icon} name="magnifyingglass" /></button>
          <button type="button" class="icon-button" title=${t('Aus Liste entfernen')} onClick=${() => remove(k)}><${Icon} name="trash" /></button>
        </div>`;
      })}
    </div>
    ${errorMsg && html`<div class="caption" style="color:#ff453a;margin-bottom:6px">${errorMsg}</div>`}
    <div class="modal-actions" style="align-items:center;flex-wrap:wrap">
      <button class="btn" onClick=${() => add(true)}><${Icon} name="folder.badge.plus" /> ${t('Ordner …')}</button>
      <button class="btn" onClick=${() => add(false)}><${Icon} name="doc.badge.plus" /> ${t('Datei …')}</button>
      <button class="btn" title=${defaultZotero.valid ? t('Standard-Zotero-Bibliothek (~/Zotero) verknüpfen') : t('Zotero-Datenordner wählen')}
        onClick=${async () => {
          if (defaultZotero.valid && !entries.some(e => e.kind === 'zotero' && e.expandedPath === defaultZotero.directory)) {
            await addZotero(defaultZotero);
          } else {
            await addZotero(await api.zoteroPickDirectory());
          }
        }}><${Icon} name="books.vertical" /> ${t('Zotero …')}</button>
      <button class="icon-button" title=${t('Freigaben.txt im Texteditor öffnen')} onClick=${() => api.aiEditSources(agentId)}><${Icon} name="doc.text" /></button>
      <span style="flex:1"></span>
      <button class="btn primary" onClick=${onClose}>${t('Fertig')}</button>
    </div>
  <//>`;
}
