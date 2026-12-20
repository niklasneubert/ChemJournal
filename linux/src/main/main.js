// ChemJournal für Linux – Hintergrundprozess: Fenster, Menüs, Dateien, Speichern, PubChem, PDF.
'use strict';
const fs = require('fs');
const path = require('path');
const { app, BrowserWindow, Menu, ipcMain, dialog, shell, nativeTheme, screen, clipboard, nativeImage } = require('electron');
const { DrawingStore, ReShikiBridge, findReShiki } = require('./drawing');
const { MODES, pathsFor, samePaths, createDirectories, JournalPersistence, mergeDirectory } = require('./storage');
const { CASDatabase } = require('./casdb');
const { generatePDF } = require('./pdf');
const { InventoryLookup, readInventoryFile } = require('./inventory');
const { LocalNMRServer } = require('./nmr');
const { AGENTS, findAgentExecutable, normalizeAgentCapabilities, AIChatManager } = require('./aichat');
const Zotero = require('./zotero');
const { PubChem } = require('../shared/pubchem');
const { safeFileName } = require('../shared/smartformat');
const { normalizeExperiment, normalizeProjects, isoNoMs } = require('./model');
const { writeAtomic } = require('./history');
const i18n = require('../shared/i18n');
const { t } = i18n;

app.setName('ChemJournal');

// Testmodus: alle Daten in einem eigenen Ordner (z. B. CHEMJOURNAL_HOME=/tmp/cj-test npm start),
// damit beim Ausprobieren nie das echte Journal angefasst wird.
if (process.env.CHEMJOURNAL_HOME) {
  const home = process.env.CHEMJOURNAL_HOME;
  app.setPath('userData', path.join(home, 'einstellungen'));
  app.setPath('documents', path.join(home, 'Dokumente'));
  process.env.XDG_DATA_HOME = path.join(home, 'daten');
}
if (process.platform === 'linux') app.setAppUserModelId?.('de.chemjournal.app');

// MARK: Einstellungen ---------------------------------------------------------------------------------

const settingsFile = () => path.join(app.getPath('userData'), 'einstellungen.json');
let settings = {
  storageMode: 'local', syncFolder: null, theme: 'system', windowBounds: null, language: 'de', reshikiPath: null,
  aiAssistant: 'antigravity', aiModels: {}, allowShellForSharedFiles: false, aiCapabilities: {},
};

function resolvedAICapabilities() {
  const out = {};
  for (const id of Object.keys(AGENTS)) {
    out[id] = normalizeAgentCapabilities(id, settings.aiCapabilities, settings.allowShellForSharedFiles);
  }
  return out;
}

function loadSettings() {
  try { settings = { ...settings, ...JSON.parse(fs.readFileSync(settingsFile(), 'utf8')) }; } catch (e) { /* Standard */ }
  if (settings.storageMode === 'folder' && (!settings.syncFolder || !fs.existsSync(settings.syncFolder))) {
    // Sync-Ordner nicht erreichbar → lokal weiterarbeiten statt Daten zu verlieren
    settings.storageMode = 'local';
  }
  if (settings.language !== 'en') settings.language = 'de';
  i18n.setLanguage(settings.language);
}
function saveSettings() {
  try { writeAtomic(settingsFile(), JSON.stringify(settings, null, 2)); } catch (e) { console.error(e); }
}

// MARK: Speicher ---------------------------------------------------------------------------------------

let paths, persistence, casdb, inventoryLookup, nmrServer, aiChat;
let mainWindow = null;
let watchTimer = null;

function setupStorage() {
  paths = pathsFor(app, settings.storageMode, settings.syncFolder);
  persistence = new JournalPersistence(paths);
  casdb = new CASDatabase(paths.casDatabaseFile, () => send('casdb:changed', casdb.list()));
  inventoryLookup = new InventoryLookup();
  if (!nmrServer) nmrServer = new LocalNMRServer(app);
  if (!aiChat) {
    aiChat = new AIChatManager(app, {
      getProjects: () => { const loaded = persistence.load(); return loaded.projects || []; },
      casdb,
      inventoryLookup,
      nmrServer,
      exportPDF: async (html, footer, name) => {
        const data = await generatePDF(html, footer);
        const r = await dialog.showSaveDialog(mainWindow, { defaultPath: path.join(app.getPath('documents'), name), filters: [{ name: 'PDF', extensions: ['pdf'] }] });
        if (!r.canceled && r.filePath) { fs.writeFileSync(r.filePath, data); return { ok: true }; }
        return { ok: false };
      },
      openTool: tool => send('open-tool', tool),
    });
  } else {
    aiChat.casdb = casdb;
  }
}

