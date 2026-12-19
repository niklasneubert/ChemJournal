// Hauptansicht – entspricht ContentView.swift und den Menübefehlen aus MyApp.swift.
import { html, render, CJ, api, t, useState, useEffect, refToDate, nowRef, uuid, newExperiment, newProject, stored } from './lib.js';
import { store, useStore } from './store.js';
import { AlertHost, ContextMenuHost, Sheet, ask, alertOK } from './ui.js';
import { CalculatorHost } from './calculator.js';
import { Sidebar, DetailView, ProjectDetail, Settings } from './views.js';
import { AIChatTab } from './aichat-view.js';
import { Icon } from './icons.js';

// Welche Textfelder seit dem Fokussieren bearbeitet wurden (für Strg+Z im Feld)
const typedSinceFocus = new WeakSet();
document.addEventListener('focusin', e => typedSinceFocus.delete(e.target));
document.addEventListener('input', e => { if (e.isTrusted) typedSinceFocus.add(e.target); });

/**
 * Strg+Z / Strg+Umschalt+Z: Wird gerade in einem Textfeld getippt, wirkt es dort;
 * sonst wird der letzte Schritt im Journal widerrufen – auch Löschen und Hinzufügen.
 */
function performUndo(redo) {
  const el = document.activeElement;
  const isText = el && (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT');
  if (isText && typedSinceFocus.has(el)) {
    const before = el.value;
    document.execCommand(redo ? 'redo' : 'undo');
    if (el.value !== before) return;
  }
  if (isText) el.blur();
  if (redo) store.redo(); else store.undo();
}

function App() {
  useStore();
  const [selection, setSelection] = useState(null);   // { kind: 'project'|'experiment', id }
  const [showSettings, setShowSettings] = useState(false);
  const [showBatchPDF, setShowBatchPDF] = useState(false);
  const [pdfPreviewItems, setPdfPreviewItems] = useState(null);
  const [exporting, setExporting] = useState(false);
  const [activeTab, setActiveTab] = useState('journal'); // 'journal' | 'nmr' | 'ai'
  const [nmrState, setNmrState] = useState({ status: 'idle', url: null, error: null });
  const [aiSettings, setAISettings] = useState({ aiAssistant: 'antigravity', allowShellForSharedFiles: false });
  const projects = store.projects;

  useEffect(() => {
    api.aiGetSettings().then(setAISettings);
    const onAI = e => setAISettings(e.detail);
    window.addEventListener('ai-settings-changed', onAI);
    return () => window.removeEventListener('ai-settings-changed', onAI);
  }, []);

  const updateAISettings = async patch => { setAISettings(await api.aiSetSettings(patch)); };

  const openNMRTab = async () => {
    setActiveTab('nmr');
    if (nmrState.status === 'ready' || nmrState.status === 'loading') return;
    setNmrState({ status: 'loading', url: null, error: null });
    const res = await api.nmrStart();
    if (res && res.ok) setNmrState({ status: 'ready', url: res.url, error: null });
    else setNmrState({ status: 'error', url: null, error: res?.error || t('Offline-NMR-Simulator konnte nicht gestartet werden.') });
  };

  // MARK: Aktionen
  const selectedProjectIndex = () => {
    if (selection && selection.kind === 'project') { const i = projects.findIndex(p => p.id === selection.id); if (i >= 0) return i; }
    if (selection && selection.kind === 'experiment') { const i = projects.findIndex(p => p.experiments.some(e => e.id === selection.id)); if (i >= 0) return i; }
    return 0;
  };

  const actions = {
    addProject() {
      const p = newProject();
      store.setProjects(store.projects.concat([p]));
      setSelection({ kind: 'project', id: p.id });
      return p;
    },
    addExperiment() {
      if (!store.projects.length) actions.addProject();
      const exp = newExperiment();
      const target = store.projects[Math.min(selectedProjectIndex(), store.projects.length - 1)];
      store.updateProject(target.id, p => ({ ...p, isExpanded: true, experiments: p.experiments.concat([exp]) }));
      setSelection({ kind: 'experiment', id: exp.id });
    },
    async importExperiment() {
      const exp = await api.importExperiment();
      if (exp) actions.insertImported(exp);
    },
    insertImported(exp) {
      const imported = { ...exp, id: uuid(), title: exp.title + t(' (importiert)') };
      if (!store.projects.length) actions.addProject();
      const target = store.projects[Math.min(selectedProjectIndex(), store.projects.length - 1)];
      store.updateProject(target.id, p => ({ ...p, isExpanded: true, experiments: p.experiments.concat([imported]) }));
      setSelection({ kind: 'experiment', id: imported.id });
    },
    moveExperiment(eid, pid) {
      const from = store.projects.find(p => p.experiments.some(e => e.id === eid));
      const to = store.projects.find(p => p.id === pid);
      if (!from || !to || from.id === pid) return;
      const exp = from.experiments.find(e => e.id === eid);
      store.setProjects(store.projects.map(p => {
        if (p.id === from.id) return { ...p, experiments: p.experiments.filter(e => e.id !== eid) };
        if (p.id === pid) return { ...p, experiments: p.experiments.concat([exp]) };
        return p;
      }));
    },
    reorderExperiment(eid, pid, beforeId) {
      const found = store.findExperiment(eid);
      if (!found) return;
      const without = store.projects.map(p => ({ ...p, experiments: p.experiments.filter(e => e.id !== eid) }));
      store.setProjects(without.map(p => {
        if (p.id !== pid) return p;
        const list = p.experiments.slice();
        const i = list.findIndex(e => e.id === beforeId);
        list.splice(i < 0 ? list.length : i, 0, found.experiment);
        return { ...p, experiments: list };
      }));
    },
    async deleteProject(id) {
      const p = store.projects.find(x => x.id === id);
      if (!p) return;
      const i = await ask({ title: t('Projekt „{0}“ löschen?', p.title),
        message: t('Alle {0} Ansätze in diesem Projekt werden gelöscht. Sie bleiben im Versionsverlauf und lassen sich unter Einstellungen › Gelöschte Ansätze wiederherstellen.', p.experiments.length),
        buttons: [{ label: t('Löschen'), role: 'destructive' }, { label: t('Abbrechen'), role: 'cancel' }] });
      if (i !== 0) return;
      for (const e of p.experiments) await api.snapshot(e, p, 'Vor dem Löschen', true);
      if (selection && ((selection.kind === 'project' && selection.id === id) || (selection.kind === 'experiment' && p.experiments.some(e => e.id === selection.id)))) setSelection(null);
      store.setProjects(store.projects.filter(x => x.id !== id));
    },
    async deleteExperiment(id) {
      const found = store.findExperiment(id);
      if (!found) return;
      const i = await ask({ title: t('Ansatz „{0}“ löschen?', found.experiment.title),
        message: t('Der Ansatz bleibt im Versionsverlauf und lässt sich unter Einstellungen › Gelöschte Ansätze wiederherstellen.'),
        buttons: [{ label: t('Löschen'), role: 'destructive' }, { label: t('Abbrechen'), role: 'cancel' }] });
      if (i !== 0) return;
      await api.snapshot(found.experiment, found.project, 'Vor dem Löschen', true);
      if (selection && selection.kind === 'experiment' && selection.id === id) setSelection(null);
      store.updateProject(found.project.id, p => ({ ...p, experiments: p.experiments.filter(e => e.id !== id) }));
    },
    duplicateExperiment(id) {
      const found = store.findExperiment(id);
      if (!found) return;
      const sel = {};
      for (const f of CJ.DuplicationField.FIELDS) sel[f.key] = stored(CJ.DuplicationField.storageKey(f.key), f.defaultValue ? '1' : '0') === '1';
      const copy = CJ.DuplicationField.applyDuplication(found.experiment, sel, { uuid, nowRef, copySuffix: t(' (Kopie)') });
      store.updateProject(found.project.id, p => ({ ...p, experiments: p.experiments.concat([copy]) }));
      setSelection({ kind: 'experiment', id: copy.id });
    },
    exportExperimentAsFile(id) {
      const found = store.findExperiment(id);
      if (found) api.exportExperiment(found.experiment, found.experiment.title);
    },
  };

  // MARK: PDF-Export
  const loadSpectraForExperiments = async (experiments) => {
    if (!api.readSpectra || !CJ.Spectra) return {};
    const paths = new Set();
    for (const item of experiments || []) {
      const exp = item && item.experiment ? item.experiment : item;
      for (const st of (exp && exp.stages) || []) {
        for (const a of (st.analyses || [])) {
          if (CJ.Spectra.preferredKind(a.method)) {
            for (const f of (a.files || [])) {
              if (CJ.Spectra.isSupportedFile(f.filePath)) paths.add(f.filePath);
            }
          }
        }
      }
    }
    if (!paths.size) return {};
    try { return (await api.readSpectra([...paths])) || {}; } catch (_e) { return {}; }
  };

  const runExport = async (experiments, projectName, combined) => {
    setExporting(true);
    try {
      const spectraByPath = await loadSpectraForExperiments(experiments);
      if (combined) {
        const htmlDoc = CJ.generatePDFHTML(experiments, projectName, refToDate, { spectraByPath });
        const footer = projectName || (experiments[0] && experiments[0].title) || '';
        const name = experiments.length === 1 ? `${CJ.safeFileName(experiments[0].title)}.pdf` : `${t('Laborjournal_Export')}.pdf`;
        const r = await api.exportPDF(htmlDoc, footer, name);
        if (!r.ok) alertOK(t('PDF-Export fehlgeschlagen'), t('Das PDF konnte nicht erstellt werden. Bitte versuche es erneut.'));
      } else {
        await api.exportPDFs(experiments.map(e => ({ html: CJ.generatePDFHTML([e], projectName, refToDate, { spectraByPath }), footer: e.title, name: e.title })));
      }
    } finally {
      setExporting(false);
    }
  };

  const preparePDFExport = async () => {
    if (!selection) return;
    if (selection.kind === 'experiment') {
      const found = store.findExperiment(selection.id);
      if (found) runExport([found.experiment], found.project.title, true);
    } else {
      const p = store.projects.find(x => x.id === selection.id);
      if (!p || !p.experiments.length) return;
      const i = await ask({ title: t('Wie möchtest du die Ansätze exportieren?'), message: '',
        buttons: [{ label: t('Als ein gemeinsames PDF'), role: 'default' }, { label: t('Als getrennte Einzel-PDFs') }, { label: t('Abbrechen'), role: 'cancel' }] });
      if (i === 0) {
        if (p.experiments.length > 1) setPdfPreviewItems(p.experiments.map(e => ({ id: e.id, project: p.title, experiment: e })));
        else runExport(p.experiments, p.title, true);
      }
      if (i === 1) runExport(p.experiments, p.title, false);
    }
  };

  // MARK: Menü & Ereignisse
  useEffect(() => {
    const off = [
      api.on('open-tool', tool => {
        if (tool === 'nmr') openNMRTab();
        else if (tool === 'scifinder') api.openExternal('https://scifinder-n.cas.org');
      }),
      api.on('menu', name => {
        if (name === 'newExperiment') actions.addExperiment();
        else if (name === 'newProject') actions.addProject();
        else if (name === 'save') store.saveNow();
        else if (name === 'exportPDF') preparePDFExport();
        else if (name === 'importExperiment') actions.importExperiment();
        else if (name === 'settings') setShowSettings(true);
        else if (name === 'undo') performUndo(false);
        else if (name === 'redo') performUndo(true);
        else if (name === 'importDrawing') window.dispatchEvent(new CustomEvent('import-drawing'));
      }),
      api.on('journal:external', result => store.applyExternal(result)),
      api.on('casdb:changed', list => store.setCASEntries(list)),
      api.on('open-file', exp => actions.insertImported(exp)),
      api.on('app:prepare-quit', () => { store.saveBeforeQuit(); api.quitReady(); }),
    ];
    const onSelect = e => setSelection({ kind: 'experiment', id: e.detail });
    window.addEventListener('select-experiment', onSelect);
    return () => { off.forEach(f => f()); window.removeEventListener('select-experiment', onSelect); };
  });

  useEffect(() => { if (store.loadMessage) alertOK(t('Hinweis zu deinen Daten'), store.loadMessage).then(() => { store.loadMessage = null; }); }, [store.loaded]);
  useEffect(() => { if (!selection || selection.kind !== 'experiment') api.setSnapWidths([1024]); }, [selection]);

  // MARK: Darstellung
  let detail;
  if (selection && selection.kind === 'project') {
    const p = projects.find(x => x.id === selection.id);
    if (p) detail = html`<${ProjectDetail} project=${p} onAddExperiment=${actions.addExperiment} />`;
  } else if (selection && selection.kind === 'experiment') {
    const found = store.findExperiment(selection.id);
    if (found) detail = html`<${DetailView} key=${found.experiment.id} project=${found.project} experiment=${found.experiment} />`;
  }
  if (!detail) detail = html`<div class="empty-detail title2 secondary">${t('Wähle ein Projekt oder einen Ansatz aus, oder erstelle ein neues.')}</div>`;

  return html`<div class="app-shell">
    <header class="app-tabbar">
      <button class=${'tab-btn' + (activeTab === 'journal' ? ' active' : '')} onClick=${() => setActiveTab('journal')}><${Icon} name="doc.text" /> ChemJournal</button>
      <button class=${'tab-btn' + (activeTab === 'nmr' ? ' active' : '')} onClick=${openNMRTab}><${Icon} name="method.nmr" /> ${t('NMR-Simulation')}</button>
      <button class="tab-btn" onClick=${() => api.openExternal('https://scifinder-n.cas.org')} title=${t('SciFinder im Browser öffnen')}><${Icon} name="globe" /> SciFinder</button>
      <button class=${'tab-btn' + (activeTab === 'ai' ? ' active' : '')} onClick=${() => setActiveTab('ai')}><${Icon} name="sparkles" /> ${t('KI-Chat')}</button>
      <span style="flex:1"></span>
      <button class="btn batch-pdf-btn" onClick=${() => setShowBatchPDF(true)} title=${t('Mehrere Ansätze in gewünschter Reihenfolge als eine PDF exportieren')}>
        <${Icon} name="square.and.arrow.up" /> ${t('PDF-Sammelexport')}
      </button>
    </header>
    <div class="app-body">
      ${activeTab === 'journal' && html`<div class="split">
        <${Sidebar} selection=${selection} setSelection=${setSelection} actions=${actions} onExportSelected=${items => setPdfPreviewItems(items.map(it => ({ id: it.experiment.id, project: it.project, experiment: it.experiment })))} />
        <div class="detail">
          ${detail}
          ${exporting && html`<div class="overlay"><div class="box"><span class="spinner"></span>${t('PDF wird generiert...')}</div></div>`}
        </div>
      </div>`}
      ${activeTab === 'nmr' && html`<div class="nmr-tab">
        ${nmrState.status === 'loading' && html`<div class="empty-detail"><span class="spinner"></span> ${t('Offline-NMR-Simulator wird gestartet …')}</div>`}
        ${nmrState.status === 'error' && html`<div class="empty-detail nmr-error">
          <h3>${t('Offline-NMR-Simulator konnte nicht gestartet werden')}</h3>
          <p class="secondary">${nmrState.error}</p>
          <button class="btn primary" onClick=${() => { setNmrState({ status: 'idle', url: null, error: null }); openNMRTab(); }}>${t('Erneut versuchen')}</button>
        </div>`}
        ${nmrState.status === 'ready' && nmrState.url && html`<iframe class="nmr-frame" src=${nmrState.url} title="NMR-Simulation"></iframe>`}
      </div>`}
      ${activeTab === 'ai' && html`<${AIChatTab} agentId=${aiSettings.aiAssistant || 'antigravity'} aiSettings=${aiSettings} onUpdateAISettings=${updateAISettings} />`}
    </div>
    ${showSettings && html`<${Settings} onClose=${() => setShowSettings(false)} />`}
    ${showBatchPDF && html`<${BatchPDFModal} projects=${projects} onClose=${() => setShowBatchPDF(false)} onExport=${items => { setShowBatchPDF(false); setPdfPreviewItems(items); }} />`}
    ${pdfPreviewItems && html`<${PDFReorderPreviewModal} items=${pdfPreviewItems} onClose=${() => setPdfPreviewItems(null)} onExport=${ordered => { setPdfPreviewItems(null); runExport(ordered, '', true); }} />`}
    <${AlertHost} />
    <${ContextMenuHost} />
    <${CalculatorHost} />
  </div>`;
}

function BatchPDFModal({ projects, onClose, onExport }) {
  const allItems = projects.flatMap(p => p.experiments.map(e => ({ id: e.id, project: p.title, experiment: e })));
  const [order, setOrder] = useState([]);
  const toggle = id => setOrder(prev => (prev.includes(id) ? prev.filter(x => x !== id) : prev.concat([id])));
  const move = (id, delta) => setOrder(prev => {
    const i = prev.indexOf(id), j = i + delta;
    if (i < 0 || j < 0 || j >= prev.length) return prev;
    const out = prev.slice(); [out[i], out[j]] = [out[j], out[i]]; return out;
  });
  const selectedItems = order.map(id => allItems.find(x => x.id === id)).filter(Boolean);
  return html`<${Sheet} onClose=${onClose} width=${560} height=${460}>
    <div class="title2" style="font-weight:700">${t('PDF-Sammelexport')}</div>
    <div class="subheadline secondary">${t('Wähle Ansätze aus und lege die Reihenfolge für das gemeinsame PDF fest.')}</div>
    <div class="batch-pdf-list">
      ${allItems.map(item => {
        const pos = order.indexOf(item.id);
        return html`<div key=${item.id} class="batch-pdf-row">
          <label style="flex:1;display:flex;gap:8px;align-items:center">
            <input type="checkbox" checked=${pos >= 0} onChange=${() => toggle(item.id)} />
            <span><b>${item.experiment.title || t('Ohne Titel')}</b> <span class="caption secondary">· ${item.project}</span></span>
          </label>
          ${pos >= 0 && html`<span class="caption secondary">#${pos + 1}</span>
            <button class="icon-button" disabled=${pos === 0} onClick=${() => move(item.id, -1)}>↑</button>
            <button class="icon-button" disabled=${pos === order.length - 1} onClick=${() => move(item.id, 1)}>↓</button>`}
        </div>`;
      })}
    </div>
    <div class="modal-actions">
      <button class="btn" onClick=${onClose}>${t('Abbrechen')}</button>
      <button class="btn primary" disabled=${!selectedItems.length} onClick=${() => onExport(selectedItems)}>${t('Weiter zur Vorschau ({0})', selectedItems.length)}</button>
    </div>
  <//>`;
}

function base64ToUint8(b64) {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function PDFReorderPreviewModal({ items: initialItems, onClose, onExport }) {
  const [items, setItems] = useState(initialItems);
  const [thumbs, setThumbs] = useState({});
  const [failed, setFailed] = useState({});
  const [draggingId, setDraggingId] = useState(null);
  const itemsRef = useRef(items);
  itemsRef.current = items;

  useEffect(() => {
    let alive = true;
    (async () => {
      let pdfjs = null;
      try {
        pdfjs = await import('../vendor/pdf.min.mjs');
        pdfjs.GlobalWorkerOptions.workerSrc = new URL('../vendor/pdf.worker.min.mjs', import.meta.url).href;
      } catch (_) { /* Fallback unten */ }
      for (const item of initialItems) {
        if (!alive) return;
        try {
          let spectraByPath = {};
          if (api.readSpectra && CJ.Spectra) {
            const pset = new Set();
            for (const st of (item.experiment && item.experiment.stages) || []) {
              for (const a of (st.analyses || [])) {
                if (CJ.Spectra.preferredKind(a.method)) {
                  for (const f of (a.files || [])) if (CJ.Spectra.isSupportedFile(f.filePath)) pset.add(f.filePath);
                }
              }
            }
            if (pset.size) spectraByPath = (await api.readSpectra([...pset])) || {};
          }
          const htmlDoc = CJ.generatePDFHTML([item], '', refToDate, { spectraByPath });
          const footer = item.project || item.experiment.title || '';
          const res = await api.renderSinglePDF(htmlDoc, footer);
          if (!alive) return;
          if (!res || !res.ok || !res.base64) throw new Error('render failed');
          if (pdfjs) {
            const doc = await pdfjs.getDocument({ data: base64ToUint8(res.base64) }).promise;
            const page = await doc.getPage(1);
            const vp0 = page.getViewport({ scale: 1 });
            const scale = 280 / vp0.width;
            const vp = page.getViewport({ scale });
            const canvas = document.createElement('canvas');
            canvas.width = Math.round(vp.width);
            canvas.height = Math.round(vp.height);
            await page.render({ canvasContext: canvas.getContext('2d'), viewport: vp }).promise;
            if (!alive) return;
            setThumbs(prev => ({ ...prev, [item.id]: { url: canvas.toDataURL('image/png'), pages: doc.numPages } }));
          } else {
            setThumbs(prev => ({ ...prev, [item.id]: { url: null, pages: 1 } }));
          }
        } catch (_) {
          if (alive) setFailed(prev => ({ ...prev, [item.id]: true }));
        }
      }
    })();
    return () => { alive = false; };
  }, []);

  const moveById = (fromId, targetId) => {
    if (!fromId || fromId === targetId) return;
    setItems(prev => {
      const from = prev.findIndex(x => x.id === fromId);
      const to = prev.findIndex(x => x.id === targetId);
      if (from < 0 || to < 0 || from === to) return prev;
      const next = prev.slice();
      const [moved] = next.splice(from, 1);
      next.splice(to, 0, moved);
      return next;
    });
  };
  const shift = (index, delta) => {
    setItems(prev => {
      const target = index + delta;
      if (target < 0 || target >= prev.length) return prev;
      const next = prev.slice();
      [next[index], next[target]] = [next[target], next[index]];
      return next;
    });
  };
  const remove = id => setItems(prev => prev.filter(x => x.id !== id));
  const totalPages = items.reduce((sum, it) => sum + ((thumbs[it.id] && thumbs[it.id].pages) || 0), 0);
  const doneCount = items.filter(it => thumbs[it.id] || failed[it.id]).length;

  return html`<${Sheet} onClose=${onClose} width=${760} height=${560}>
    <div style="display:flex;align-items:baseline;gap:12px">
      <div style="flex:1">
        <div class="title2" style="font-weight:700">${t('PDF-Vorschau & Reihenfolge')}</div>
        <div class="subheadline secondary">${t('Ziehe die Mini-Vorschauen per Drag & Drop, um die Reihenfolge im gemeinsamen PDF anzupassen.')}</div>
      </div>
      ${doneCount < items.length && html`<span class="caption secondary" style="display:flex;align-items:center;gap:6px"><span class="spinner" style="width:12px;height:12px;border-width:2px"></span>${t('Vorschau ({0}/{1}) …', doneCount, items.length)}</span>`}
    </div>
    <div class="pdf-preview-grid" onDragOver=${e => e.preventDefault()} onDrop=${() => setDraggingId(null)}>
      ${items.length === 0 && html`<div class="empty-detail secondary" style="grid-column:1/-1">${t('Keine Ansätze ausgewählt.')}</div>`}
      ${items.map((item, idx) => {
        const th = thumbs[item.id];
        const isFail = !!failed[item.id];
        return html`<div key=${item.id}
          class=${'pdf-preview-card' + (draggingId === item.id ? ' dragging' : '')}
          draggable="true"
          onDragStart=${e => { setDraggingId(item.id); try { e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', item.id); } catch (_) {} }}
          onDragEnter=${e => { e.preventDefault(); moveById(draggingId, item.id); }}
          onDragOver=${e => e.preventDefault()}
          onDragEnd=${() => setDraggingId(null)}
          onDrop=${e => { e.preventDefault(); setDraggingId(null); }}>
          <div class="pdf-preview-paper">
            ${th && th.url
              ? html`<img src=${th.url} alt=${item.experiment.title || ''} draggable="false" />`
              : isFail
                ? html`<div class="pdf-preview-placeholder secondary">${t('Fehler')}</div>`
                : html`<div class="pdf-preview-placeholder secondary"><span class="spinner"></span></div>`}
            <span class="pdf-preview-pos">${idx + 1}</span>
            <button type="button" class="pdf-preview-remove" title=${t('Aus Export entfernen')} onClick=${e => { e.stopPropagation(); remove(item.id); }}><${Icon} name="xmark.circle" /></button>
            ${th && html`<span class="pdf-preview-pages">${th.pages} S.</span>`}
          </div>
          <div class="pdf-preview-title">${item.experiment.title || t('Unbenannter Ansatz')}</div>
          <div class="pdf-preview-meta">
            <span class="caption2 secondary line">${item.project || ''}</span>
            ${items.length > 1 && html`<span class="pdf-preview-arrows">
              <button type="button" disabled=${idx === 0} title=${t('Nach vorne')} onClick=${() => shift(idx, -1)}>‹</button>
              <button type="button" disabled=${idx === items.length - 1} title=${t('Nach hinten')} onClick=${() => shift(idx, 1)}>›</button>
            </span>`}
          </div>
        </div>`;
      })}
    </div>
    <div class="modal-actions" style="align-items:center">
      <span class="caption secondary">${totalPages > 0 ? t('{0} Ansätze · {1} Seiten', items.length, totalPages) : t('{0} Ansätze', items.length)}</span>
      <span style="flex:1"></span>
      <button class="btn" onClick=${onClose}>${t('Abbrechen')}</button>
      <button class="btn primary" disabled=${!items.length} onClick=${() => onExport(items)}>
        <${Icon} name="square.and.arrow.up" /> ${t('Als PDF exportieren …')}
      </button>
    </div>
  <//>`;
}

store.load().then(() => render(html`<${App} />`, document.getElementById('app')));
