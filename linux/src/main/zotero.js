// Schreibgeschützter, 100 % lokaler Zugriff auf eine Zotero-Bibliothek (zotero.sqlite + storage/).
// Entspricht ZoteroLibrary.swift (macOS). Öffnet niemals die Live-Datenbank direkt, sondern erstellt
// pro Abfrage einen temporären Snapshot (inkl. -wal / -shm) mit readOnly: true.
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');

function getDatabaseSync() {
  const mod = require('node:sqlite');
  return mod.DatabaseSync;
}

function defaultDirectory() {
  return path.join(os.homedir(), 'Zotero');
}

function databasePath(dir) {
  return path.join(dir, 'zotero.sqlite');
}

function storagePath(dir) {
  return path.join(dir, 'storage');
}

function isValidLibrary(dir) {
  if (!dir) return false;
  try {
    fs.accessSync(databasePath(dir), fs.constants.R_OK);
    return true;
  } catch (_) {
    return false;
  }
}

function withReadOnlyDB(dir, fn) {
  if (!isValidLibrary(dir)) {
    throw new Error(`Keine Zotero-Datenbank (zotero.sqlite) gefunden unter: ${dir}`);
  }
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ChemJournal-Zotero-'));
  let db = null;
  try {
    for (const suffix of ['', '-wal', '-shm']) {
      const src = path.join(dir, 'zotero.sqlite' + suffix);
      if (fs.existsSync(src)) fs.copyFileSync(src, path.join(tmp, 'zotero.sqlite' + suffix));
    }
    const DatabaseSync = getDatabaseSync();
    db = new DatabaseSync(path.join(tmp, 'zotero.sqlite'), { readOnly: true });
    return fn(db);
  } finally {
    if (db) { try { db.close(); } catch (_) { /* skip */ } }
    try { fs.rmSync(tmp, { recursive: true, force: true }); } catch (_) { /* skip */ }
  }
}

function resolveAttachmentPath(rawPath, attKey, storageDir) {
  if (!rawPath) return null;
  if (rawPath.startsWith('storage:')) {
    const filename = rawPath.slice('storage:'.length);
    return filename ? path.join(storageDir, attKey, filename) : null;
  }
  if (rawPath.startsWith('/')) return rawPath;
  return null;
}

function extractYear(rawDate) {
  if (!rawDate) return null;
  const m = String(rawDate).match(/\b(19|20)\d{2}\b/);
  return m ? m[0] : null;
}

function itemIDsInCollectionTree(db, rootKey) {
  const rows = db.prepare('SELECT collectionID, key, parentCollectionID FROM collections').all();
  const children = new Map();
  let rootID = null;
  for (const r of rows) {
    if (r.key === rootKey) rootID = r.collectionID;
    if (r.parentCollectionID != null) {
      if (!children.has(r.parentCollectionID)) children.set(r.parentCollectionID, []);
      children.get(r.parentCollectionID).push(r.collectionID);
    }
  }
  if (rootID == null) return new Set();
  const colIDs = new Set([rootID]);
  const stack = [rootID];
  while (stack.length) {
    const cur = stack.pop();
    for (const ch of (children.get(cur) || [])) {
      if (!colIDs.has(ch)) { colIDs.add(ch); stack.push(ch); }
    }
  }
  const placeholders = [...colIDs].map(() => '?').join(',');
  const items = new Set();
  for (const r of db.prepare(`SELECT itemID FROM collectionItems WHERE collectionID IN (${placeholders})`).all(...colIDs)) {
    items.add(r.itemID);
  }
  return items;
}

function stats(dir) {
  return withReadOnlyDB(dir, db => {
    const publications = db.prepare(`
      SELECT COUNT(*) AS n FROM items i
      JOIN itemTypes it ON it.itemTypeID = i.itemTypeID
      WHERE i.itemID NOT IN (SELECT itemID FROM deletedItems)
        AND it.typeName NOT IN ('attachment', 'note', 'annotation')
    `).get().n;
    const pdfs = db.prepare(`
      SELECT COUNT(*) AS n FROM itemAttachments ia
      JOIN items i ON i.itemID = ia.itemID
      WHERE ia.contentType = 'application/pdf'
        AND i.itemID NOT IN (SELECT itemID FROM deletedItems)
    `).get().n;
    const collections = db.prepare('SELECT COUNT(*) AS n FROM collections').get().n;
    return { publications: Number(publications), pdfs: Number(pdfs), collections: Number(collections) };
  });
}