function send(channel, ...args) {
  if (mainWindow && !mainWindow.isDestroyed()) mainWindow.webContents.send(channel, ...args);
}

function storageInfo() {
  return {
    mode: settings.storageMode, modes: MODES, syncFolder: settings.syncFolder, paths,
  };
}

function startWatching() {
  clearInterval(watchTimer);
  watchTimer = null;
  if (settings.storageMode !== 'folder') return;
  watchTimer = setInterval(checkExternal, 5000);
}

/** Änderungen eines anderen Rechners übernehmen (alle 5 s und beim Aktivieren des Fensters). */
function checkExternal() {
  if (settings.storageMode !== 'folder' || !persistence) return;
  const result = persistence.reloadIfChangedExternally();
  if (result) {
    send('journal:external', result);
    casdb.reloadFromDisk();
  }
}

// MARK: IPC --------------------------------------------------------------------------------------------

function registerIPC() {
  ipcMain.handle('journal:load', () => ({ ...persistence.load(), storage: storageInfo() }));
  ipcMain.handle('journal:save', (_e, projects, force) => persistence.save(normalizeProjects(projects), !!force));
  ipcMain.on('journal:saveSync', (e, projects, force) => {
    try { e.returnValue = persistence.save(normalizeProjects(projects), !!force); } catch (err) { e.returnValue = false; }
  });

  ipcMain.handle('history:versions', (_e, id) => persistence.history.versions(id));
  ipcMain.handle('history:loadSnapshot', (_e, info) => persistence.history.loadSnapshot(info));
  ipcMain.handle('history:deleted', (_e, ids) => persistence.history.deletedExperiments(new Set(ids)));
  ipcMain.handle('history:snapshot', (_e, experiment, project, reason, pinned) =>
    persistence.history.snapshot(normalizeExperiment(experiment), project ? { id: project.id, title: project.title } : null, reason, pinned));
  ipcMain.handle('history:purge', (_e, id) => persistence.history.removeHistory(id));
  ipcMain.handle('backups:list', () => persistence.history.backups());
  ipcMain.handle('backups:now', (_e, projects) => {
    persistence.save(normalizeProjects(projects));
    return persistence.history.manualBackup(persistence.saveURL);
  });

  /** Backup zurückspielen: liest es (nur aus dem Backup-Ordner), speichert vorher den aktuellen Stand samt Versionen
   *  und legt ihn zusätzlich als Backup ab. Die Oberfläche übernimmt dann den Inhalt (mit Widerrufen). */
  ipcMain.handle('backups:restore', (_e, url, projects) => {
    if (path.dirname(path.resolve(url)) !== path.resolve(paths.backupsDirectory)) return null;
    let restored;
    try {
      const parsed = persistence.history.loadBackup(url);
      if (!parsed) return null;
      restored = normalizeProjects(parsed);
    } catch (e) { return null; }
    persistence.save(normalizeProjects(projects), true);
    const safety = persistence.history.safetyBackup(persistence.saveURL);
    return { projects: restored, safety };
  });

  ipcMain.handle('storage:info', () => storageInfo());
  ipcMain.handle('storage:chooseFolder', async () => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: t('Sync-Ordner wählen'), buttonLabel: t('Ordner wählen'),
      message: t('Wähle einen Ordner, der mit deinen anderen Rechnern synchronisiert wird (z. B. Nextcloud oder Dropbox).'),
      properties: ['openDirectory', 'createDirectory'],
    });
    return r.canceled ? null : r.filePaths[0];
  });
  ipcMain.handle('storage:check', (_e, mode, folder) => {
    if (mode === 'folder' && (!folder || !fs.existsSync(folder))) return { kind: 'unavailable' };
    const target = pathsFor(app, mode, folder);
    if (samePaths(target, paths)) return { kind: 'ready' };
    const probe = new JournalPersistence(target).load();
    if (probe.kind === 'loaded' || probe.kind === 'recovered') {
      let modified = null;
      try { modified = fs.statSync(target.journalFile).mtime.toISOString(); } catch (e) { /* egal */ }
      return { kind: 'targetHasJournal', experiments: probe.projects.reduce((a, p) => a + p.experiments.length, 0), modified };
    }
    return { kind: 'ready' };
  });
  ipcMain.handle('storage:switch', (_e, mode, folder, useExisting, projects) => {
    const target = pathsFor(app, mode, folder);
    const current = normalizeProjects(projects);
    if (samePaths(target, paths)) { settings.storageMode = mode; settings.syncFolder = folder; saveSettings(); return { projects: null, storage: storageInfo() }; }
    persistence.save(current, true);
    createDirectories(target);
    mergeDirectory(paths.versionsDirectory, target.versionsDirectory);
    mergeDirectory(paths.backupsDirectory, target.backupsDirectory);
    casdb.relocate(target.casDatabaseFile);
    const next = new JournalPersistence(target);
    const stamp = isoNoMs(new Date()).replace(/:/g, '-');
    let result = null;
    const probe = next.load();
    if (useExisting && probe.kind === 'loaded') {
      try { fs.copyFileSync(paths.journalFile, path.join(target.backupsDirectory, `ChemJournal-vor-Umzug-${stamp}.json`)); } catch (e) { /* egal */ }
      result = probe.projects;
    } else {
      if (fs.existsSync(target.journalFile)) {
        try { fs.copyFileSync(target.journalFile, path.join(target.backupsDirectory, `ChemJournal-ersetzt-${stamp}.json`)); } catch (e) { /* egal */ }
      }
      next.save(current);
    }
    persistence = next;
    paths = target;
    settings.storageMode = mode;
    settings.syncFolder = mode === 'folder' ? folder : settings.syncFolder;
    saveSettings();
    startWatching();
    return { projects: result, storage: storageInfo() };
  });

  ipcMain.handle('cas:list', () => casdb.list());
  ipcMain.handle('cas:recordUser', (_e, cas, name, m, d) => casdb.recordUserValues(cas, name, m, d));
  ipcMain.handle('cas:recordPubChem', (_e, cas, result) => casdb.recordPubChem(cas, result));
  ipcMain.handle('cas:markChecked', (_e, cas) => casdb.markPubChemChecked(cas));
  ipcMain.handle('cas:remove', (_e, cas) => casdb.remove(cas));
  ipcMain.handle('cas:edit', (_e, cas, m, d) => casdb.edit(cas, m, d));
  ipcMain.handle('cas:lookup', async (_e, cas) => {
    try { return { ok: true, result: await PubChem.lookup(cas) }; } catch (err) { return { ok: false, kind: err.kind || 'network', message: err.message }; }
  });

  ipcMain.handle('file:exportExperiment', async (_e, experiment, name) => {
    const r = await dialog.showSaveDialog(mainWindow, {
      defaultPath: path.join(app.getPath('documents'), `${safeFileName(name)}.chemjournal`),
      filters: [{ name: t('ChemJournal-Ansatz'), extensions: ['chemjournal'] }],
    });
    if (r.canceled || !r.filePath) return false;
    fs.writeFileSync(r.filePath, JSON.stringify(normalizeExperiment(experiment)));
    return true;
  });
  ipcMain.handle('file:importExperiment', async () => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: t('Ansatz importieren'), message: t('Wähle eine .chemjournal-Datei zum Importieren'),
      filters: [{ name: t('ChemJournal-Ansatz'), extensions: ['chemjournal'] }], properties: ['openFile'],
    });
    if (r.canceled || !r.filePaths[0]) return null;
    return readExperimentFile(r.filePaths[0]);
  });
  ipcMain.handle('file:chooseAnalysisFiles', async () => {
    const r = await dialog.showOpenDialog(mainWindow, { title: t('Dateien verknüpfen'), properties: ['openFile', 'multiSelections'] });
    return r.canceled ? [] : r.filePaths;
  });
  ipcMain.handle('file:chooseImage', async () => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: t('Bild oder PDF wählen'), properties: ['openFile'],
      filters: [{ name: t('Bilder und PDF'), extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg', 'pdf'] }],
    });
    if (r.canceled || !r.filePaths[0]) return null;
    return readFileForRenderer(r.filePaths[0]);
  });
  ipcMain.handle('file:read', (_e, p) => readFileForRenderer(p));
  ipcMain.handle('file:exists', (_e, paths) => Object.fromEntries((paths || []).map(p => [p, fs.existsSync(p)])));
  ipcMain.handle('file:readSpectra', (_e, paths, prefKind) => {
    const { Spectra } = require('../shared/spectra');
    const out = {};
    for (const p of paths || []) {
      try {
        if (!Spectra.isSupportedFile(p) || !fs.existsSync(p)) continue;
        const buf = fs.readFileSync(p);
        const text = Spectra.decodeBuffer(buf);
        const series = Spectra.parse(text, path.basename(p), p, prefKind || null);
        if (series) out[p] = series;
      } catch (_err) { /* überspringen */ }
    }
    return out;
  });

  // Reaktionsgleichung: Zeichnungen (7 Tage), ReShiki, Zwischenablage
  const drawings = () => new DrawingStore(path.join(app.getPath('userData'), 'Zeichnungen'));
  const bytes = b64 => Buffer.from(String(b64 || ''), 'base64');
  ipcMain.handle('drawing:find', (_e, imageB64) => {
    const store = drawings();
    store.purgeExpired();
    const f = store.find(bytes(imageB64));
    return f ? { expires: f.expires, app: f.app } : null;
  });
  ipcMain.handle('drawing:load', (_e, imageB64) => {
    const f = drawings().find(bytes(imageB64));
    if (!f) return null;
    try { return { app: f.app, base64: fs.readFileSync(f.file).toString('base64') }; } catch (e) { return null; }
  });
  ipcMain.handle('drawing:save', (_e, drawingB64, imageB64, appName) => drawings().save(bytes(drawingB64), bytes(imageB64), appName || 'reShiki'));
  const reshikiExecutable = () => findReShiki(settings.reshikiPath);
  const reshiki = new ReShikiBridge(reshikiExecutable, ev => send(ev));
  ipcMain.handle('reshiki:status', () => ({ path: reshikiExecutable(), configured: settings.reshikiPath }));
  ipcMain.handle('reshiki:choosePath', async () => {
    const r = await dialog.showOpenDialog(mainWindow, { title: t('ReShiki-Programm wählen'), properties: ['openFile'] });
    if (r.canceled || !r.filePaths[0]) return null;
    settings.reshikiPath = r.filePaths[0];
    saveSettings();
    return reshikiExecutable();
  });
  ipcMain.handle('reshiki:resetPath', () => { settings.reshikiPath = null; saveSettings(); return reshikiExecutable(); });
  ipcMain.handle('reshiki:open', (_e, drawingB64) => reshiki.open(drawingB64 ? bytes(drawingB64) : null));
  ipcMain.handle('reshiki:import', async () => {
    const r = await reshiki.render();
    if (r.error) return r;
    if (mainWindow) mainWindow.focus();
    return { png: r.png.toString('base64'), drawing: r.drawing.toString('base64') };
  });
  ipcMain.handle('reshiki:stop', (_e, quitApp) => reshiki.stop(!!quitApp));
  app.on('before-quit', () => reshiki.stop(false));
  // Eigene Bytes zusätzlich als image/png: beim Einfügen in einem anderen Ansatz sind es genau dieselben Bytes,
  // damit die gespeicherte Zeichnung zugeordnet bleibt
  ipcMain.handle('clipboard:writeImage', (_e, b64) => {
    const buf = bytes(b64);
    const img = nativeImage.createFromBuffer(buf);
    const isPNG = buf.length > 4 && buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47;
    clipboard.clear();
    if (!img.isEmpty()) clipboard.writeImage(img);
    try { clipboard.writeBuffer('image/png', isPNG || img.isEmpty() ? buf : img.toPNG()); } catch (e) { /* nicht überall unterstützt */ }
    try { clipboard.writeBuffer('application/x-chemjournal-reaction-image', buf); } catch (e) { /* nicht überall unterstützt */ }
    return true;
  });
  ipcMain.handle('clipboard:readImage', () => {
    for (const format of ['application/x-chemjournal-reaction-image', 'image/png']) {
      try { const b = clipboard.readBuffer(format); if (b && b.length > 8 && !nativeImage.createFromBuffer(b).isEmpty()) return b.toString('base64'); } catch (e) { /* weiter */ }
    }
    const img = clipboard.readImage();
    return img.isEmpty() ? null : img.toPNG().toString('base64');
  });
  ipcMain.handle('shell:openPath', (_e, p) => shell.openPath(p));
  ipcMain.handle('shell:showItem', (_e, p) => { if (fs.existsSync(p)) shell.showItemInFolder(p); else shell.openPath(path.dirname(p)); });
  ipcMain.handle('shell:openExternal', (_e, url) => {
    if (/^https?:\/\//i.test(url)) return shell.openExternal(url);
    return false;
  });

  ipcMain.handle('pdf:export', async (_e, html, footer, suggestedName) => {
    let data;
    try { data = await generatePDF(html, footer); } catch (err) { console.error(err); return { ok: false }; }
    const r = await dialog.showSaveDialog(mainWindow, {
      defaultPath: path.join(app.getPath('documents'), suggestedName), filters: [{ name: 'PDF', extensions: ['pdf'] }],
    });
    if (!r.canceled && r.filePath) fs.writeFileSync(r.filePath, data);
    return { ok: true };
  });
  ipcMain.handle('pdf:exportSeparate', async (_e, jobs) => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: t('Ordner wählen'), message: t('Wähle den Ordner für den Export der einzelnen PDFs'), properties: ['openDirectory', 'createDirectory'],
    });
    if (r.canceled || !r.filePaths[0]) return { ok: true, canceled: true };
    for (const job of jobs) {
      try { fs.writeFileSync(path.join(r.filePaths[0], `${safeFileName(job.name)}.pdf`), await generatePDF(job.html, job.footer)); } catch (err) { console.error(err); }
    }
    return { ok: true };
  });
  ipcMain.handle('pdf:renderSingle', async (_e, html, footer) => {
    try {
      const data = await generatePDF(html, footer);
      return { ok: true, base64: data.toString('base64') };
    } catch (err) {
      console.error(err);
      return { ok: false };
    }
  });

  ipcMain.handle('window:setSnapWidths', (_e, widths) => { snapWidths = widths.filter(w => w >= 500); });
  // Projekt-Lagerliste
  ipcMain.handle('inventory:chooseFile', async () => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: t('Lagerliste wählen'),
      filters: [{ name: 'Tabellen', extensions: ['xlsx', 'csv', 'tsv'] }],
      properties: ['openFile'],
    });
    return r.canceled ? null : r.filePaths[0];
  });
  ipcMain.handle('inventory:read', (_e, filePath, sheet) => {
    try { return { ok: true, table: readInventoryFile(filePath, sheet) }; }
    catch (err) { return { ok: false, error: err.message }; }
  });
  ipcMain.handle('inventory:lookup', (_e, cas, link) => {
    try { return inventoryLookup.locations(cas, link); }
    catch (_) { return []; }
  });
  // Offline-NMR-Simulator
  ipcMain.handle('nmr:start', async () => {
    try { return { ok: true, url: await nmrServer.ensureStarted() }; }
    catch (err) { return { ok: false, error: err.message }; }
  });
  ipcMain.handle('nmr:stop', () => { nmrServer.stop(); return { ok: true }; });
  // KI-Chat
  ipcMain.handle('aichat:agents', () => Object.values(AGENTS).map(a => ({ ...a, installed: !!findAgentExecutable(a.id) })));
  ipcMain.handle('aichat:getSettings', () => {
    const caps = resolvedAICapabilities();
    return {
      aiAssistant: settings.aiAssistant || 'antigravity',
      aiModels: settings.aiModels || {},
      allowShellForSharedFiles: caps.antigravity.allowShell,
      aiCapabilities: caps,
    };
  });
  ipcMain.handle('aichat:setSettings', (_e, patch = {}) => {
    if (typeof patch.aiAssistant === 'string') settings.aiAssistant = patch.aiAssistant;
    if (patch.aiModels && typeof patch.aiModels === 'object') settings.aiModels = { ...settings.aiModels, ...patch.aiModels };
    if (!settings.aiCapabilities || typeof settings.aiCapabilities !== 'object') settings.aiCapabilities = {};
    if (patch.aiCapabilities && typeof patch.aiCapabilities === 'object') {
      for (const [id, partial] of Object.entries(patch.aiCapabilities)) {
        if (!AGENTS[id] || !partial || typeof partial !== 'object') continue;
        const cur = normalizeAgentCapabilities(id, settings.aiCapabilities, settings.allowShellForSharedFiles);
        settings.aiCapabilities[id] = { ...cur, ...partial };
        if (id === 'antigravity' && typeof partial.allowShell === 'boolean') {
          settings.allowShellForSharedFiles = partial.allowShell;
        }
      }
    }
    if (typeof patch.allowShellForSharedFiles === 'boolean') {
      settings.allowShellForSharedFiles = patch.allowShellForSharedFiles;
      const agy = normalizeAgentCapabilities('antigravity', settings.aiCapabilities, patch.allowShellForSharedFiles);
      settings.aiCapabilities.antigravity = { ...agy, allowShell: patch.allowShellForSharedFiles };
    }
    saveSettings();
    const caps = resolvedAICapabilities();
    return {
      aiAssistant: settings.aiAssistant,
      aiModels: settings.aiModels,
      allowShellForSharedFiles: caps.antigravity.allowShell,
      aiCapabilities: caps,
    };
  });
  ipcMain.handle('aichat:listConversations', (_e, agentId) => aiChat.listConversations(agentId));
  ipcMain.handle('aichat:saveConversations', (_e, agentId, idx) => aiChat.saveConversations(agentId, idx));
  ipcMain.handle('aichat:loadChat', (_e, agentId, id) => aiChat.loadChat(agentId, id));
  ipcMain.handle('aichat:saveChat', (_e, agentId, id, data) => { aiChat.saveChat(agentId, id, data); return true; });
  ipcMain.handle('aichat:listSources', (_e, agentId) => aiChat.loadSourceEntries(agentId));
  ipcMain.handle('aichat:saveSources', (_e, agentId, entries) => aiChat.saveSourceEntries(agentId, entries));
  ipcMain.handle('aichat:pickSources', async (_e, directories) => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: directories ? t('Ordner für KI-Assistent freigeben') : t('Dateien für KI-Assistent freigeben'),
      properties: [directories ? 'openDirectory' : 'openFile', 'multiSelections'],
    });
    return r.canceled ? [] : r.filePaths;
  });
  ipcMain.handle('zotero:defaultInfo', () => {
    const dir = Zotero.defaultDirectory();
    return { directory: dir, valid: Zotero.isValidLibrary(dir) };
  });
  ipcMain.handle('zotero:inspect', (_e, dir) => {
    if (!Zotero.isValidLibrary(dir)) return { ok: false };
    try {
      return { ok: true, stats: Zotero.stats(dir), collections: Zotero.listCollections(dir) };
    } catch (err) {
      return { ok: false, error: err.message };
    }
  });
  ipcMain.handle('zotero:pickDirectory', async () => {
    const def = Zotero.defaultDirectory();
    const r = await dialog.showOpenDialog(mainWindow, {
      title: t('Zotero-Datenordner wählen (enthält zotero.sqlite)'),
      defaultPath: Zotero.isValidLibrary(def) ? def : undefined,
      properties: ['openDirectory'],
    });
    if (r.canceled || !r.filePaths[0]) return null;
    const chosen = r.filePaths[0];
    return { directory: chosen, valid: Zotero.isValidLibrary(chosen) };
  });
  ipcMain.handle('aichat:editSources', (_e, agentId) => {
    try {
      const file = aiChat.createSourcesFileIfNeeded(agentId);
      shell.openPath(file);
      return { ok: true, file };
    } catch (err) { return { ok: false, error: err.message }; }
  });
  ipcMain.handle('aichat:send', (_e, payload) => {
    const caps = resolvedAICapabilities()[payload.agentId] || normalizeAgentCapabilities(payload.agentId, settings.aiCapabilities, settings.allowShellForSharedFiles);
    aiChat.sendTurn({
      ...payload,
      model: (settings.aiModels && settings.aiModels[payload.agentId]) || '',
      allowShellForSharedFiles: caps.allowShell,
      capabilities: caps,
    }, event => send('aichat:event', { conversationId: payload.conversationId, ...event }));
    return { ok: true };
  });
  ipcMain.handle('aichat:stop', (_e, conversationId) => { aiChat.stop(conversationId); return true; });
  ipcMain.handle('aichat:resolveImage', (_e, agentId, target) => {
    const caps = resolvedAICapabilities()[agentId] || normalizeAgentCapabilities(agentId, settings.aiCapabilities, settings.allowShellForSharedFiles);
    return aiChat.resolveImageDataURI(agentId, target, caps.inlineImages);
  });
  ipcMain.handle('aichat:openImage', (_e, agentId, target) => {
    const valid = aiChat.validateOpenFile(agentId, target);
    if (valid) shell.openPath(valid);
    return !!valid;
  });
  ipcMain.handle('theme:get', () => settings.theme);
  ipcMain.handle('theme:set', (_e, theme) => { settings.theme = theme; applyTheme(); saveSettings(); buildMenu(); });
  ipcMain.handle('lang:get', () => settings.language);
  ipcMain.handle('lang:set', (_e, lang) => { settings.language = lang === 'en' ? 'en' : 'de'; saveSettings(); return settings.language; });
  // Neustart: Fenster schließen (die Oberfläche speichert vorher alles), danach startet ChemJournal neu
  ipcMain.handle('app:relaunch', () => { app.relaunch(); if (mainWindow) mainWindow.close(); });
  ipcMain.on('app:quit-ready', () => { quitReady = true; if (mainWindow) mainWindow.close(); });
}

