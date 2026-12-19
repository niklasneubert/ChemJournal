// Tests für ChemJournal Linux 1.6.2: individuelle Rechte pro Agent (Claude Code, Codex, Antigravity)
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const os = require('os');
const path = require('path');
const fs = require('fs');

const {
  normalizeAgentCapabilities,
  buildAgentArguments,
  allowedImageRoots,
} = require('../src/main/aichat');

test('1.6.2: Individuelle Rechte-Defaults & Normalisierung pro Agent', () => {
  for (const id of ['claudeCode', 'codex', 'antigravity']) {
    const c = normalizeAgentCapabilities(id, {}, false);
    assert.deepEqual(c, { sharedFiles: true, labTools: true, allowShell: false, inlineImages: true });
  }
  // Legacy-Schalter gilt nur als Fallback für Antigravity
  assert.equal(normalizeAgentCapabilities('antigravity', {}, true).allowShell, true);
  assert.equal(normalizeAgentCapabilities('claudeCode', {}, true).allowShell, false);
  assert.equal(normalizeAgentCapabilities('codex', {}, true).allowShell, false);

  // Explizite Überschreibungen bleiben getrennt
  const custom = {
    claudeCode: { allowShell: true, labTools: false },
    codex: { inlineImages: false },
    antigravity: { allowShell: false },
  };
  assert.deepEqual(normalizeAgentCapabilities('claudeCode', custom, true), {
    sharedFiles: true, labTools: false, allowShell: true, inlineImages: true,
  });
  assert.deepEqual(normalizeAgentCapabilities('codex', custom, true), {
    sharedFiles: true, labTools: true, allowShell: false, inlineImages: false,
  });
  assert.deepEqual(normalizeAgentCapabilities('antigravity', custom, true), {
    sharedFiles: true, labTools: true, allowShell: false, inlineImages: true,
  });
});

test('1.6.2: CLI-Argumente für Claude Code & Codex (Freigaben + Shell Opt-in)', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-caps-'));
  try {
    // Claude Code: ohne Ordner -> --tools ""
    const claudeNone = buildAgentArguments({ agentId: 'claudeCode', prompt: 'Hi', workDirectory: dir, folders: [], allowShellForSharedFiles: true }).args;
    assert.equal(claudeNone[claudeNone.indexOf('--tools') + 1], '');
    assert.equal(claudeNone.includes('--add-dir'), false);

    // Claude Code: mit Ordner, ohne Shell -> Read,Glob,Grep + --add-dir
    const claudeRead = buildAgentArguments({ agentId: 'claudeCode', prompt: 'Hi', workDirectory: dir, folders: [dir], allowShellForSharedFiles: false }).args;
    assert.equal(claudeRead[claudeRead.indexOf('--tools') + 1], 'Read,Glob,Grep');
    assert.ok(claudeRead.includes('--add-dir'));
    assert.ok(claudeRead.includes(dir));
    assert.equal(claudeRead.includes('--disallowedTools'), false);

    // Claude Code: mit Ordner + Shell -> Bash + --disallowedTools
    const claudeShell = buildAgentArguments({ agentId: 'claudeCode', prompt: 'Hi', workDirectory: dir, folders: [dir], allowShellForSharedFiles: true }).args;
    assert.equal(claudeShell[claudeShell.indexOf('--tools') + 1], 'Read,Glob,Grep,Bash');
    const denied = claudeShell[claudeShell.indexOf('--disallowedTools') + 1];
    assert.ok(denied.includes('Bash(rm:*)'));
    assert.ok(denied.includes('Bash(sudo:*)'));

    // Codex: ohne Shell -> read-only + shell_tool deaktiviert
    const codexRead = buildAgentArguments({ agentId: 'codex', prompt: 'Hi', workDirectory: dir, folders: [dir], allowShellForSharedFiles: false }).args;
    assert.ok(codexRead.includes('shell_tool'));
    assert.equal(codexRead[codexRead.indexOf('--sandbox') + 1], 'read-only');
    assert.ok(codexRead.includes('--add-dir'));

    // Codex: mit Shell -> workspace-write + shell_tool aktiv, browser/computer_use weiterhin aus
    const codexShell = buildAgentArguments({ agentId: 'codex', prompt: 'Hi', workDirectory: dir, folders: [dir], allowShellForSharedFiles: true }).args;
    assert.equal(codexShell.includes('shell_tool'), false);
    assert.ok(codexShell.includes('computer_use'));
    assert.equal(codexShell[codexShell.indexOf('--sandbox') + 1], 'workspace-write');
    assert.ok(codexShell.includes('--add-dir'));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('1.6.2: allowedImageRoots respektiert inlineImages & enthält ~/.claude und ~/.codex', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-imgroots-'));
  try {
    const sf = path.join(dir, 'Freigaben.txt');
    assert.deepEqual(allowedImageRoots(dir, sf, false), []);
    const roots = allowedImageRoots(dir, sf, true);
    assert.ok(roots.some(r => r.endsWith('.claude')));
    assert.ok(roots.some(r => r.endsWith('.codex')));
    assert.ok(roots.some(r => r.includes('antigravity')));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('1.6.2: Freigaben-Einträge unterstützen Zulassen & Entziehen (# off:)', () => {
  const { AIChatManager } = require('../src/main/aichat');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-sources-'));
  try {
    const fA = path.join(dir, 'OrdnerA');
    const fB = path.join(dir, 'OrdnerB');
    fs.mkdirSync(fA);
    fs.mkdirSync(fB);
    const mgr = new AIChatManager({ getPath: () => dir }, {});
    const saved = mgr.saveSourceEntries('claudeCode', [
      { path: fA, isEnabled: true },
      { path: fB, isEnabled: false },
    ]);
    assert.equal(saved.length, 2);
    assert.equal(saved[0].isEnabled, true);
    assert.equal(saved[1].isEnabled, false);
    const active = mgr.loadSources('claudeCode');
    assert.deepEqual(active.folders, [fs.realpathSync(fA)]);
    if (active.copies) fs.rmSync(active.copies, { recursive: true, force: true });
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
