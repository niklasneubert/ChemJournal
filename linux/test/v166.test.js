'use strict';
const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { JournalHistory } = require('../src/main/history');
const { EN, t, setLanguage } = require('../src/shared/i18n');

function tmpDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'cj-v166-'));
}

describe('v1.6.6 GFS backups, blob deduplication, compression & EN i18n', () => {
  it('deduplicates embedded images into BackupBlobs and compresses backups to .json.gz', () => {
    const dir = tmpDir();
    try {
      const history = new JournalHistory(path.join(dir, 'Versionen'), path.join(dir, 'Backups'));
      const fakeImg = Buffer.alloc(32000, 42).toString('base64');
      const now = new Date('2026-12-20T12:00:00Z');
      let rawSum = 0;
      let newestProjects = null;

      for (let i = 0; i < 3; i++) {
        const projects = [{
          id: `p-${i}`,
          title: `Tag ${i}`,
          experiments: [{
            id: `e-${i}`,
            title: `Ansatz ${i}`,
            stages: [{ id: `s-${i}`, title: 'Stufe 1', reactionImageData: fakeImg }],
          }],
        }];
        if (i === 0) newestProjects = projects;
        const data = Buffer.from(JSON.stringify(projects));
        rawSum += data.length;
        const d = new Date(now.getTime() - i * 86400 * 1000);
        const name = `ChemJournal-${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}.json`;
        fs.mkdirSync(history.backupsDirectory, { recursive: true });
        fs.writeFileSync(path.join(history.backupsDirectory, name), data);
      }

      const res = history.compactExistingStorage(now);
      assert.equal(res.migratedBackups, 3);
      assert.ok(res.freedBytes > rawSum / 2);

      // Only 1 unique image blob stored!
      const blobs = fs.readdirSync(history.blobsDirectory).filter(f => f.endsWith('.bin'));
      assert.equal(blobs.length, 1);

      // All backups are compressed and restore exact original image bytes
      for (const b of history.backups()) {
        assert.ok(b.url.endsWith('.json.gz'));
        const loaded = history.loadBackup(b.url);
        assert.ok(Array.isArray(loaded));
        assert.equal(loaded[0].experiments[0].stages[0].reactionImageData, fakeImg);
      }

      // Duplicate unchanged daily backup skipped
      const journal = path.join(dir, 'ChemJournalData.json');
      fs.writeFileSync(journal, JSON.stringify(newestProjects));
      assert.equal(history.dailyBackup(journal, new Date(now.getTime() + 86400 * 1000)), null);

      // GC keeps referenced blob and deletes orphan
      const orphan = path.join(history.blobsDirectory, 'deadbeefdeadbeefdeadbeef.bin');
      fs.writeFileSync(orphan, Buffer.from([1, 2, 3, 4]));
      const freed = history.garbageCollectBlobs();
      assert.equal(freed, 4);
      assert.equal(fs.existsSync(orphan), false);
      assert.equal(fs.existsSync(path.join(history.blobsDirectory, blobs[0])), true);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('applies GFS retention across 45 days (short-term daily, medium weekly, long-term monthly)', () => {
    const dir = tmpDir();
    try {
      const history = new JournalHistory(path.join(dir, 'Versionen'), path.join(dir, 'Backups'));
      const journal = path.join(dir, 'ChemJournalData.json');
      const start = new Date('2026-10-01T12:00:00Z');
      for (let i = 0; i < 45; i++) {
        fs.writeFileSync(journal, JSON.stringify([{ id: 'p', title: `D${i}`, experiments: [] }]));
        history.dailyBackup(journal, new Date(start.getTime() + i * 86400 * 1000));
      }
      const daily = history.backups().map(b => path.basename(b.url)).filter(n => /^ChemJournal-\d{4}-\d{2}-\d{2}\.json(\.gz)?$/.test(n));
      assert.ok(daily.length < 20, `expected < 20 backups, got ${daily.length}`);
      assert.ok(daily.length >= 10, `expected >= 10 GFS backups, got ${daily.length}`);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('translates key v1.6.2–v1.6.6 strings to English', () => {
    setLanguage('en');
    try {
      assert.equal(t('Freigaben verwalten'), 'Manage shares');
      assert.equal(t('PDF-Vorschau & Reihenfolge'), 'PDF Preview & Order');
      assert.equal(t('UV/Vis-Spektrum'), 'UV/Vis spectrum');
      assert.equal(t('Messdatei (.txt / .csv) verknüpfen'), 'Attach data file (.txt / .csv)');
      assert.equal(t('Alle Sammlungen'), 'All collections');
      assert.ok(Object.keys(EN).length >= 700);
    } finally {
      setLanguage('de');
    }
  });
});
