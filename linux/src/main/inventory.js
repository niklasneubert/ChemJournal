// Projektbezogene Lagerlisten (.xlsx, .csv, .tsv) – ohne externe npm-Abhängigkeiten (nutzt Node zlib).
// Entspricht Models/ProjectInventory.swift und Services/InventoryFile.swift.
'use strict';
const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const { normalizeCAS } = require('../shared/casnumber');

function decodeXML(s) {
  return String(s)
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"').replace(/&apos;/g, "'")
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(parseInt(d, 10)))
    .replace(/&amp;/g, '&');
}

/** Minimaler ZIP-Leser für .xlsx (nur Store/Deflate, liest Central Directory). */
function readZipEntries(buffer) {
  const entries = new Map();
  let eocd = -1;
  for (let i = buffer.length - 22; i >= Math.max(0, buffer.length - 65558); i--) {
    if (buffer.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error('Ungültige XLSX-Datei (ZIP-Signatur fehlt)');
  const count = buffer.readUInt16LE(eocd + 10);
  let pos = buffer.readUInt32LE(eocd + 16);
  for (let i = 0; i < count; i++) {
    if (buffer.readUInt32LE(pos) !== 0x02014b50) break;
    const method = buffer.readUInt16LE(pos + 10);
    const compSize = buffer.readUInt32LE(pos + 20);
    const nameLen = buffer.readUInt16LE(pos + 28);
    const extraLen = buffer.readUInt16LE(pos + 30);
    const commentLen = buffer.readUInt16LE(pos + 32);
    const localOffset = buffer.readUInt32LE(pos + 42);
    const name = buffer.slice(pos + 46, pos + 46 + nameLen).toString('utf8');
    pos += 46 + nameLen + extraLen + commentLen;
    entries.set(name, { method, compSize, localOffset });
  }
  return {
    get(name) {
      const e = entries.get(name) || entries.get(name.replace(/^\/+/, ''));
      if (!e) return null;
      const lNameLen = buffer.readUInt16LE(e.localOffset + 26);
      const lExtraLen = buffer.readUInt16LE(e.localOffset + 28);
      const start = e.localOffset + 30 + lNameLen + lExtraLen;
      const raw = buffer.slice(start, start + e.compSize);
      if (e.method === 0) return raw;
      if (e.method === 8) return zlib.inflateRawSync(raw);
      throw new Error(`Nicht unterstützte ZIP-Kompression: ${e.method}`);
    },
    has(name) { return entries.has(name) || entries.has(name.replace(/^\/+/, '')); },
    names() { return Array.from(entries.keys()); },
  };
}

function colIndexFromRef(ref) {
  const letters = (ref.match(/^[A-Z]+/i) || ['A'])[0].toUpperCase();
  let col = 0;
  for (const ch of letters) col = col * 26 + (ch.charCodeAt(0) - 64);
  return col - 1;
}

function readXLSX(filePath, requestedSheet) {
  const zip = readZipEntries(fs.readFileSync(filePath));
  const sharedStrings = [];
  const ssBuf = zip.get('xl/sharedStrings.xml');
  if (ssBuf) {
    const xml = ssBuf.toString('utf8');
    for (const m of xml.matchAll(/<si[^>]*>([\s\S]*?)<\/si>/g)) {
      let text = '';
      for (const tm of m[1].matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)) text += decodeXML(tm[1]);
      sharedStrings.push(text);
    }
  }
  const wbBuf = zip.get('xl/workbook.xml');
  if (!wbBuf) throw new Error('workbook.xml fehlt');
  const wbXml = wbBuf.toString('utf8');
  const relsBuf = zip.get('xl/_rels/workbook.xml.rels');
  const rels = new Map();
  if (relsBuf) {
    const rXml = relsBuf.toString('utf8');
    for (const m of rXml.matchAll(/<Relationship[^>]+>/g)) {
      const id = (m[0].match(/Id="([^"]+)"/) || [])[1];
      const target = (m[0].match(/Target="([^"]+)"/) || [])[1];
      if (id && target) rels.set(id, target.startsWith('/') ? target.slice(1) : `xl/${target.replace(/^xl\//, '')}`);
    }
  }
  const sheetList = [];
  for (const m of wbXml.matchAll(/<sheet[^>]+>/g)) {
    const name = decodeXML((m[0].match(/name="([^"]+)"/) || [])[1] || '');
    const rid = (m[0].match(/r:id="([^"]+)"/) || [])[1];
    const target = rels.get(rid) || `xl/worksheets/sheet${sheetList.length + 1}.xml`;
    if (name) sheetList.push({ name, target });
  }
  if (!sheetList.length) throw new Error('Keine Tabellenblätter gefunden');
  const chosen = requestedSheet ? sheetList.find(s => s.name === requestedSheet) : sheetList[0];
  if (!chosen) throw new Error(`Tabellenblatt „${requestedSheet}“ nicht gefunden`);
  const sheetBuf = zip.get(chosen.target);
  if (!sheetBuf) throw new Error(`Blattdatei fehlt: ${chosen.target}`);
  const sXml = sheetBuf.toString('utf8');
  const rows = [];
  for (const rm of sXml.matchAll(/<row[^>]*>([\s\S]*?)<\/row>/g)) {
    const rowTag = rm[0].slice(0, rm[0].indexOf('>') + 1);
    const numMatch = rowTag.match(/r="(\d+)"/);
    const number = numMatch ? parseInt(numMatch[1], 10) : rows.length + 1;
    const cells = {};
    for (const cm of rm[1].matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const attrs = cm[1], body = cm[2] || '';
      const ref = (attrs.match(/r="([A-Z]+\d+)"/i) || [])[1];
      if (!ref) continue;
      const type = (attrs.match(/t="([^"]+)"/) || [])[1] || '';
      let val = '';
      if (type === 's') {
        const idx = parseInt(((body.match(/<v[^>]*>([\s\S]*?)<\/v>/) || [])[1] || ''), 10);
        val = Number.isFinite(idx) ? (sharedStrings[idx] || '') : '';
      } else if (type === 'inlineStr') {
        for (const tm of body.matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)) val += decodeXML(tm[1]);
      } else {
        val = decodeXML((body.match(/<v[^>]*>([\s\S]*?)<\/v>/) || [])[1] || '');
      }
      val = val.trim();
      if (val) cells[colIndexFromRef(ref)] = val;
    }
    if (Object.keys(cells).length) rows.push({ number, cells });
  }
  return { sheets: sheetList.map(s => s.name), sheet: chosen.name, rows };
}

function parseDelimited(text, delimiter) {
  const rows = [];
  let row = [], field = '', inQuotes = false;
  const s = text.replace(/^\uFEFF/, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const pushRow = () => {
    row.push(field.trim()); field = '';
    const cells = {};
    row.forEach((v, idx) => { if (v) cells[idx] = v; });
    if (Object.keys(cells).length) rows.push({ number: rows.length + 1, cells });
    row = [];
  };
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if (inQuotes) {
      if (ch === '"') {
        if (s[i + 1] === '"') { field += '"'; i++; }
        else inQuotes = false;
      } else field += ch;
    } else if (ch === '"') inQuotes = true;
    else if (ch === delimiter) { row.push(field.trim()); field = ''; }
    else if (ch === '\n') pushRow();
    else field += ch;
  }
  if (field.length || row.length) pushRow();
  return rows;
}

function readInventoryFile(filePath, sheet) {
  const ext = path.extname(filePath).toLowerCase();
  if (ext === '.xlsx') return readXLSX(filePath, sheet);
  if (ext === '.tsv' || ext === '.csv' || ext === '.txt') {
    const text = fs.readFileSync(filePath, 'utf8');
    const delim = ext === '.tsv' ? '\t' : ((text.split('\n')[0] || '').includes(';') && !(text.split('\n')[0] || '').includes(',') ? ';' : ',');
    const name = path.basename(filePath);
    return { sheets: [name], sheet: name, rows: parseDelimited(text, delim) };
  }
  throw new Error('Unsupported format (expected .xlsx, .csv, or .tsv)');
}

function resolveColumn(col, header) {
  if (!col) return null;
  if (header[col.index] === col.name) return col.index;
  const matches = Object.entries(header).filter(([, name]) => name === col.name);
  return matches.length === 1 ? Number(matches[0][0]) : null;
}

function buildIndex(table, link) {
  const headerRow = table.rows.find(r => r.number === link.headerRow);
  if (!headerRow) throw new Error('Header row not found');
  const casCol = resolveColumn(link.cas, headerRow.cells);
  const locCol = resolveColumn(link.location, headerRow.cells);
  if (casCol === null || locCol === null || casCol === locCol) throw new Error('CAS or location column missing');
  const index = new Map();
  for (const row of table.rows) {
    if (row.number <= headerRow.number) continue;
    const rawCAS = row.cells[casCol];
    const loc = row.cells[locCol];
    if (!rawCAS || !loc) continue;
    const cas = normalizeCAS(rawCAS);
    if (!cas) continue;
    if (!index.has(cas)) index.set(cas, []);
    if (!index.get(cas).includes(loc)) index.get(cas).push(loc);
  }
  return index;
}

class InventoryLookup {
  constructor() { this.cache = new Map(); }
  locations(rawCAS, link) {
    if (!link || !link.file) return [];
    const cas = normalizeCAS(rawCAS);
    if (!cas) return [];
    const st = fs.statSync(link.file);
    const key = JSON.stringify(link);
    const cached = this.cache.get(key);
    if (cached && cached.mtimeMs === st.mtimeMs && cached.size === st.size && cached.ino === st.ino) {
      return cached.index.get(cas) || [];
    }
    const table = readInventoryFile(link.file, link.sheet);
    const index = buildIndex(table, link);
    this.cache.set(key, { mtimeMs: st.mtimeMs, size: st.size, ino: st.ino, index });
    return index.get(cas) || [];
  }
}

module.exports = { readInventoryFile, buildIndex, InventoryLookup, parseDelimited };
