// Automatisches Parsen & SVG-Plotten von UV/Vis-, Fluoreszenz-, CV- und DPV-Messdateien
// – entspricht Models/SpectrumData.swift.
(function (g) {
  'use strict';
  const node = typeof module === 'object' && module.exports;
  const { t } = node ? require('./i18n.js') : g.CJ;

  const SUPPORTED_EXTS = new Set(['txt', 'csv', 'tsv', 'dat']);
  const PDF_PALETTE = ['#215587', '#C86428', '#1F8A70', '#7B4F9D', '#B83B5E', '#3B7A57'];

  function isSupportedFile(filePath) {
    const m = String(filePath || '').match(/\.([^.\\/]+)$/);
    return !!m && SUPPORTED_EXTS.has(m[1].toLowerCase());
  }

  function preferredKind(method) {
    if (method === 'uvVis') return 'uvVis';
    if (method === 'fluorescence' || method === 'sternVolmer') return 'fluorescence';
    if (method === 'cv') return 'cv';
    return null;
  }

  function kindLabel(kind) {
    switch (kind) {
      case 'uvVis': return t('UV/Vis-Spektrum');
      case 'fluorescence': return t('Fluoreszenzspektrum');
      case 'cv': return t('Cyclovoltammogramm');
      case 'dpv': return t('DPV-Voltammogramm');
      default: return t('Messkurve');
    }
  }

  function decodeBuffer(buf) {
    if (!buf || !buf.length) return '';
    let text;
    if (buf.length >= 2 && buf[0] === 0xFF && buf[1] === 0xFE) {
      text = buf.subarray(2).toString('utf16le');
    } else if (buf.length >= 2 && buf[0] === 0xFE && buf[1] === 0xFF) {
      const swapped = Buffer.allocUnsafe(buf.length - 2);
      for (let i = 2; i + 1 < buf.length; i += 2) {
        swapped[i - 2] = buf[i + 1];
        swapped[i - 1] = buf[i];
      }
      text = swapped.toString('utf16le');
    } else if (buf.length >= 3 && buf[0] === 0xEF && buf[1] === 0xBB && buf[2] === 0xBF) {
      text = buf.subarray(3).toString('utf8');
    } else {
      text = buf.toString('utf8');
      if (text.includes('\uFFFD')) text = buf.toString('latin1');
    }
    return text.replace(/\uFEFF/g, '');
  }

  function parseNumber(raw) {
    const token = String(raw ?? '').trim().replace(/−/g, '-').replace(/,/g, '.');
    if (!token) return null;
    const val = Number(token);
    return Number.isFinite(val) ? val : null;
  }

  function formatCompact(value) {
    const absV = Math.abs(value);
    if (absV >= 1000) return value.toFixed(0);
    if (absV >= 100) return value.toFixed(1);
    if (absV >= 10) return value.toFixed(2);
    if (absV >= 1) return value.toFixed(3);
    if (absV === 0) return '0';
    return value.toPrecision(3);
  }

  function esc(s) {
    return String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }

  function parsePair(rawLine, preferredSep) {
    const row = String(rawLine ?? '').trim();
    if (!row) return null;
    let parts;
    if (preferredSep && row.includes(preferredSep)) {
      parts = row.split(preferredSep);
    } else if (row.includes(';') || row.includes('\t')) {
      parts = row.split(/[;\t]/);
    } else if ((row.match(/,/g) || []).length === 1 && (row.split(/\s+/).length === 1 || row.includes(', '))) {
      parts = row.split(',');
    } else {
      parts = row.split(/\s+/);
    }
    if (parts.length !== 2) return null;
    const xStr = parts[0].trim().replace(/^"+|"+$/g, '');
    const yStr = parts[1].trim().replace(/^"+|"+$/g, '');
    if (!xStr || !yStr) return null;
    const x = parseNumber(xStr), y = parseNumber(yStr);
    if (x === null || y === null) return null;
    return { x, y };
  }

  function collectPoints(lines, startIdx, preferredSep) {
    const points = [];
    let skipped = 0;
    for (let i = startIdx; i < lines.length; i++) {
      const trimmed = lines[i].trim();
      if (!trimmed) continue;
      const pt = parsePair(trimmed, preferredSep);
      if (pt) points.push(pt);
      else skipped++;
    }
    return { points, skipped };
  }

  function normalizeUnit(s) {
    switch (String(s || '').toLowerCase()) {
      case 'ua': case 'μa': case 'µa': return 'µA';
      case 'ma': return 'mA';
      case 'na': return 'nA';
      case 'pa': return 'pA';
      case 'a': return 'A';
      case 'mv': return 'mV';
      case 'v': return 'V';
      default: return s;
    }
  }

  function secondQuoted(line) {
    const m = line.split(',');
    if (m.length < 2) return '';
    return m[1].trim().replace(/^"+|"+$/g, '');
  }

  function buildSeries({ title, filePath, kind, xLabel, yLabel, xUnit, yUnit, points, skipped, metadata }) {
    if (points.length < 2) return null;
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    let peak = points[0], minPt = points[0];
    for (const p of points) {
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) { minY = p.y; minPt = p; }
      if (p.y > maxY) { maxY = p.y; peak = p; }
    }
    if (![minX, minY, maxX, maxY].every(Number.isFinite)) return null;
    const isEC = kind === 'cv' || kind === 'dpv';
    let summaryLine = '';
    if (kind === 'cv') {
      summaryLine = `Imax ${formatCompact(peak.y)} ${yUnit} (${peak.x.toFixed(2)} ${xUnit}) · Imin ${formatCompact(minPt.y)} ${yUnit} (${minPt.x.toFixed(2)} ${xUnit})`;
    } else if (kind === 'dpv') {
      summaryLine = `Peak ${peak.x.toFixed(3)} ${xUnit} (${formatCompact(peak.y)} ${yUnit})`;
    } else if (kind === 'uvVis') {
      summaryLine = `max ${peak.x.toFixed(1)} ${xUnit} (A = ${peak.y.toFixed(3)})`;
    } else if (kind === 'fluorescence') {
      summaryLine = `λem,max ${peak.x.toFixed(1)} ${xUnit} (${formatCompact(peak.y)} ${yUnit})`;
    }
    return {
      id: filePath || title,
      title,
      filePath: filePath || '',
      kind,
      xLabel, yLabel, xUnit, yUnit,
      points,
      skipped,
      metadata: metadata || [],
      bounds: { minX, minY, maxX, maxY, width: maxX - minX, height: maxY - minY },
      peakPoint: peak,
      minPoint: minPt,
      isElectrochemical: isEC,
      summaryLine,
    };
  }

  function parseSpectrumText(text, fileName, filePath = '', prefKind = null) {
    const cleaned = String(text || '').replace(/\uFEFF/g, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const lines = cleaned.split('\n');
    if (!lines.length) return null;
    const base = String(fileName || '').split(/[\\/]/).pop() || '';
    const stem = base.replace(/\.[^.]+$/, '').trim();
    const head = lines.slice(0, 35).join('\n');

    // 1. PalmSens PSTrace (CV / DPV)
    if (head.includes('Cyclic Voltammetry') || head.includes('Differential Pulse Voltammetry')) {
      const isDPV = head.includes('Differential Pulse Voltammetry');
      let xUnit = 'V', yUnit = 'µA', dataStart = 0;
      const meta = [];
      for (let i = 0; i < lines.length; i++) {
        const tr = lines[i].trim();
        if (tr.startsWith('Date and time measurement:,')) {
          const ts = tr.replace('Date and time measurement:,', '').replace(/[, ]+$/, '').trim();
          if (ts) meta.push(ts);
        }
        if (tr.includes(',')) {
          const cols = tr.split(',').map(c => c.trim().replace(/^"+|"+$/g, ''));
          if (cols.length === 2 && /^(v|mv|e|e\/v)$/i.test(cols[0]) && /^(µa|μa|ua|ma|na|a|pa)$/i.test(cols[1])) {
            xUnit = normalizeUnit(cols[0]);
            yUnit = normalizeUnit(cols[1]);
            dataStart = i + 1;
            break;
          }
        }
      }
      if (!dataStart) dataStart = Math.max(0, lines.findIndex(l => parsePair(l) !== null));
      const { points, skipped } = collectPoints(lines, dataStart, ',');
      return buildSeries({ title: stem, filePath, kind: isDPV ? 'dpv' : 'cv', xLabel: 'E', yLabel: 'I', xUnit, yUnit, points, skipped, metadata: meta });
    }

    // 2. Shimadzu LabSolutions RF-6000
    if (head.includes('LabSolutions RF')) {
      let instrument = '', specType = '', exWave = '', dataStart = 0;
      for (let i = 0; i < lines.length; i++) {
        const tr = lines[i].trim();
        if (tr.startsWith('"Instrument Name:"')) instrument = secondQuoted(tr);
        else if (tr.startsWith('"Spectrum Type:"')) specType = secondQuoted(tr);
        else if (tr.startsWith('"EX Wavelength:"')) exWave = secondQuoted(tr);
        else if (tr.includes('"Wavelength') && tr.includes('"Intensity')) { dataStart = i + 1; break; }
      }
      if (!dataStart) dataStart = Math.max(0, lines.findIndex(l => parsePair(l, ',') !== null));
      const meta = [];
      if (instrument) meta.push(instrument);
      if (specType) meta.push(specType);
      if (exWave) meta.push(`λex = ${exWave}`);
      const { points, skipped } = collectPoints(lines, dataStart, ',');
      return buildSeries({ title: stem, filePath, kind: 'fluorescence', xLabel: 'λ', yLabel: 'Intensität', xUnit: 'nm', yUnit: 'a.u.', points, skipped, metadata: meta });
    }

    // 3. Shimadzu UVProbe (.spc - RawData)
    if (head.includes('Wavelength nm.') || head.includes('- RawData')) {
      let title = stem, dataStart = 0, yLabel = 'A', yUnit = '';
      for (let i = 0; i < Math.min(10, lines.length); i++) {
        const unq = lines[i].trim().replace(/^"+|"+$/g, '');
        if (unq.includes('- RawData')) {
          const rt = unq.replace('.spc - RawData', '').replace(' - RawData', '').trim();
          if (rt) title = rt;
        }
        if (unq.includes('Wavelength nm.') || (/wavelength/i.test(unq) && unq.includes('\t'))) {
          if (/%t|transmittance/i.test(unq)) { yLabel = 'T'; yUnit = '%'; }
          dataStart = i + 1;
          break;
        }
      }
      if (!dataStart) dataStart = Math.max(0, lines.findIndex(l => parsePair(l, '\t') !== null));
      const { points, skipped } = collectPoints(lines, dataStart, '\t');
      return buildSeries({ title: title || stem, filePath, kind: prefKind === 'fluorescence' ? 'fluorescence' : 'uvVis', xLabel: 'λ', yLabel, xUnit: 'nm', yUnit, points, skipped, metadata: ['Shimadzu UVProbe'] });
    }

    // 4. Generic 2-column file
    const firstData = lines.findIndex(l => parsePair(l) !== null);
    if (firstData < 0) return null;
    const { points, skipped } = collectPoints(lines, firstData, null);
    const kind = prefKind || 'generic';
    let xLabel = 'x', yLabel = 'y', xUnit = '', yUnit = '';
    if (kind === 'uvVis') { xLabel = 'λ'; yLabel = 'A'; xUnit = 'nm'; }
    else if (kind === 'fluorescence') { xLabel = 'λ'; yLabel = 'Intensität'; xUnit = 'nm'; yUnit = 'a.u.'; }
    else if (kind === 'cv' || kind === 'dpv') { xLabel = 'E'; yLabel = 'I'; xUnit = 'V'; yUnit = 'µA'; }
    return buildSeries({ title: stem, filePath, kind, xLabel, yLabel, xUnit, yUnit, points, skipped, metadata: [] });
  }

  function niceTicks(lo, hi, target = 5) {
    if (!Number.isFinite(lo) || !Number.isFinite(hi) || hi <= lo || target < 2) return [];
    const raw = (hi - lo) / (target - 1);
    const mag = Math.pow(10, Math.floor(Math.log10(raw)));
    const norm = raw / mag;
    let nice = 10;
    if (norm <= 1.2) nice = 1;
    else if (norm <= 2.5) nice = 2;
    else if (norm <= 3.5) nice = 2.5;
    else if (norm <= 7.5) nice = 5;
    const step = nice * mag;
    const start = Math.ceil((lo - step * 1e-6) / step) * step;
    const out = [];
    for (let v = start, n = 0; v <= hi + step * 1e-6 && n < 20; v += step, n++) {
      out.push(Math.abs(v) < step * 1e-9 ? 0 : v);
    }
    return out;
  }

  function combinedSVG(seriesList, opts = {}) {
    const valid = (seriesList || []).filter(s => s && s.points && s.points.length >= 2 && s.bounds);
    if (!valid.length) return '';
    const first = valid[0];
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    for (const s of valid) {
      minX = Math.min(minX, s.bounds.minX);
      maxX = Math.max(maxX, s.bounds.maxX);
      minY = Math.min(minY, s.bounds.minY);
      maxY = Math.max(maxY, s.bounds.maxY);
    }
    const dy = maxY - minY;
    const padY = dy === 0 ? 1 : dy * 0.06;
    const b = { minX, maxX, minY: minY - padY, maxY: maxY + padY, width: maxX - minX || 1, height: (dy || 0) + 2 * padY };

    const totalW = opts.width || 460;
    const plotX = 48, plotY = 10;
    const plotW = totalW - plotX - 14;
    const plotH = opts.height || 128;
    const legendRows = valid.length > 1 ? Math.ceil(valid.length / 2) : 0;
    const totalH = plotY + plotH + 30 + (legendRows ? 14 + legendRows * 14 : 0);

    const posX = x => plotX + ((x - b.minX) / b.width) * plotW;
    const posY = y => plotY + ((b.maxY - y) / b.height) * plotH;
    const dark = !!opts.dark;
    const gridCol = dark ? 'rgba(255,255,255,0.10)' : '#ececec';
    const axisCol = dark ? 'rgba(255,255,255,0.45)' : '#777';
    const textCol = dark ? '#bbb' : '#555';
    const titleCol = dark ? '#ddd' : '#333';
    const zeroCol = dark ? 'rgba(255,255,255,0.32)' : '#bbb';
    const clipId = `cp_spec_${Math.abs((first.title || 's').split('').reduce((a, c) => ((a << 5) - a + c.charCodeAt(0)) | 0, 0))}_${valid.length}`;

    const out = [];
    out.push(`<div class="spectrum-graphic" style="break-inside:avoid;margin:6px 0 8px"><svg width="${totalW}" height="${totalH}" viewBox="0 0 ${totalW} ${totalH}" style="font-family:-apple-system,Helvetica,sans-serif;font-size:8.5px;max-width:100%">`);

    for (const tk of niceTicks(b.minX, b.maxX, 6)) {
      const px = posX(tk).toFixed(1);
      out.push(`<line x1="${px}" y1="${plotY}" x2="${px}" y2="${plotY + plotH}" stroke="${gridCol}" stroke-width="0.7"/>`);
      out.push(`<line x1="${px}" y1="${plotY + plotH}" x2="${px}" y2="${plotY + plotH + 3}" stroke="${axisCol}" stroke-width="0.8"/>`);
      out.push(`<text x="${px}" y="${plotY + plotH + 12}" text-anchor="middle" fill="${textCol}">${esc(formatCompact(tk))}</text>`);
    }
    for (const tk of niceTicks(b.minY, b.maxY, 5)) {
      const py = posY(tk).toFixed(1);
      out.push(`<line x1="${plotX}" y1="${py}" x2="${plotX + plotW}" y2="${py}" stroke="${gridCol}" stroke-width="0.7"/>`);
      out.push(`<line x1="${plotX - 3}" y1="${py}" x2="${plotX}" y2="${py}" stroke="${axisCol}" stroke-width="0.8"/>`);
      out.push(`<text x="${plotX - 6}" y="${(Number(py) + 3).toFixed(1)}" text-anchor="end" fill="${textCol}">${esc(formatCompact(tk))}</text>`);
    }
    if (b.minY < 0 && b.maxY > 0) {
      const y0 = posY(0).toFixed(1);
      out.push(`<line x1="${plotX}" y1="${y0}" x2="${plotX + plotW}" y2="${y0}" stroke="${zeroCol}" stroke-width="0.8" stroke-dasharray="3,3"/>`);
    }
    if (first.isElectrochemical && b.minX < 0 && b.maxX > 0) {
      const x0 = posX(0).toFixed(1);
      out.push(`<line x1="${x0}" y1="${plotY}" x2="${x0}" y2="${plotY + plotH}" stroke="${zeroCol}" stroke-width="0.8" stroke-dasharray="3,3"/>`);
    }

    out.push(`<clipPath id="${clipId}"><rect x="${plotX}" y="${plotY}" width="${plotW}" height="${plotH}"/></clipPath><g clip-path="url(#${clipId})">`);
    valid.forEach((s, idx) => {
      const color = PDF_PALETTE[idx % PDF_PALETTE.length];
      const d = s.points.map((p, i) => `${i === 0 ? 'M' : 'L'}${posX(p.x).toFixed(1)} ${posY(p.y).toFixed(1)}`).join(' ');
      out.push(`<path d="${d}" fill="none" stroke="${color}" stroke-width="1.4" stroke-linejoin="round"/>`);
      if (valid.length === 1 && !s.isElectrochemical && s.peakPoint) {
        out.push(`<circle cx="${posX(s.peakPoint.x).toFixed(1)}" cy="${posY(s.peakPoint.y).toFixed(1)}" r="2.8" fill="${color}"/>`);
      }
    });
    out.push('</g>');
    out.push(`<rect x="${plotX}" y="${plotY}" width="${plotW}" height="${plotH}" fill="none" stroke="${axisCol}" stroke-width="0.9"/>`);

    const xTitle = first.xUnit ? `${first.xLabel} (${first.xUnit})` : first.xLabel;
    const yTitle = first.yUnit ? `${first.yLabel} (${first.yUnit})` : first.yLabel;
    out.push(`<text x="${(plotX + plotW / 2).toFixed(1)}" y="${plotY + plotH + 25}" text-anchor="middle" fill="${titleCol}" font-weight="600">${esc(xTitle)}</text>`);
    out.push(`<text x="12" y="${(plotY + plotH / 2).toFixed(1)}" text-anchor="middle" fill="${titleCol}" font-weight="600" transform="rotate(-90 12 ${(plotY + plotH / 2).toFixed(1)})">${esc(yTitle)}</text>`);

    if (valid.length > 1) {
      valid.forEach((s, idx) => {
        const col = idx % 2, row = Math.floor(idx / 2);
        const lx = plotX + col * (plotW / 2);
        const ly = plotY + plotH + 40 + row * 14;
        const color = PDF_PALETTE[idx % PDF_PALETTE.length];
        const label = s.title.length > 32 ? s.title.slice(0, 31) + '…' : s.title;
        out.push(`<line x1="${lx.toFixed(1)}" y1="${ly - 3}" x2="${(lx + 12).toFixed(1)}" y2="${ly - 3}" stroke="${color}" stroke-width="1.8"/>`);
        out.push(`<text x="${(lx + 16).toFixed(1)}" y="${ly}" fill="${textCol}">${esc(label)}</text>`);
      });
    }
    out.push('</svg>');

    let caption;
    if (valid.length === 1) {
      const s = valid[0];
      const bits = [s.title];
      if (s.summaryLine) bits.push(s.summaryLine);
      bits.push(`${s.points.length} ${t('Messpunkte')}`);
      if (s.skipped > 0) bits.push(`${s.skipped} ${t('übersprungen')}`);
      caption = bits.join(' · ');
    } else {
      caption = `${valid.length} ${t('Messkurven überlagert')}`;
    }
    out.push(`<div class="plot-caption" style="font-size:8.5px;color:${textCol};margin-top:2px">${esc(caption)}</div></div>`);
    return out.join('');
  }

  const api = {
    Spectra: {
      isSupportedFile,
      preferredKind,
      kindLabel,
      decodeBuffer,
      parseNumber,
      formatCompact,
      parse: parseSpectrumText,
      svg: combinedSVG,
      niceTicks,
    },
  };
  if (node) module.exports = api;
  else Object.assign((g.CJ = g.CJ || {}), api);
})(typeof globalThis !== 'undefined' ? globalThis : this);
