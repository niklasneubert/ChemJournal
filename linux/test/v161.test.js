// Automatisierte Tests für alle Funktionen von ChemJournal Linux 1.2.3 → 1.6.1.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');

const { Units } = require('../src/shared/units');
const { Analysis } = require('../src/shared/analysis');
const { CVTrace } = require('../src/shared/cv');
const { SternVolmer } = require('../src/shared/sternvolmer');
const { DuplicationField } = require('../src/shared/duplication');
const { generatePDFHTML } = require('../src/shared/pdfhtml');
const { ChatMarkdown } = require('../src/shared/chatmarkdown');
const { normalizeProjects, nowRef, refToDate, uuid } = require('../src/main/model');
const { JournalHistory } = require('../src/main/history');
const { readInventoryFile, buildIndex } = require('../src/main/inventory');
const { LocalNMRServer } = require('../src/main/nmr');
const {
  readInstructionsForSources,
  buildAgentArguments,
  validateImagePath,
  parseLabToolCall,
} = require('../src/main/aichat');

test('UV/Vis Konzentrationseinheiten (mol/L, mM, µM)', () => {
  const mM = Units.unit('concentration', 'mM');
  const uM = Units.unit('concentration', 'µM');
  assert.equal(Units.toBase('2.5', mM, 'concentration'), '0.0025');
  assert.equal(Units.display('0.0025', mM, 'concentration'), '2.5');
  assert.equal(Units.toBase('100', uM, 'concentration'), '0.0001');
  assert.equal(Units.display('1e-4', uM, 'concentration'), '100');
  const entry = Analysis.newEntry('uvVis', { solvent: 'MeCN', concentration: '0.001', pathLength: '1', lambdaMax: '320', absorbance: '1.2' });
  assert.match(Analysis.summary(entry, { uvVisConcentrationUnit: mM }), /c = 1 mM/);
  assert.equal(Analysis.results(entry).length, 1);
});

test('Cyclovoltammetrie (CV): Peak-Ergebnisse und SVG-Grafik', () => {
  const trace = CVTrace.parse('-0.5, -1.2\n0.0, 0.3\n0.5, 5.4\n1.0, 2.1\n\n1.0, 1.8\n0.0, -3.2');
  assert.equal(trace.count, 6);
  assert.equal(trace.segments.length, 2);
  const svg = CVTrace.svg(trace);
  assert.match(svg, /<svg/);
  const peaks = CVTrace.peakResults(k => ({ epa: '0.50', epc: '0.40', ipa: '10', ipc: '-5' }[k] || ''));
  assert.ok(peaks.some(r => r.label.includes('ΔEp') && r.value.includes('100')));
  assert.ok(peaks.some(r => r.label === '|ipa/ipc|'));
});

test('Stern–Volmer-Analyse: Fit, Validierung und SVG', () => {
  const bad = SternVolmer.fit('1 100\n2 50', 'mM');
  assert.equal(bad.ok, false);
  const ok = SternVolmer.fit('0 100\n1 50\n2 33.3333', 'mM', '100');
  assert.equal(ok.ok, true);
  assert.ok(ok.ksv > 900 && ok.ksv < 1100);
  assert.ok(ok.r2 > 0.999);
  assert.ok(ok.kq > 9e9 && ok.kq < 1.1e10);
  assert.match(SternVolmer.svg(ok), /<svg/);
});

test('Mehrstufige Analytik-Hierarchie und neue Methoden', () => {
  for (const m of ['extraction', 'hplc', 'cv', 'sternVolmer', 'fluorescence']) {
    assert.ok(Analysis.METHODS.includes(m), `Methode fehlt: ${m}`);
  }
  const a = Analysis.newEntry('nmr');
  const b = { ...Analysis.newEntry('tlc'), parentID: a.id };
  const c = { ...Analysis.newEntry('column'), parentID: b.id };
  const norm = Analysis.normalizedHierarchy([a, b, c]);
  assert.equal(Analysis.nestingDepth(norm, a.id), 0);
  assert.equal(Analysis.nestingDepth(norm, b.id), 1);
  assert.equal(Analysis.nestingDepth(norm, c.id), 2);
  assert.equal(Analysis.branchIds(norm, a.id).size, 3);
  const orphan = Analysis.normalizedHierarchy([c]);
  assert.equal(orphan[0].parentID, undefined);
});

