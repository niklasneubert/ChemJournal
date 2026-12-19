// Cyclovoltammetrie (CV): Messpunkte, Peak-Auswertung und SVG-Grafik – entspricht Models/CyclicVoltammetry.swift.
(function (g) {
  'use strict';
  const node = typeof module === 'object' && module.exports;
  const { format3, format4 } = node ? require('./numberformat.js') : g.CJ;
  const { t } = node ? require('./i18n.js') : g.CJ;

  function cvNumber(text) {
    const token = String(text ?? '').trim().replace(/−/g, '-').replace(/,/g, '.');
    if (!token) return null;
    const val = Number(token);
    return Number.isFinite(val) ? val : null;
  }

  /** E/I-Paare in Messreihenfolge inkl. Rücklauf. Leerzeilen oder ungültige Zeilen trennen Segmente. */
  function parseCVTrace(text) {
    const segments = [];
    let segment = [], skipped = 0, count = 0;
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    const finish = () => { if (segment.length) { segments.push(segment); segment = []; } };
    for (const rawLine of String(text ?? '').replace(/\r\n/g, '\n').split('\n')) {
      const row = rawLine.trim();
      if (!row) { finish(); continue; }
      let parts;
      if (row.includes(';') || row.includes('\t')) parts = row.split(/[;\t]/);
      else if ((row.match(/,/g) || []).length === 1 && (row.split(/\s+/).length === 1 || row.includes(', '))) parts = row.split(',');
      else parts = row.split(/\s+/);
      if (parts.length !== 2) { skipped++; finish(); continue; }
      const e = cvNumber(parts[0]), i = cvNumber(parts[1]);
      if (e === null || i === null) { skipped++; finish(); continue; }
      segment.push({ x: e, y: i });
      minX = Math.min(minX, e); maxX = Math.max(maxX, e);
      minY = Math.min(minY, i); maxY = Math.max(maxY, i);
      count++;
    }
    finish();
    const bounds = count > 0 && Number.isFinite(maxX - minX) && Number.isFinite(maxY - minY)
      ? { minX, minY, maxX, maxY, width: maxX - minX, height: maxY - minY } : null;
    return { segments, skipped, count, bounds };
  }

  function cvSVG(trace, width = 330, height = 100, stroke = '#215587', axisColor = '#999') {
    if (!trace || trace.count < 2 || !trace.bounds) return '';
    const b = trace.bounds;
    const pos = p => ({
      x: (b.width === 0 ? 0.5 : (p.x - b.minX) / b.width) * width,
      y: (b.height === 0 ? 0.5 : (b.maxY - p.y) / b.height) * height,
    });
    const d = trace.segments.map(seg => seg.map((p, idx) => {
      const pt = pos(p);
      return `${idx === 0 ? 'M' : 'L'}${pt.x.toFixed(2)} ${pt.y.toFixed(2)}`;
    }).join(' ')).join(' ');
    const caption = `E (V) ${format4(b.minX)} … ${format4(b.maxX)} · I (µA) ${format4(b.minY)} … ${format4(b.maxY)}`;
    return `<div class="cv-graphic" style="break-inside:avoid"><svg width="${width + 14}" height="${height + 12}" viewBox="-5 -5 ${width + 14} ${height + 12}"><path d="M0 0V${height}H${width}" fill="none" stroke="${axisColor}"/><path d="${d}" fill="none" stroke="${stroke}" stroke-width="1.4"/></svg><div class="plot-caption">${caption}</div></div>`;
  }

  function cvPeakResults(valFn) {
    const out = [];
    const epa = cvNumber(valFn('epa')), epc = cvNumber(valFn('epc'));
    if (epa !== null && epc !== null) {
      const sep = (epa - epc) * 1000;
      const mid = epa / 2 + epc / 2;
      if (Number.isFinite(sep)) out.push({ label: 'ΔEp (Epa − Epc)', value: `${format3(sep)} mV` });
      out.push({ label: t('Peakmittelpotential'), value: `${format4(mid)} V` });
    }
    const ipa = cvNumber(valFn('ipa')), ipc = cvNumber(valFn('ipc'));
    if (ipa !== null && ipc !== null && ipc !== 0 && Number.isFinite(ipa / ipc)) {
      out.push({ label: '|ipa/ipc|', value: format4(Math.abs(ipa / ipc)) });
    }
    return out;
  }

  const api = { CVTrace: { number: cvNumber, parse: parseCVTrace, svg: cvSVG, peakResults: cvPeakResults } };
  if (node) module.exports = api;
  else Object.assign((g.CJ = g.CJ || {}), api);
})(typeof globalThis !== 'undefined' ? globalThis : this);
