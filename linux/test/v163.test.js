// Tests für ChemJournal Linux 1.6.3: Zotero-Bibliotheksintegration (read-only SQLite + Freigaben)
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { DatabaseSync } = require('node:sqlite');

const Zotero = require('../src/main/zotero');
const { AIChatManager } = require('../src/main/aichat');

test('1.6.3: Zotero read-only Suche, Sammlungsbaum & Freigaben-Persistenz', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'cj-zotero-'));
  try {
    const zDir = path.join(root, 'Zotero');
    const attDir = path.join(zDir, 'storage', 'ATT1');
    fs.mkdirSync(attDir, { recursive: true });
    const pdfPath = path.join(attDir, 'photocat_2025.pdf');
    fs.writeFileSync(pdfPath, '%PDF-1.4 mock');

    const db = new DatabaseSync(path.join(zDir, 'zotero.sqlite'));
    db.exec(`
      CREATE TABLE itemTypes (itemTypeID INT, typeName TEXT);
      INSERT INTO itemTypes VALUES (1, 'journalArticle'), (2, 'attachment'), (3, 'note');
      CREATE TABLE items (itemID INT, itemTypeID INT, key TEXT);
      INSERT INTO items VALUES (1, 1, 'PUB1'), (2, 1, 'PUB2'), (3, 1, 'DEL1'), (4, 2, 'ATT1');
      CREATE TABLE deletedItems (itemID INT);
      INSERT INTO deletedItems VALUES (3);
      CREATE TABLE fields (fieldID INT, fieldName TEXT);
      INSERT INTO fields VALUES (1, 'title'), (2, 'date'), (3, 'publicationTitle'), (4, 'DOI'), (5, 'abstractNote');
      CREATE TABLE itemDataValues (valueID INT, value TEXT);
      INSERT INTO itemDataValues VALUES
        (1, 'Photocatalytic Thianthrenation'), (2, '2025-04-12'), (3, 'J. Am. Chem. Soc.'), (4, '10.1021/test.001'), (5, 'Visible light aryl coupling'),
        (6, 'Olefin Metathesis Review'), (7, '2022'), (8, 'Chem. Rev.');
      CREATE TABLE itemData (itemID INT, fieldID INT, valueID INT);
      INSERT INTO itemData VALUES
        (1,1,1), (1,2,2), (1,3,3), (1,4,4), (1,5,5),
        (2,1,6), (2,2,7), (2,3,8), (3,1,6);
      CREATE TABLE creators (creatorID INT, firstName TEXT, lastName TEXT);
      INSERT INTO creators VALUES (1, 'Tobias', 'Ritter');
      CREATE TABLE itemCreators (itemID INT, creatorID INT, orderIndex INT);
      INSERT INTO itemCreators VALUES (1, 1, 0);
      CREATE TABLE tags (tagID INT, name TEXT);
      INSERT INTO tags VALUES (1, 'photoredox');
      CREATE TABLE itemTags (itemID INT, tagID INT);
      INSERT INTO itemTags VALUES (1, 1);
      CREATE TABLE collections (collectionID INT, collectionName TEXT, parentCollectionID INT, libraryID INT, key TEXT);
      INSERT INTO collections VALUES (10, 'Synthese', NULL, 1, 'COL_ROOT'), (11, 'Photokatalyse', 10, 1, 'COL_SUB');
      CREATE TABLE collectionItems (collectionID INT, itemID INT);
      INSERT INTO collectionItems VALUES (11, 1);
      CREATE TABLE itemAttachments (itemID INT, parentItemID INT, contentType TEXT, path TEXT);
      INSERT INTO itemAttachments VALUES (4, 1, 'application/pdf', 'storage:photocat_2025.pdf');
    `);
    db.close();

    assert.equal(Zotero.isValidLibrary(zDir), true);
    assert.deepEqual(Zotero.stats(zDir), { publications: 2, pdfs: 1, collections: 2 });

    const cols = Zotero.listCollections(zDir);
    assert.ok(cols.some(c => c.key === 'COL_SUB' && c.displayPath === 'Synthese / Photokatalyse'));

    const byAuthor = Zotero.searchPublications(zDir, { terms: ['Ritter'] });
    assert.equal(byAuthor.length, 1);
    assert.equal(byAuthor[0].doi, '10.1021/test.001');
    assert.deepEqual(byAuthor[0].pdfPaths, [pdfPath]);

    const scoped = Zotero.searchPublications(zDir, { terms: [], collectionKey: 'COL_ROOT' });
    assert.deepEqual(scoped.map(p => p.key), ['PUB1']);

    // Freigaben-Persistenz + natives Tool `zotero`
    const mgr = new AIChatManager({ getPath: () => root }, { getProjects: () => [] });
    mgr.saveSourceEntries('antigravity', [{ path: zDir, isEnabled: true, kind: 'zotero', collectionKey: 'COL_ROOT' }]);
    const srcScoped = mgr.loadSources('antigravity');
    assert.equal(srcScoped.folders.length, 0);
    assert.equal(srcScoped.zoteroLibraries.length, 1);

    const colJSON = await mgr.executeLabTool({ tool: 'zotero', action: 'collections' }, srcScoped);
    assert.ok(colJSON.includes('COL_SUB'));
    const hitJSON = await mgr.executeLabTool({ tool: 'zotero', terms: ['Thianthrenation'] }, srcScoped);
    assert.ok(hitJSON.includes('photocat_2025.pdf'));

    // Deaktivieren (# zotero-off:)
    mgr.saveSourceEntries('antigravity', [{ path: zDir, isEnabled: false, kind: 'zotero', collectionKey: null }]);
    const revoked = mgr.loadSources('antigravity');
    assert.equal(revoked.zoteroLibraries.length, 0);
    assert.equal(revoked.folders.length, 0);

    // Ganze Bibliothek -> storage/ wird mit freigegeben
    mgr.saveSourceEntries('antigravity', [{ path: zDir, isEnabled: true, kind: 'zotero', collectionKey: null }]);
    const full = mgr.loadSources('antigravity');
    assert.ok(full.folders.includes(fs.realpathSync(Zotero.storagePath(zDir))));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});
