'use strict';
const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const { Spectra } = require('../src/shared/spectra');
const { generatePDFHTML } = require('../src/shared/pdfhtml');

describe('v1.6.4 automatic spectrum file plotting', () => {
  it('parses Shimadzu UVProbe RawData and skips empty cells', () => {
    const raw = [
      '"Sample_UVVIS.spc - RawData"',
      '"Wavelength nm."\t"Abs."',
      '200.00\t ',
      '201.00\t ',
      '350.00\t0.230',
      '351.00\t0.215',
      '400.00\t0.042',
    ].join('\n');
    const s = Spectra.parse(raw, 'Sample_UVVIS.txt', '/tmp/Sample_UVVIS.txt', 'uvVis');
    assert.ok(s);
    assert.equal(s.kind, 'uvVis');
    assert.equal(s.points.length, 3);
    assert.equal(s.skipped, 2);
    assert.equal(s.peakPoint.x, 350);
    assert.equal(s.peakPoint.y, 0.23);
  });

  it('parses Shimadzu LabSolutions RF-6000 fluorescence files', () => {
    const raw = [
      '"Summary"',
      '"Software Name:","LabSolutions RF"',
      '"Instrument Name:","RF-6000"',
      '"Spectrum Type:","Emission"',
      '"EX Wavelength:","405.0 nm"',
      '"Wavelength nm.","Intensity"',
      '500.0,1200.5',
      '523.0,53922.617',
      '550.0,2100.0',
    ].join('\n');
    const s = Spectra.parse(raw, 'em.txt', '/tmp/em.txt', 'uvVis');
    assert.ok(s);
    assert.equal(s.kind, 'fluorescence');
    assert.equal(s.points.length, 3);
    assert.equal(s.peakPoint.x, 523);
    assert.ok(s.metadata.includes('RF-6000'));
    assert.ok(s.metadata.includes('λex = 405.0 nm'));
  });

  it('decodes UTF-16LE PalmSens CV with leading and trailing BOM', () => {
    const content = '\uFEFFDate and time:,2026-12-14 18:54:46\r\nNotes:\r\n\r\n'
      + 'Cyclic Voltammetry [1]: CV i vs E [1]\r\n'
      + 'Date and time measurement:,2026-12-14 18:23:16,\r\n'
      + 'V,µA\r\n'
      + '4.99412999488413E-05,-0.481569766998291\r\n'
      + '0.500,-12.34\r\n'
      + '1.000,15.67\r\n'
      + '0.500,8.20\r\n'
      + '\uFEFF';
    const buf = Buffer.concat([Buffer.from([0xFF, 0xFE]), Buffer.from(content, 'utf16le')]);
    const text = Spectra.decodeBuffer(buf);
    const s = Spectra.parse(text, 'CV_Test.csv', '/tmp/CV_Test.csv', 'cv');
    assert.ok(s);
    assert.equal(s.kind, 'cv');
    assert.equal(s.points.length, 4);
    assert.equal(s.skipped, 0);
    assert.equal(s.yUnit, 'µA');
    assert.equal(s.points[3].x, 0.5);
    assert.equal(s.points[3].y, 8.2);
  });

  it('detects PalmSens DPV files', () => {
    const raw = 'Differential Pulse Voltammetry [2]: DPV i vs E [2]\nV,µA\n-2.0,3.1\n-1.0,12.4\n0.0,1.2';
    const s = Spectra.parse(raw, 'DPV.csv', '/tmp/DPV.csv', 'cv');
    assert.equal(s.kind, 'dpv');
    assert.equal(s.peakPoint.x, -1);
  });

  it('parses generic German semicolon decimal files', () => {
    const raw = 'Wellenlaenge;Absorbanz\n300,0;0,125\n350,0;0,890\n400,0;0,050';
    const s = Spectra.parse(raw, 'gen.txt', '/tmp/gen.txt', 'uvVis');
    assert.equal(s.points.length, 3);
    assert.equal(s.peakPoint.x, 350);
  });

  it('embeds SVG plot into generated PDF HTML', () => {
    const s = Spectra.parse('200\t0.1\n300\t0.9\n400\t0.2', 'UV.txt', '/tmp/UV.txt', 'uvVis');
    const exp = {
      title: 'Test', createdAt: 0, summary: '',
      stages: [{
        title: 'S1', sourceURL: '', summary: '', procedure: '', observation: '',
        chemicals: [], yieldProducts: [],
        analyses: [{
          id: 'a1', method: 'uvVis', sample: 'P1', values: {}, isExpanded: true,
          files: [{ id: 'f1', filePath: '/tmp/UV.txt', description: '' }],
        }],
      }],
    };
    const html = generatePDFHTML([exp], 'Proj', t => new Date(t * 1000), { spectraByPath: { '/tmp/UV.txt': s } });
    assert.ok(html.includes('<svg'));
    assert.ok(html.includes('path d="M'));
  });
});