function listCollections(dir) {
  return withReadOnlyDB(dir, db => {
    const rows = db.prepare(`
      SELECT c.collectionID, c.key, c.collectionName, c.parentCollectionID, c.libraryID,
             (SELECT COUNT(*) FROM collectionItems ci
              JOIN items i ON i.itemID = ci.itemID
              WHERE ci.collectionID = c.collectionID
                AND i.itemID NOT IN (SELECT itemID FROM deletedItems)) AS itemCount
      FROM collections c
      ORDER BY c.collectionName COLLATE NOCASE
    `).all();
    const byID = new Map(rows.map(r => [r.collectionID, r]));
    const fullPath = r => {
      const parts = [r.collectionName];
      const seen = new Set([r.collectionID]);
      let pid = r.parentCollectionID;
      while (pid != null && byID.has(pid) && !seen.has(pid)) {
        seen.add(pid);
        const p = byID.get(pid);
        parts.push(p.collectionName);
        pid = p.parentCollectionID;
      }
      return parts.reverse().join(' / ');
    };
    return rows.map(r => ({
      key: r.key,
      name: r.collectionName,
      parentKey: r.parentCollectionID != null && byID.has(r.parentCollectionID) ? byID.get(r.parentCollectionID).key : null,
      libraryID: Number(r.libraryID),
      itemCount: Number(r.itemCount),
      displayPath: fullPath(r),
    })).sort((a, b) => a.displayPath.localeCompare(b.displayPath, 'de', { sensitivity: 'base' }));
  });
}