function readFileForRenderer(p) {
  try {
    const data = fs.readFileSync(p);
    const ext = path.extname(p).toLowerCase();
    return { name: path.basename(p), ext, base64: data.toString('base64') };
  } catch (e) { return null; }
}

function readExperimentFile(p) {
  try { return normalizeExperiment(JSON.parse(fs.readFileSync(p, 'utf8'))); } catch (e) { return null; }
}

// MARK: Fenster ----------------------------------------------------------------------------------------

let snapWidths = [1024];
let quitReady = false;

function applyTheme() {
  nativeTheme.themeSource = settings.theme === 'light' ? 'light' : settings.theme === 'dark' ? 'dark' : 'system';
}

function createWindow() {
  const b = settings.windowBounds;
  mainWindow = new BrowserWindow({
    width: b ? b.width : 1024, height: b ? b.height : 653, x: b ? b.x : undefined, y: b ? b.y : undefined,
    minWidth: 480, minHeight: 320, title: 'ChemJournal', show: false,
    icon: path.join(__dirname, '../../build/icon.png'),
    backgroundColor: nativeTheme.shouldUseDarkColors ? '#1e1e1e' : '#f5f5f7',
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, sandbox: true, spellcheck: true,
      additionalArguments: [`--cj-lang=${settings.language}`] },
  });
  mainWindow.loadFile(path.join(__dirname, '../renderer/index.html'));
  mainWindow.once('ready-to-show', () => mainWindow.show());

  // Links (DOI, URLs) im Browser öffnen, nie im App-Fenster
  mainWindow.webContents.setWindowOpenHandler(({ url }) => { if (/^https?:/i.test(url)) shell.openExternal(url); return { action: 'deny' }; });
  mainWindow.webContents.on('will-navigate', (e, url) => { if (!url.startsWith('file:')) { e.preventDefault(); if (/^https?:/i.test(url)) shell.openExternal(url); } });

  // Beim Ziehen an der optimalen Breite einrasten (wie WindowSnapManager auf dem Mac)
  mainWindow.on('will-resize', (e, newBounds) => {
    for (const target of snapWidths) {
      if (Math.abs(newBounds.width - target) <= 20 && newBounds.width !== target) {
        e.preventDefault();
        mainWindow.setBounds({ ...newBounds, width: target });
        return;
      }
    }
  });
  mainWindow.on('focus', checkExternal);

  // Vor dem Schließen: Oberfläche speichert alles (inkl. Versionen), dann wirklich schließen
  mainWindow.on('close', e => {
    settings.windowBounds = mainWindow.getBounds();
    saveSettings();
    if (!quitReady) {
      e.preventDefault();
      send('app:prepare-quit');
      setTimeout(() => { quitReady = true; if (mainWindow && !mainWindow.isDestroyed()) mainWindow.close(); }, 3000);
    }
  });
  mainWindow.on('closed', () => { mainWindow = null; });
}

