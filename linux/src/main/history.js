// Versionsverlauf pro Ansatz und gestaffelte Backups (GFS + gzip + Bild-Deduplizierung)
// – entspricht Services/JournalHistory.swift & Services/BackupCompression.swift.
//
//   Versionen/<Ansatz-UUID>/index.json
//   Versionen/<Ansatz-UUID>/2026-10-23T14-05-00.000Z.json.gz
//   Backups/ChemJournal-2026-10-23.json.gz
//   BackupBlobs/<sha256-24>.bin
'use strict';
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const zlib = require('zlib');
const { canonicalJSON, isoNoMs, experimentToISO, experimentFromISO, deepEqual } = require('./model');

const DAY = 86400 * 1000;
const BLOB_PREFIX = 'cjblob:';
const BLOB_FIELD_KEYS = new Set(['reactionImageData']);

class BackupBlobStore {
  constructor(directory) {
    this.directory = directory;
  }

  blobPath(id) {
    return path.join(this.directory, `${id}.bin`);
  }

  storeBase64(b64) {
    try {
      const binary = Buffer.from(b64, 'base64');
      if (!binary.length) return null;
      const id = crypto.createHash('sha256').update(binary).digest().subarray(0, 12).toString('hex');
      const target = this.blobPath(id);
      if (!fs.existsSync(target)) {
        writeAtomic(target, binary);
      }
      return BLOB_PREFIX + id;
    } catch (_e) {
      return null;
    }
  }

  loadBase64(id) {
    try {
      const binary = fs.readFileSync(this.blobPath(id));
      return binary.length ? binary.toString('base64') : null;
    } catch (_e) {
      return null;
    }
  }

  dehydrateObject(obj) {
    if (Array.isArray(obj)) return obj.map(x => this.dehydrateObject(x));
    if (obj && typeof obj === 'object') {
      const out = {};
      for (const [k, v] of Object.entries(obj)) {
        if (BLOB_FIELD_KEYS.has(k) && typeof v === 'string' && v.length > 256 && !v.startsWith(BLOB_PREFIX)) {
          const marker = this.storeBase64(v);
          out[k] = marker || v;
        } else {
          out[k] = this.dehydrateObject(v);
        }
      }
      return out;
    }
    return obj;
  }

  hydrateObject(obj, state) {
    if (Array.isArray(obj)) return obj.map(x => this.hydrateObject(x, state));
    if (obj && typeof obj === 'object') {
      const out = {};
      for (const [k, v] of Object.entries(obj)) {
        if (BLOB_FIELD_KEYS.has(k) && typeof v === 'string' && v.startsWith(BLOB_PREFIX)) {
          const b64 = this.loadBase64(v.slice(BLOB_PREFIX.length));
          if (b64 === null) { state.missing = true; out[k] = v; }
          else out[k] = b64;
        } else {
          out[k] = this.hydrateObject(v, state);
        }
      }
      return out;
    }
    return obj;
  }

  pack(jsonBuf) {
    try {
      const parsed = JSON.parse(jsonBuf.toString('utf8'));
      const slim = this.dehydrateObject(parsed);
      return zlib.gzipSync(Buffer.from(JSON.stringify(slim), 'utf8'));
    } catch (_e) {
      return null;
    }
  }

  unpack(gzBuf) {
    try {
      const raw = zlib.gunzipSync(gzBuf);
      const parsed = JSON.parse(raw.toString('utf8'));
      const state = { missing: false };
      const restored = this.hydrateObject(parsed, state);
      if (state.missing) return null;
      return Buffer.from(JSON.stringify(restored), 'utf8');
    } catch (_e) {
      return null;
    }
  }

  readSnapshot(file) {
    try {
      const buf = fs.readFileSync(file);
      if (file.endsWith('.gz')) return this.unpack(buf);
      const parsed = JSON.parse(buf.toString('utf8'));
      const state = { missing: false };
      const restored = this.hydrateObject(parsed, state);
      if (state.missing) return null;
      return Buffer.from(JSON.stringify(restored), 'utf8');
    } catch (_e) {
      return null;
    }
  }

