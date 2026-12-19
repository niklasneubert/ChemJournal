// Felder für gezieltes Duplizieren eines Ansatzes – entspricht Models/DuplicationField.swift.
(function (g) {
  'use strict';
  const node = typeof module === 'object' && module.exports;
  const { t } = node ? require('./i18n.js') : g.CJ;

  const FIELDS = [
    { key: 'title', label: 'Ansatztitel', defaultValue: true },
    { key: 'summary', label: 'Kurze Zusammenfassung', defaultValue: true },
    { key: 'marked', label: 'Sternmarkierung', defaultValue: true },
    { key: 'tags', label: 'Tags', defaultValue: true },
    { key: 'stageTitle', label: 'Stufentitel', defaultValue: true },
    { key: 'source', label: 'Quelle', defaultValue: true },
    { key: 'stageSummary', label: 'Zusammenfassung der Stufe', defaultValue: true },
    { key: 'drawing', label: 'Reaktionsgleichung', defaultValue: true },
    { key: 'reagents', label: 'Ansatzgrößen', defaultValue: true },
    { key: 'procedure', label: 'Vorgehen', defaultValue: true },
    { key: 'observation', label: 'Beobachtung', defaultValue: false },
    { key: 'yield', label: 'Ausbeute', defaultValue: false },
    { key: 'analyses', label: 'Aufreinigung & Analytik', defaultValue: false },
  ];

  const storageKey = key => `duplicateExperiment.${key}`;
  const label = key => { const f = FIELDS.find(x => x.key === key); return f ? t(f.label) : key; };

  function defaultSelection() {
    const out = {};
    for (const f of FIELDS) out[f.key] = f.defaultValue;
    return out;
  }

  function applyDuplication(experiment, selected, { uuid, nowRef, copySuffix = ' (Kopie)' }) {
    const has = key => selected && selected[key] !== false && (selected[key] === true || (FIELDS.find(f => f.key === key)?.defaultValue ?? false));
    const stages = (experiment.stages || []).map(s => {
      const chemicals = has('reagents') ? (s.chemicals || []).map(c => ({ ...c, id: uuid(), isAdded: false })) : [];
      const idMap = new Map();
      if (has('reagents')) (s.chemicals || []).forEach((old, i) => idMap.set(old.id, chemicals[i].id));
      const yieldProducts = has('yield') ? (s.yieldProducts || []).map(y => {
        const out = { ...y, id: uuid() };
        if (out.referenceChemicalID && idMap.has(out.referenceChemicalID)) out.referenceChemicalID = idMap.get(out.referenceChemicalID);
        else delete out.referenceChemicalID;
        return out;
      }) : [];
      const analyses = has('analyses') ? (s.analyses || []).map(a => ({ ...a, id: uuid(), createdAt: nowRef(), files: (a.files || []).map(f => ({ ...f, id: uuid() })) })) : [];
      const analysisIdMap = new Map();
      if (has('analyses')) (s.analyses || []).forEach((old, i) => analysisIdMap.set(old.id, analyses[i].id));
      for (const a of analyses) {
        if (a.parentID && analysisIdMap.has(a.parentID)) a.parentID = analysisIdMap.get(a.parentID);
        else delete a.parentID;
      }
      const out = {
        id: uuid(),
        title: has('stageTitle') ? s.title : '',
        sourceURL: has('source') ? s.sourceURL : '',
        summary: has('stageSummary') ? s.summary : '',
        procedure: has('procedure') ? s.procedure : '',
        observation: has('observation') ? s.observation : '',
        chemicals,
        yieldProducts,
        analyses,
        analysisFiles: analyses.flatMap(a => a.files || []),
        isExpanded: true,
        createdAt: nowRef(),
      };
      if (has('drawing') && s.reactionImageData) out.reactionImageData = s.reactionImageData;
      return out;
    });
    return {
      id: uuid(),
      title: has('title') ? `${experiment.title}${copySuffix}` : `${t('Neuer Ansatz')}`,
      summary: has('summary') ? experiment.summary : '',
      isMarked: has('marked') ? experiment.isMarked === true : false,
      tags: has('tags') ? [...(experiment.tags || [])] : [],
      stages,
      createdAt: nowRef(),
      updatedAt: nowRef(),
    };
  }

  const api = { DuplicationField: { FIELDS, storageKey, label, defaultSelection, applyDuplication } };
  if (node) module.exports = api;
  else Object.assign((g.CJ = g.CJ || {}), api);
})(typeof globalThis !== 'undefined' ? globalThis : this);