test('Gezieltes Duplizieren (Standard-Auswahl + ID-Remapping)', () => {
  const chemId = uuid();
  const exp = {
    id: uuid(), title: 'Test', summary: 'Kurz', isMarked: true, tags: ['kat'],
    stages: [{
      id: uuid(), title: 'Stufe 1', sourceURL: 'doi:10.1', summary: 'S', procedure: 'P', observation: 'O',
      chemicals: [{ id: chemId, name: 'A', isAdded: true }],
      yieldProducts: [{ id: uuid(), name: 'Prod', referenceChemicalID: chemId }],
      analyses: [Analysis.newEntry('nmr')],
      analysisFiles: [], isExpanded: true, createdAt: nowRef(),
    }],
    createdAt: nowRef(), updatedAt: nowRef(),
  };
  const def = DuplicationField.defaultSelection();
  assert.equal(def.observation, false);
  assert.equal(def.yield, false);
  assert.equal(def.analyses, false);
  const copy = DuplicationField.applyDuplication(exp, def, { uuid, nowRef });
  assert.equal(copy.title, 'Test (Kopie)');
  assert.equal(copy.stages[0].chemicals.length, 1);
  assert.equal(copy.stages[0].chemicals[0].isAdded, false);
  assert.equal(copy.stages[0].observation, '');
  assert.equal(copy.stages[0].yieldProducts.length, 0);
  assert.equal(copy.stages[0].analyses.length, 0);
});

test('PDF-Export: CV-SVG, Stern–Volmer-SVG und Batch-Export mit Projektnamen', () => {
  const cv = Analysis.newEntry('cv', { trace: '-0.5 0\n0.5 10\n-0.5 -5' });
  const sv = Analysis.newEntry('sternVolmer', { data: '0 100\n1 50', quencherUnit: 'mM' });
  const exp1 = { id: uuid(), title: 'A1', summary: '', createdAt: nowRef(), updatedAt: nowRef(), stages: [{ id: uuid(), title: 'S1', sourceURL: '', summary: '', procedure: '', observation: '', chemicals: [], yieldProducts: [], analyses: [cv, sv], analysisFiles: [], isExpanded: true, createdAt: nowRef() }] };
  const exp2 = { id: uuid(), title: 'A2', summary: '', createdAt: nowRef(), updatedAt: nowRef(), stages: [] };
  const htmlDoc = generatePDFHTML([{ experiment: exp1, project: 'Proj Alpha' }, { experiment: exp2, project: 'Proj Beta' }], '', refToDate);
  assert.match(htmlDoc, /Proj Alpha/);
  assert.match(htmlDoc, /Proj Beta/);
  assert.match(htmlDoc, /cv-graphic/);
  assert.match(htmlDoc, /sv-graphic/);
});