  static referencedIDs(obj, set = new Set()) {
    if (Array.isArray(obj)) {
      for (const x of obj) BackupBlobStore.referencedIDs(x, set);
    } else if (obj && typeof obj === 'object') {
      for (const v of Object.values(obj)) BackupBlobStore.referencedIDs(v, set);
    } else if (typeof obj === 'string' && obj.startsWith(BLOB_PREFIX)) {
      set.add(obj.slice(BLOB_PREFIX.length));
    }
    return set;
  }

  garbageCollect(keepIDs) {
    let files = [];
    try { files = fs.readdirSync(this.directory); } catch (_e) { return 0; }
    let freed = 0;
    for (const f of files) {
      if (!f.endsWith('.bin')) continue;
      const id = f.slice(0, -4);
      if (keepIDs.has(id)) continue;
      const p = path.join(this.directory, f);
      try {
        freed += fs.statSync(p).size;
        fs.unlinkSync(p);
      } catch (_e) { /* egal */ }
    }
    return freed;
  }
}

class JournalHistory {
  constructor(versionsDirectory, backupsDirectory, minimumInterval = 600, blobsDirectory = null) {
    this.versionsDirectory = versionsDirectory;
    this.backupsDirectory = backupsDirectory;
    this.blobsDirectory = blobsDirectory || path.join(path.dirname(backupsDirectory), 'BackupBlobs');
    this.blobStore = new BackupBlobStore(this.blobsDirectory);
    this.minimumInterval = minimumInterval * 1000;
    this.lastSeen = new Map();
    this.indexCache = new Map();
  }

  /** Stand nach dem Laden der Datei merken – Grundlage für die erste Version nach dem Start. */
  seed(projects) {
    this.lastSeen = new Map();
    for (const p of projects) for (const e of p.experiments) if (!this.lastSeen.has(e.id)) this.lastSeen.set(e.id, e);
  }

  recordChanges(projects, now = new Date(), force = false) {
    for (const project of projects) {
      for (const experiment of project.experiments) {
        const previous = this.lastSeen.get(experiment.id);
        if (previous && !force && deepEqual(previous, experiment)) continue;
        this.lastSeen.set(experiment.id, experiment);
        const index = this.loadIndex(experiment.id);
        if (index.length === 0 || force) {
          const hash = JournalHistory.hash(experiment);
          if (index[0] && index[0].hash === hash) continue;
          this.write(experiment, hash, project, index.length === 0 ? 'Erste Sicherung' : 'Beim Beenden', false, now);
          continue;
        }
        const newest = index[0];
        if (now - new Date(newest.date) < this.minimumInterval || !previous) continue;
        const hash = JournalHistory.hash(previous);
        if (hash !== newest.hash) this.write(previous, hash, project, 'Automatisch', false, now);
      }
    }
  }

  snapshot(experiment, project, reason, pinned, now = new Date()) {
    const hash = JournalHistory.hash(experiment);
    const index = this.loadIndex(experiment.id);
    if (index[0] && index[0].hash === hash) {
      if (pinned && !index[0].pinned) {
        index[0] = { ...index[0], pinned: true, reason };
        this.saveIndex(index, experiment.id);
      }
      return;
    }
    this.write(experiment, hash, project, reason, pinned, now);
  }

  write(experiment, hash, project, reason, pinned, now) {
    const dir = this.directory(experiment.id);
    fs.mkdirSync(dir, { recursive: true });
    const baseFile = JournalHistory.fileName(now);
    const snapshot = { date: isoNoMs(now), reason, experiment: experimentToISO(experiment) };
    if (project) { snapshot.projectID = project.id; snapshot.projectTitle = project.title; }
    const raw = Buffer.from(JSON.stringify(snapshot), 'utf8');
    const packed = this.blobStore.pack(raw);
    const file = packed ? baseFile + '.gz' : baseFile;
    try {
      writeAtomic(path.join(dir, file), packed || raw);
    } catch (e) {
      console.error('Versionsverlauf: Schreiben fehlgeschlagen', e);
      return;
    }
    const info = {
      file, experimentID: experiment.id, date: isoNoMs(now), reason, title: experiment.title,
      stageCount: experiment.stages.length, chemicalCount: experiment.stages.reduce((a, s) => a + s.chemicals.length, 0), hash, pinned,
    };
    if (project) info.projectTitle = project.title;
    let index = this.loadIndex(experiment.id).filter(i => i.file !== file && i.file !== baseFile);
    index.unshift(info);
    index = this.prune(index, now, dir);
    this.saveIndex(index, experiment.id);
  }