function searchPublications(dir, { terms = [], collectionKey = null, limit = 25 } = {}) {
  const cleanTerms = (terms || [])
    .flatMap(t => String(t || '').split(/\s+/))
    .map(t => t.trim().toLowerCase())
    .filter(t => t.length >= 2);
  return withReadOnlyDB(dir, db => {
    const allowed = collectionKey ? itemIDsInCollectionTree(db, collectionKey) : null;
    const itemKeys = new Map();
    for (const r of db.prepare(`
      SELECT i.itemID, i.key FROM items i
      JOIN itemTypes it ON it.itemTypeID = i.itemTypeID
      WHERE i.itemID NOT IN (SELECT itemID FROM deletedItems)
        AND it.typeName NOT IN ('attachment', 'note', 'annotation')
    `).all()) {
      if (!allowed || allowed.has(r.itemID)) itemKeys.set(r.itemID, r.key);
    }
    if (!itemKeys.size) return [];

    const fieldsByItem = new Map();
    for (const r of db.prepare(`
      SELECT id.itemID, f.fieldName, idv.value
      FROM itemData id
      JOIN fields f ON f.fieldID = id.fieldID
      JOIN itemDataValues idv ON idv.valueID = id.valueID
      WHERE f.fieldName IN ('title', 'abstractNote', 'date', 'publicationTitle', 'journalAbbreviation', 'DOI', 'volume', 'pages', 'url')
    `).all()) {
      if (!itemKeys.has(r.itemID)) continue;
      if (!fieldsByItem.has(r.itemID)) fieldsByItem.set(r.itemID, {});
      fieldsByItem.get(r.itemID)[r.fieldName] = r.value || '';
    }

    const authorsByItem = new Map();
    for (const r of db.prepare(`
      SELECT ic.itemID, c.firstName, c.lastName
      FROM itemCreators ic
      JOIN creators c ON c.creatorID = ic.creatorID
      ORDER BY ic.itemID, ic.orderIndex
    `).all()) {
      if (!itemKeys.has(r.itemID)) continue;
      const full = [r.firstName, r.lastName].filter(Boolean).join(' ').trim();
      if (!full) continue;
      if (!authorsByItem.has(r.itemID)) authorsByItem.set(r.itemID, []);
      authorsByItem.get(r.itemID).push(full);
    }

    const tagsByItem = new Map();
    for (const r of db.prepare('SELECT it.itemID, t.name FROM itemTags it JOIN tags t ON t.tagID = it.tagID').all()) {
      if (!itemKeys.has(r.itemID)) continue;
      if (!tagsByItem.has(r.itemID)) tagsByItem.set(r.itemID, []);
      tagsByItem.get(r.itemID).push(r.name);
    }

    const colsByItem = new Map();
    for (const r of db.prepare('SELECT ci.itemID, c.collectionName FROM collectionItems ci JOIN collections c ON c.collectionID = ci.collectionID').all()) {
      if (!itemKeys.has(r.itemID)) continue;
      if (!colsByItem.has(r.itemID)) colsByItem.set(r.itemID, []);
      colsByItem.get(r.itemID).push(r.collectionName);
    }

    const storageDir = storagePath(dir);
    const pdfsByItem = new Map();
    for (const r of db.prepare(`
      SELECT ia.parentItemID, ai.key, ia.path
      FROM itemAttachments ia
      JOIN items ai ON ai.itemID = ia.itemID
      WHERE ia.contentType = 'application/pdf'
        AND ia.parentItemID IS NOT NULL
        AND ai.itemID NOT IN (SELECT itemID FROM deletedItems)
    `).all()) {
      if (!itemKeys.has(r.parentItemID)) continue;
      const resolved = resolveAttachmentPath(r.path, r.key, storageDir);
      if (resolved && fs.existsSync(resolved)) {
        if (!pdfsByItem.has(r.parentItemID)) pdfsByItem.set(r.parentItemID, []);
        pdfsByItem.get(r.parentItemID).push(resolved);
      }
    }

    const scored = [];
    for (const [id, key] of itemKeys.entries()) {
      const f = fieldsByItem.get(id) || {};
      const title = f.title || '';
      const authors = authorsByItem.get(id) || [];
      const year = extractYear(f.date);
      const journal = f.publicationTitle || f.journalAbbreviation || null;
      const doi = f.DOI || null;
      const abstractNote = f.abstractNote ? String(f.abstractNote).slice(0, 600) : null;
      const tags = tagsByItem.get(id) || [];
      const collections = colsByItem.get(id) || [];
      const pdfPaths = pdfsByItem.get(id) || [];

      let score = 0;
      if (!cleanTerms.length) {
        score = pdfPaths.length ? 2 : 1;
      } else {
        const titleL = title.toLowerCase();
        const authorsL = authors.join(' ').toLowerCase();
        const doiL = (doi || '').toLowerCase();
        const journalL = (journal || '').toLowerCase();
        const tagsL = tags.join(' ').toLowerCase();
        const colsL = collections.join(' ').toLowerCase();
        const absL = (abstractNote || '').toLowerCase();
        const pdfL = pdfPaths.join(' ').toLowerCase();
        for (const term of cleanTerms) {
          if (titleL.includes(term)) score += 8;
          if (doiL.includes(term)) score += 10;
          if (authorsL.includes(term)) score += 6;
          if (tagsL.includes(term)) score += 5;
          if (colsL.includes(term)) score += 4;
          if (journalL.includes(term)) score += 3;
          if (year === term) score += 3;
          if (pdfL.includes(term)) score += 2;
          if (absL.includes(term)) score += 2;
        }
        if (score === 0) continue;
        if (pdfPaths.length) score += 1;
      }
      scored.push({
        score,
        pub: {
          key, title: title || '(ohne Titel)', authors: authors.slice(0, 12),
          year, journal, volume: f.volume || null, pages: f.pages || null,
          doi, abstractNote, tags, collections, pdfPaths,
        },
      });
    }
    scored.sort((a, b) => (b.score - a.score) || String(b.pub.year || '').localeCompare(String(a.pub.year || '')));
    return scored.slice(0, Math.max(1, limit)).map(x => x.pub);
  });
}

function pdfPaths(dir, { collectionKey = null } = {}) {
  return withReadOnlyDB(dir, db => {
    const allowed = collectionKey ? itemIDsInCollectionTree(db, collectionKey) : null;
    const storageDir = storagePath(dir);
    const out = [];
    const seen = new Set();
    for (const r of db.prepare(`
      SELECT ia.parentItemID, ai.key, ia.path
      FROM itemAttachments ia
      JOIN items ai ON ai.itemID = ia.itemID
      WHERE ia.contentType = 'application/pdf'
        AND ai.itemID NOT IN (SELECT itemID FROM deletedItems)
    `).all()) {
      if (allowed && !allowed.has(r.parentItemID)) continue;
      const resolved = resolveAttachmentPath(r.path, r.key, storageDir);
      if (resolved && fs.existsSync(resolved) && !seen.has(resolved)) {
        seen.add(resolved);
        out.push(resolved);
      }
    }
    return out;
  });
}

module.exports = {
  defaultDirectory, databasePath, storagePath, isValidLibrary,
  stats, listCollections, searchPublications, pdfPaths,
};