function snapToPerfectWidth() {
  if (!mainWindow) return;
  const width = snapWidths[0] || 1024;
  const bounds = mainWindow.getBounds();
  const area = screen.getDisplayMatching(bounds).workArea;
  const w = Math.min(width, area.width - 20);
  let x = bounds.x;
  if (x + w > area.x + area.width) x = Math.max(area.x, area.x + area.width - w);
  mainWindow.setBounds({ ...bounds, x, width: w }, true);
}

// MARK: Menü -------------------------------------------------------------------------------------------

function buildMenu() {
  const cmd = name => () => send('menu', name);
  const template = [
    {
      label: t('Ablage'),
      submenu: [
        { label: t('Neuer Ansatz'), accelerator: 'CmdOrCtrl+N', click: cmd('newExperiment') },
        { label: t('Neues Projekt'), accelerator: 'CmdOrCtrl+Shift+N', click: cmd('newProject') },
        { type: 'separator' },
        { label: t('Laborjournal speichern'), accelerator: 'CmdOrCtrl+S', click: cmd('save') },
        { label: t('Zeichnung aus ReShiki importieren'), accelerator: 'CmdOrCtrl+D', click: cmd('importDrawing') },
        { type: 'separator' },
        { label: t('Als PDF exportieren …'), accelerator: 'CmdOrCtrl+P', click: cmd('exportPDF') },
        { label: t('Ansatz importieren (.chemjournal) …'), accelerator: 'CmdOrCtrl+Shift+I', click: cmd('importExperiment') },
        { type: 'separator' },
        { label: t('Einstellungen …'), accelerator: 'CmdOrCtrl+,', click: cmd('settings') },
        { type: 'separator' },
        { label: i18n.getLanguage() === 'en' ? 'Quit' : 'Beenden', accelerator: 'CmdOrCtrl+Q', role: 'quit' },
      ],
    },
    {
      label: t('Bearbeiten'),
      submenu: [
        { label: t('Widerrufen'), accelerator: 'CmdOrCtrl+Z', click: cmd('undo') },
        { label: t('Wiederholen'), accelerator: 'CmdOrCtrl+Shift+Z', click: cmd('redo') },
        { type: 'separator' },
        { label: t('Ausschneiden'), role: 'cut' },
        { label: t('Kopieren'), role: 'copy' },
        { label: t('Einsetzen'), role: 'paste' },
        { label: t('Alles auswählen'), role: 'selectAll' },
      ],
    },
    {
      label: t('Darstellung'),
      submenu: [
        {
          label: t('Erscheinungsbild'),
          submenu: [['system', 'System'], ['light', 'Hell'], ['dark', 'Dunkel']].map(([value, label]) => ({
            label: t(label), type: 'radio', checked: settings.theme === value,
            click: () => { settings.theme = value; applyTheme(); saveSettings(); send('menu', 'themeChanged'); },
          })),
        },
        { type: 'separator' },
        { label: t('Auf optimale Breite einrasten'), accelerator: 'CmdOrCtrl+Alt+0', click: snapToPerfectWidth },
        { type: 'separator' },
        { label: t('Vollbild'), role: 'togglefullscreen' },
        { label: t('Entwicklerwerkzeuge'), accelerator: 'CmdOrCtrl+Alt+I', role: 'toggleDevTools', visible: !app.isPackaged },
      ],
    },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

// MARK: Start ------------------------------------------------------------------------------------------

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on('second-instance', (_e, argv) => {
    if (mainWindow) { if (mainWindow.isMinimized()) mainWindow.restore(); mainWindow.focus(); }
    const file = argv.find(a => a.endsWith('.chemjournal'));
    if (file) { const exp = readExperimentFile(file); if (exp) send('open-file', exp); }
  });

  app.whenReady().then(() => {
    loadSettings();
    applyTheme();
    setupStorage();
    registerIPC();
    buildMenu();
    createWindow();
    startWatching();
    // Nur für automatische Tests: Skript, das das Fenster steuert und Bildschirmfotos macht
    if (process.env.CHEMJOURNAL_HOME && process.env.CHEMJOURNAL_TESTSCRIPT) {
      mainWindow.webContents.once('did-finish-load', () => require(process.env.CHEMJOURNAL_TESTSCRIPT)(mainWindow, { app, ipcMain }));
    }
    // Doppelklick auf eine .chemjournal-Datei
    const file = process.argv.find(a => a.endsWith('.chemjournal'));
    if (file) mainWindow.webContents.once('did-finish-load', () => { const exp = readExperimentFile(file); if (exp) send('open-file', exp); });
  });

  app.on('window-all-closed', () => { if (nmrServer) nmrServer.stop(); app.quit(); });
}