  /** < 24 h: alle; 1–14 Tage: pro Tag; 15–90 Tage: pro Woche; > 90 Tage: pro Monat; angeheftete immer; max 200 unmarkierte. */
  prune(index, now, dir) {
    let keep = [];
    const seen = new Set();
    for (const info of [...index].sort((a, b) => new Date(b.date) - new Date(a.date))) {
      const d = new Date(info.date);
      const age = now - d;
      if (info.pinned || age < DAY) { keep.push(info); continue; }
      let key;
      if (age >= 90 * DAY) key = `m${d.getFullYear()}-${d.getMonth() + 1}`;
      else if (age >= 14 * DAY) key = `w${isoWeekKey(d)}`;
      else key = `d${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`;
      if (!seen.has(key)) { seen.add(key); keep.push(info); }
    }
    const unpinned = keep.filter(i => !i.pinned);
    if (unpinned.length > 200) {
      const drop = new Set(unpinned.slice(200).map(i => i.file));
      keep = keep.filter(i => !drop.has(i.file));
    }
    const kept = new Set(keep.map(i => i.file));
    for (const info of index) if (!kept.has(info.file)) { try { fs.unlinkSync(path.join(dir, info.file)); } catch (_e) { /* egal */ } }
    return keep;
  }

  versions(experimentID) { return this.loadIndex(experimentID); }

  loadSnapshot(info) {
    const raw = this.blobStore.readSnapshot(path.join(this.directory(info.experimentID), info.file));
    if (!raw) return null;
    try {
      const data = JSON.parse(raw.toString('utf8'));
      return { ...data, experiment: experimentFromISO(data.experiment) };
    } catch (_e) {
      return null;
    }
  }

  deletedExperiments(existing) {
    let dirs = [];
    try { dirs = fs.readdirSync(this.versionsDirectory); } catch (_e) { return []; }
    return dirs.filter(d => /^[0-9A-F-]{36}$/i.test(d) && !existing.has(d))
      .map(d => this.loadIndex(d)[0]).filter(Boolean)
      .sort((a, b) => new Date(b.date) - new Date(a.date));
  }

  removeHistory(experimentID) {
    fs.rmSync(this.directory(experimentID), { recursive: true, force: true });
    this.indexCache.delete(experimentID);
    this.garbageCollectBlobs();
  }

  // Backups (GFS + Komprimierung + Bild-Deduplizierung) ----------------------

  dailyBackup(journalFile, now = new Date()) {
    const day = dayString(now);
    const gz = path.join(this.backupsDirectory, `ChemJournal-${day}.json.gz`);
    const legacy = path.join(this.backupsDirectory, `ChemJournal-${day}.json`);
    let created = null;
    if (!fs.existsSync(gz) && !fs.existsSync(legacy)) {
      created = this.backup(journalFile, legacy, now, true);
    }
    this.monthlyBackup(journalFile, now);
    return created;
  }

  monthlyBackup(journalFile, now = new Date()) {
    if (!fs.existsSync(journalFile)) return null;
    const month = dayString(now).slice(0, 7);
    const gzTarget = path.join(this.backupsDirectory, `ChemJournal-Monat-${month}.json.gz`);
    const legacyTarget = path.join(this.backupsDirectory, `ChemJournal-Monat-${month}.json`);
    const existing = fs.existsSync(gzTarget) ? gzTarget : (fs.existsSync(legacyTarget) ? legacyTarget : null);
    if (existing && this.isValidBackup(existing)) {
      this.pruneMonthlyBackups(month);
      return null;
    }
    if (!isValidJournalJSON(journalFile)) return null;
    fs.mkdirSync(this.backupsDirectory, { recursive: true });
    const raw = fs.readFileSync(journalFile);
    const packed = this.blobStore.pack(raw);
    const target = packed ? gzTarget : legacyTarget;
    try {
      writeAtomic(target, packed || raw);
      if (!this.isValidBackup(target)) { try { fs.unlinkSync(target); } catch (_e) {} return null; }
      if (existing && existing !== target) { try { fs.unlinkSync(existing); } catch (_e) {} }
      this.pruneMonthlyBackups(month);
      return target;
    } catch (_e) {
      return null;
    }
  }

