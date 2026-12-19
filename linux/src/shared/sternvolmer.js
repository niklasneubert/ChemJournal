// Stern–Volmer-Analyse: Messpunkte, linearer Fit durch (0 | 1) und SVG-Diagramm – passend zur Mac-App.
(function (g) {
  'use strict';
  const node = typeof module === 'object' && module.exports;
  const { format3, format4 } = node ? require('./numberformat.js') : g.CJ;
  const { t } = node ? require('./i18n.js') : g.CJ;

  const QUENCHER_UNITS = {
    'µM': { factor: 1e-6, name: 'µM' },
    'μM': { factor: 1e-6, name: 'µM' },
    'uM': { factor: 1e-6, name: 'µM' },
    'mM': { factor: 1e-3, name: 'mM' },
    'M': { factor: 1, name: 'M' },
  };

  function svNum(s) {
    const clean = String(s ?? '').trim().replace(/−/g, '-').replace(/,/g, '.');
    if (!clean) return null;
    const x = Number(clean);
    return Number.isFinite(x) ? x : null;
  }

  function quencherUnit(raw) {
    const k = String(raw || '').trim();
    if (!k) return QUENCHER_UNITS.mM;
    return QUENCHER_UNITS[k] || null;
  }

  function parsePoints(text) {
    const points = [];
    let skipped = 0;
    for (const raw of String(text ?? '').replace(/\r\n/g, '\n').split('\n')) {
      const row = raw.trim();
      if (!row) continue;
      let parts;
      if (row.includes(';') || row.includes('\t')) parts = row.split(/[;\t]/);
      else if ((row.match(/,/g) || []).length === 1 && (row.split(/\s+/).length === 1 || row.includes(', '))) parts = row.split(',');
      else parts = row.split(/\s+/);
      if (parts.length !== 2) { skipped++; continue; }
      const q = svNum(parts[0]), intensity = svNum(parts[1]);
      if (q === null || intensity === null || q < 0 || intensity <= 0) { skipped++; continue; }
      points.push({ q, intensity });
    }
    return { points, skipped };
  }

  /** Berechnet K_SV (Fit I0/I = 1 + K_SV · [Q] durch (0 | 1)), R² und optional k_q = K_SV / τ₀. */
  function fit(text, rawUnit = 'mM', rawTau0 = '') {
    const unit = quencherUnit(rawUnit);
    const { points, skipped } = parsePoints(text);
    if (!unit) return { ok: false, points, skipped, reason: t('Einheit für den Fit auswählen: µM, mM oder M.') };
    const zero = points.filter(p => p.q === 0);
    const pos = points.filter(p => p.q > 0);
    if (!zero.length || !pos.length) {
      return { ok: false, points, skipped, reason: t('Nullprobe ([Q] = 0) und mindestens eine positive Konzentration erforderlich.') };
    }
    const i0 = zero.reduce((s, p) => s + p.intensity, 0) / zero.length;
    const ratios = points.map(p => ({ q: p.q, qM: p.q * unit.factor, y: i0 / p.intensity }));
    const sxx = ratios.reduce((s, p) => s + p.qM * p.qM, 0);
    const sxy = ratios.reduce((s, p) => s + p.qM * (p.y - 1), 0);
    if (!(sxx > 0)) return { ok: false, points, skipped, reason: t('Ungültige Konzentrationswerte.') };
    const ksv = sxy / sxx; // M⁻¹
    const yMean = ratios.reduce((s, p) => s + p.y, 0) / ratios.length;
    const ssRes = ratios.reduce((s, p) => s + Math.pow(p.y - (1 + ksv * p.qM), 2), 0);
    const ssTot = ratios.reduce((s, p) => s + Math.pow(p.y - yMean, 2), 0);
    const r2 = ssTot > 0 ? Math.max(0, 1 - ssRes / ssTot) : 1;
    const tau0Ns = svNum(rawTau0);
    const kq = tau0Ns !== null && tau0Ns > 0 ? ksv / (tau0Ns * 1e-9) : null;
    return { ok: true, points, skipped, i0, unit, ratios, ksv, r2, kq };
  }

  function svg(result, width = 330, height = 110) {
    if (!result || !result.ok) return '';
    const maxQ = Math.max(...result.ratios.map(p => p.q));
    const maxY = Math.max(1.2, ...result.ratios.map(p => p.y), 1 + result.ksv * maxQ * result.unit.factor) * 1.08;
    const minY = Math.min(1, ...result.ratios.map(p => p.y));
    const spanY = Math.max(0.1, maxY - minY);
    const px = q => (maxQ === 0 ? 0 : (q / maxQ) * width);
    const py = y => height - ((y - minY) / spanY) * height;
    const yEnd = 1 + result.ksv * maxQ * result.unit.factor;
    const dots = result.ratios.map(p => `<circle cx="${px(p.q).toFixed(2)}" cy="${py(p.y).toFixed(2)}" r="2.8" fill="#6f42c1"/>`).join('');
    const line = `<line x1="0" y1="${py(1).toFixed(2)}" x2="${width}" y2="${py(yEnd).toFixed(2)}" stroke="#6f42c1" stroke-width="1.4"/>`;
    const caption = `[Q] (${result.unit.name}) 0 … ${format3(maxQ)} · I₀/I ${format3(minY)} … ${format3(maxY)} · R² = ${format4(result.r2)}`;
    return `<div class="sv-graphic" style="break-inside:avoid"><svg width="${width + 14}" height="${height + 12}" viewBox="-5 -5 ${width + 14} ${height + 12}"><path d="M0 0V${height}H${width}" fill="none" stroke="#999"/>${line}${dots}</svg><div class="plot-caption">${caption}</div></div>`;
  }

  const api = { SternVolmer: { quencherUnit, parsePoints, fit, svg } };
  if (node) module.exports = api;
  else Object.assign((g.CJ = g.CJ || {}), api);
})(typeof globalThis !== 'undefined' ? globalThis : this);