test('Modell & Backups: Lager, isAdded, Projekt-Inventory und Monatssicherung', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-linux-backup-'));
  try {
    const journalFile = path.join(dir, 'ChemJournalData.json');
    const projects = normalizeProjects([{
      id: uuid(), title: 'P', isExpanded: true,
      inventory: { file: '/tmp/lager.csv', sheet: 'lager.csv', headerRow: 1, cas: { index: 0, name: 'CAS' }, location: { index: 1, name: 'Lager' } },
      experiments: [{
        id: uuid(), title: 'E', summary: '', createdAt: nowRef(), updatedAt: nowRef(), isMarked: false, tags: [],
        stages: [{ id: uuid(), title: 'S', sourceURL: '', summary: '', procedure: '', observation: '', chemicals: [{ id: uuid(), name: 'H2O', storage: 'Schrank A', isAdded: true }], yieldProducts: [], analyses: [], analysisFiles: [], isExpanded: true, createdAt: nowRef() }],
      }],
    }]);
    assert.equal(projects[0].inventory.file, '/tmp/lager.csv');
    assert.equal(projects[0].experiments[0].stages[0].chemicals[0].storage, 'Schrank A');
    assert.equal(projects[0].experiments[0].stages[0].chemicals[0].isAdded, true);

    fs.writeFileSync(journalFile, JSON.stringify(projects));
    const hist = new JournalHistory(path.join(dir, 'Versionen'), path.join(dir, 'Backups'));
    hist.dailyBackup(journalFile, new Date('2026-11-15T12:00:00Z'));
    assert.ok(fs.existsSync(path.join(dir, 'Backups', 'ChemJournal-Monat-2026-11.json.gz')));
    hist.dailyBackup(journalFile, new Date('2026-12-19T12:00:00Z'));
    assert.ok(fs.existsSync(path.join(dir, 'Backups', 'ChemJournal-Monat-2026-12.json.gz')));
    assert.equal(fs.existsSync(path.join(dir, 'Backups', 'ChemJournal-Monat-2026-11.json.gz')), false);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('Lagerliste CSV/TSV einlesen und per CAS nachschlagen', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-inv-'));
  try {
    const csv = path.join(dir, 'lager.csv');
    fs.writeFileSync(csv, 'CAS;Lager\n64-17-5;Schrank B2\n64-17-5;Abzug 1\n67-56-1;Schrank A1\n');
    const table = readInventoryFile(csv);
    const idx = buildIndex(table, { headerRow: 1, cas: { index: 0, name: 'CAS' }, location: { index: 1, name: 'Lager' } });
    assert.deepEqual(idx.get('64-17-5'), ['Schrank B2', 'Abzug 1']);
    assert.deepEqual(idx.get('67-56-1'), ['Schrank A1']);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('KI-Chat 1.6.1: Shell-Toggle, Permissions, Inline-Bilder und Shift+Enter', () => {
  const off = readInstructionsForSources({ folders: ['/tmp'], question: 'NMR', allowShellForSharedFiles: false });
  assert.ok(off.includes('Benutze dafür keine Shell, kein run_command und kein Python.'));
  const on = readInstructionsForSources({ folders: ['/tmp'], question: 'NMR', allowShellForSharedFiles: true });
  assert.ok(!on.includes('Benutze dafür keine Shell, kein run_command und kein Python.'));
  assert.ok(on.includes('fid/1r'));
  assert.ok(on.includes('ChemJournal-JSON-Protokoll'));

  const argsOff = buildAgentArguments({ agentId: 'antigravity', prompt: 'Hi', workDirectory: '/tmp', folders: ['/tmp'], allowShellForSharedFiles: false }).args;
  assert.equal(argsOff[argsOff.indexOf('--mode') + 1], 'plan');
  const argsOn = buildAgentArguments({ agentId: 'antigravity', prompt: 'Hi', workDirectory: '/tmp', folders: ['/tmp'], allowShellForSharedFiles: true }).args;
  assert.ok(argsOn.includes('--sandbox'));
  assert.equal(argsOn[argsOn.indexOf('--mode') + 1], 'auto');
  const settings = JSON.parse(argsOn[argsOn.indexOf('--settings') + 1]);
  assert.ok(settings.permissions.allow.includes('command(*)'));
  assert.ok(settings.permissions.deny.includes('command(rm)'));

  assert.equal(ChatMarkdown.resolveComposerKey({ key: 'Enter', shiftKey: true }), 'newline');
  assert.equal(ChatMarkdown.resolveComposerKey({ key: 'Enter', altKey: true }), 'newline');
  assert.equal(ChatMarkdown.resolveComposerKey({ key: 'Enter', shiftKey: false }), 'send');
  assert.equal(ChatMarkdown.resolveComposerKey({ key: 'Enter', isComposing: true }), 'pass');

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-chat-img-'));
  const outDir = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-chat-out-'));
  try {
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=', 'base64');
    const imgPath = path.join(dir, 'tge_24_2_full_1H_NMR.png');
    const txtPath = path.join(dir, 'secret.txt');
    const outsidePng = path.join(outDir, 'out.png');
    fs.writeFileSync(imgPath, png);
    fs.writeFileSync(txtPath, 'nope');
    fs.writeFileSync(outsidePng, png);
    assert.ok(validateImagePath(imgPath, [dir]));
    assert.equal(validateImagePath(txtPath, [dir]), null);
    assert.equal(validateImagePath(outsidePng, [dir]), null);
    const html = ChatMarkdown.render(`![Plot](${imgPath})\n\`\`\`\n![Code](${imgPath})\n\`\`\``, tgt => {
      const info = validateImagePath(tgt, [dir]);
      return info ? { dataURI: 'data:image/png;base64,AA==', path: info.path } : null;
    });
    assert.match(html, /<img class="chat-image" src="data:image\/png;base64,AA=="/);
    assert.ok(!html.includes('tge<em>24</em>'));
    assert.ok(html.includes('![Code]('));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(outDir, { recursive: true, force: true });
  }

  assert.equal(parseLabToolCall('{"chemjournal":"T1","tool":"calculator","text":"2+2"}', 'T1').tool, 'calculator');
  assert.equal(parseLabToolCall('{"chemjournal":"BAD","tool":"calculator","text":"2+2"}', 'T1'), null);
});

test('Offline-NMR-Server findet gebündeltes NMRSimulator-Backend', () => {
  const server = new LocalNMRServer(null);
  const root = server.resolveNMRRoot();
  assert.ok(root && fs.existsSync(path.join(root, 'backend', 'standalone_server.py')));
});