  pruneMonthlyBackups(keepMonth) {
    for (const b of this.backups()) {
      const name = path.basename(b.url);
      const m = matchMonthly(name);
      if (m && m !== keepMonth) {
        try { fs.unlinkSync(b.url); } catch (_e) { /* egal */ }
      }
    }
  }

  manualBackup(journalFile, now = new Date()) {
    const stamp = isoNoMs(now).replace(/:/g, '-');
    return this.backup(journalFile, path.join(this.backupsDirectory, `ChemJournal-manuell-${stamp}.json`), now);
  }

  safetyBackup(journalFile, now = new Date()) {
    const stamp = isoNoMs(now).replace(/:/g, '-');
    return this.backup(journalFile, path.join(this.backupsDirectory, `ChemJournal-vor-Wiederherstellen-${stamp}.json`), now);
  }

  loadBackup(file) {
    const raw = this.blobStore.readSnapshot(file);
    if (!raw) return null;
    try {
      const parsed = JSON.parse(raw.toString('utf8'));
      return Array.isArray(parsed) ? parsed : null;
    } catch (_e) {
      return null;
    }
  }

  isValidBackup(file) {
    return this.loadBackup(file) !== null;
  }

  backup(journalFile, baseTarget, now, skipIfSameAsNewestDaily = false) {
    if (!fs.existsSync(journalFile)) return null;
    let raw;
    try { raw = fs.readFileSync(journalFile); } catch (_e) { return null; }

    if (skipIfSameAsNewestDaily) {
      const newest = this.newestDailyBackup();
      if (newest) {
        const prev = this.blobStore.readSnapshot(newest.url);
        if (prev && canonicalHash(prev) === canonicalHash(raw)) return null;
      }
    }

    fs.mkdirSync(this.backupsDirectory, { recursive: true });
    const packed = this.blobStore.pack(raw);
    const target = packed ? baseTarget + '.gz' : baseTarget;
    try {
      writeAtomic(target, packed || raw);
      if (!this.blobStore.readSnapshot(target)) { try { fs.unlinkSync(target); } catch (_e) {} return null; }
    } catch (_e) {
      return null;
    }
    this.pruneBackups(now);
    return target;
  }

  backups() {
    let names = [];
    try { names = fs.readdirSync(this.backupsDirectory); } catch (_e) { return []; }
    return names.filter(n => n.endsWith('.json') || n.endsWith('.json.gz')).map(n => {
      const p = path.join(this.backupsDirectory, n);
      const st = fs.statSync(p);
      return { url: p, date: st.mtime.toISOString(), size: st.size, isCompressed: n.endsWith('.gz') };
    }).sort((a, b) => new Date(b.date) - new Date(a.date));
  }

  /** GFS-Retention: 0–7d täglich, 8–30d wöchentlich, 31–365d monatlich, > 1 Jahr jährlich (max. 3). */
  pruneBackups(now = new Date()) {
    const all = this.backups();
    const today = dayString(now);
    const refDate = parseDay(today) || now;
    let removed = 0;

    const daily = all.map(b => ({ ...b, day: matchDaily(path.basename(b.url)) }))
      .filter(b => b.day)
      .sort((a, b) => (a.day < b.day ? 1 : -1));

    if (daily.length) {
      const newestDay = daily[0].day;
      const seenWeeks = new Set(), seenMonths = new Set(), seenYears = new Set();
      let keptYears = 0;
      for (const item of daily) {
        if (item.day === newestDay) continue;
        const d = parseDay(item.day);
        const ageDays = Math.max(0, (refDate - d) / DAY);
        let keep = false;
        if (ageDays <= 7) {
          keep = true;
        } else if (ageDays <= 30) {
          const k = isoWeekKey(d);
          if (!seenWeeks.has(k)) { seenWeeks.add(k); keep = true; }
        } else if (ageDays <= 365) {
          const k = item.day.slice(0, 7);
          if (!seenMonths.has(k)) { seenMonths.add(k); keep = true; }
        } else {
          const k = item.day.slice(0, 4);
          if (!seenYears.has(k) && keptYears < 3) { seenYears.add(k); keptYears++; keep = true; }
        }
        if (!keep) {
          try { fs.unlinkSync(item.url); removed++; } catch (_e) { /* egal */ }
        }
      }
    }

    const manual = all.filter(b => path.basename(b.url).startsWith('ChemJournal-manuell-'))
      .sort((a, b) => (path.basename(a.url) < path.basename(b.url) ? 1 : -1));
    for (const old of manual.slice(10)) { try { fs.unlinkSync(old.url); removed++; } catch (_e) {} }

    for (const prefix of ['ChemJournal-vor-Wiederherstellen-', 'ChemJournal-vor-Umzug-', 'ChemJournal-ersetzt-']) {
      const group = all.filter(b => path.basename(b.url).startsWith(prefix))
        .sort((a, b) => (path.basename(a.url) < path.basename(b.url) ? 1 : -1));
      for (const old of group.slice(5)) { try { fs.unlinkSync(old.url); removed++; } catch (_e) {} }
    }
    return removed;
  }

  compactExistingStorage(now = new Date()) {
    let migratedBackups = 0, migratedVersions = 0, freedBytes = 0;
    for (const b of this.backups()) {
      if (!b.url.endsWith('.json')) continue;
      try {
        const raw = fs.readFileSync(b.url);
        const expected = JSON.parse(raw.toString('utf8'));
        if (!Array.isArray(expected)) continue;
        const packed = this.blobStore.pack(raw);
        if (!packed) continue;
        const gz = b.url + '.gz';
        writeAtomic(gz, packed);
        const roundtrip = this.blobStore.unpack(packed);
        if (!roundtrip || canonicalHash(roundtrip) !== canonicalHash(raw)) {
          try { fs.unlinkSync(gz); } catch (_e) {}
          continue;
        }
        freedBytes += Math.max(0, b.size - packed.length);
        fs.unlinkSync(b.url);
        migratedBackups++;
      } catch (_e) { /* behalten */ }
    }
    const prunedBackups = this.pruneBackups(now);
    let dirs = [];
    try { dirs = fs.readdirSync(this.versionsDirectory); } catch (_e) { dirs = []; }
    for (const d of dirs) {
      if (!/^[0-9A-F-]{36}$/i.test(d)) continue;
      const dir = path.join(this.versionsDirectory, d);
      let index = this.loadIndex(d);
      let changed = false;
      for (let i = 0; i < index.length; i++) {
        const info = index[i];
        if (!info.file.endsWith('.json')) continue;
        const oldPath = path.join(dir, info.file);
        const newFile = info.file + '.gz';
        const newPath = path.join(dir, newFile);
        try {
          const raw = fs.readFileSync(oldPath);
          const packed = this.blobStore.pack(raw);
          if (!packed) continue;
          writeAtomic(newPath, packed);
          const roundtrip = this.blobStore.unpack(packed);
          if (!roundtrip || canonicalHash(roundtrip) !== canonicalHash(raw)) {
            try { fs.unlinkSync(newPath); } catch (_e) {}
            continue;
          }
          freedBytes += Math.max(0, raw.length - packed.length);
          fs.unlinkSync(oldPath);
          index[i] = { ...info, file: newFile };
          changed = true;
          migratedVersions++;
        } catch (_e) { /* behalten */ }
      }
      index = this.prune(index, now, dir);
      if (changed) this.saveIndex(index, d);
    }
    freedBytes += this.garbageCollectBlobs();
    return { migratedBackups, migratedVersions, prunedBackups, freedBytes };
  }

  garbageCollectBlobs() {
    if (!fs.existsSync(this.blobsDirectory)) return 0;
    const refs = new Set();
    const scanFile = (file) => {
      try {
        const buf = fs.readFileSync(file);
        const raw = file.endsWith('.gz') ? zlib.gunzipSync(buf) : buf;
        BackupBlobStore.referencedIDs(JSON.parse(raw.toString('utf8')), refs);
        return true;
      } catch (_e) {
        return false;
      }
    };
    for (const b of this.backups()) if (!scanFile(b.url)) return 0;
    let dirs = [];
    try { dirs = fs.readdirSync(this.versionsDirectory); } catch (_e) { dirs = []; }
    for (const d of dirs) {
      if (!/^[0-9A-F-]{36}$/i.test(d)) continue;
      let files = [];
      try { files = fs.readdirSync(path.join(this.versionsDirectory, d)); } catch (_e) { continue; }
      for (const f of files) {
        if (f === 'index.json' || !(f.endsWith('.json') || f.endsWith('.json.gz'))) continue;
        if (!scanFile(path.join(this.versionsDirectory, d, f))) return 0;
      }
    }
    return this.blobStore.garbageCollect(refs);
  }

  // intern -------------------------------------------------------------------

  newestDailyBackup() {
    const daily = this.backups().map(b => ({ ...b, day: matchDaily(path.basename(b.url)) }))
      .filter(b => b.day)
      .sort((a, b) => (a.day < b.day ? 1 : -1));
    return daily[0] || null;
  }

  directory(id) { return path.join(this.versionsDirectory, id); }

  loadIndex(id) {
    if (this.indexCache.has(id)) return this.indexCache.get(id);
    let list = [];
    try { list = JSON.parse(fs.readFileSync(path.join(this.directory(id), 'index.json'), 'utf8')); } catch (_e) { list = []; }
    list.sort((a, b) => new Date(b.date) - new Date(a.date));
    this.indexCache.set(id, list);
    return list;
  }

  saveIndex(index, id) {
    this.indexCache.set(id, index);
    try { writeAtomic(path.join(this.directory(id), 'index.json'), JSON.stringify(index, null, 2)); } catch (e) { console.error(e); }
  }

  invalidateCaches() { this.indexCache.clear(); }

  static hash(experiment) {
    return crypto.createHash('sha256').update(canonicalJSON(experimentToISO(experiment))).digest().subarray(0, 12).toString('hex');
  }

  static fileName(date) { return date.toISOString().replace(/:/g, '-') + '.json'; }
}

function canonicalHash(buf) {
  try {
    return crypto.createHash('sha256').update(canonicalJSON(JSON.parse(buf.toString('utf8')))).digest().subarray(0, 12).toString('hex');
  } catch (_e) {
    return crypto.createHash('sha256').update(buf).digest().subarray(0, 12).toString('hex');
  }
}

function dayString(d) {
  const p = n => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

function parseDay(day) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day);
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : null;
}

function matchDaily(name) {
  const m = /^ChemJournal-(\d{4}-\d{2}-\d{2})\.json(\.gz)?$/.exec(name);
  return m ? m[1] : null;
}

function matchMonthly(name) {
  const m = /^ChemJournal-Monat-(\d{4}-\d{2})\.json(\.gz)?$/.exec(name);
  return m ? m[1] : null;
}

function isoWeekKey(d) {
  const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
  const day = t.getUTCDay() || 7;
  t.setUTCDate(t.getUTCDate() + 4 - day);
  const yearStart = new Date(Date.UTC(t.getUTCFullYear(), 0, 1));
  return `${t.getUTCFullYear()}-W${Math.ceil(((t - yearStart) / DAY + 1) / 7)}`;
}

function writeAtomic(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.tmp-${process.pid}-${Date.now()}`;
  fs.writeFileSync(tmp, data);
  fs.renameSync(tmp, file);
}

function isValidJournalJSON(file) {
  try {
    const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
    return Array.isArray(parsed);
  } catch (_e) {
    return false;
  }
}

module.exports = { JournalHistory, BackupBlobStore, writeAtomic, dayString, isValidJournalJSON };
