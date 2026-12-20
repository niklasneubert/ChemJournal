# ChemJournal

**An electronic lab notebook for synthetic chemistry – native on macOS, also available for Linux.**

ChemJournal organises your syntheses by project, experiment and stage: reagent tables that calculate themselves, reaction schemes, procedures with chemical formulas, work-up and analytical cards with linked spectra, an offline quantum-mechanical NMR simulator, a context-aware multi-agent AI assistant with Zotero integration, and clean A4 PDF exports whenever you need your notebook on paper.

> The user interface is in **German** by default and available in **English** (*Settings › General › Language*). 🇩🇪 [Deutsche Version dieser Seite](README.de.md)

> 🤖 **Built with AI:** ChemJournal was programmed with the help of **Google Gemini Flash 3.8** and **Claude Opus 5.5** (Anthropic). See [How this app was made](#how-this-app-was-made).

![ChemJournal overview – Suzuki-Miyaura cross-coupling CJ-001](docs/screenshots/overview.png)

### Quick tour

[![ChemJournal full demo: Suzuki coupling, reagent table, LaTeX, work-up, chromatography, NMR and CV plot](docs/demo.gif)](docs/ChemJournal-Demo.mp4)

<sub>Full walkthrough recorded with a synthetic example journal (`CJ-001 · Suzuki-Kupplung` and `PC-001 · Stern–Volmer & CV`) – click for the full-resolution video ([MP4](docs/ChemJournal-Demo.mp4)).</sub>

## Download

Get the latest version from the **[Releases page](../../releases/latest)** – what's new is in the **[changelog](CHANGELOG.md)**:

| System | Version | File |
|---|---|---|
| macOS 15 (Sequoia) or newer, Apple Silicon and Intel | 1.6.6 | [`ChemJournal-1.6.6-macOS.dmg`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.6/ChemJournal-1.6.6-macOS.dmg) |
| Linux x86_64 (most PCs) | 1.6.6 | [`ChemJournal-1.6.6-x86_64.AppImage`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.6/ChemJournal-1.6.6-x86_64.AppImage) |
| Linux ARM64 | 1.6.6 | [`ChemJournal-1.6.6-arm64.AppImage`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.6/ChemJournal-1.6.6-arm64.AppImage) |
| Linux, as plain archive | 1.6.6 | [`ChemJournal-1.6.6-x64.tar.gz`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.6/ChemJournal-1.6.6-x64.tar.gz) / [`ChemJournal-1.6.6-arm64.tar.gz`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.6/ChemJournal-1.6.6-arm64.tar.gz) |

**macOS:** open the `.dmg` and drag ChemJournal into *Applications*. The app is not notarised by Apple (that needs a paid developer account), so on first launch macOS will block it once: open *System Settings › Privacy & Security* and click **Open Anyway**.

**Linux:** make the AppImage executable and start it – no installation needed:

```bash
chmod +x ChemJournal-1.6.6-x86_64.AppImage
./ChemJournal-1.6.6-x86_64.AppImage
```

Want to try it with data? Import one of the [example experiments](examples/) via *Ablage › Ansatz importieren (.chemjournal)*.

---

## A Complete Experiment, End to End

Every experiment is structured as **Project → Experiment → Stage**, with tags, star marks, full-text chemical search (e.g. `n-BuLi` matches “n-Butyllithium”, “BuLi” and CAS `109-72-8`), drag & drop between projects, version history per entry and one-click daily backups.

- **Reagent table that does the maths:** enter mass, volume or molar amount and the remaining fields update automatically from molar mass, density, purity and equivalents. Add storage location (`Lager`), tick off chemicals as you weigh them in (`Zugegeben`), switch units (`mol/mmol/µmol`, `ml/µl`, `g/mg`) by clicking a column header, scale a whole experiment by a factor, and look up molar mass/density via **CAS autofill** (PubChem, cached locally for instant offline reuse).
- **Reaction schemes & chemical typesetting:** launch **ChemDraw** or the free, open-source **[ReShiki](https://reshiki.com)** directly from an experiment (⌘S drops the high-resolution image straight into the stage while staying editable for 7 days), or paste any image/PDF. Write `$…$` LaTeX and `\ce{…}` (mhchem) in summaries, procedures and observations – rendered completely offline with bundled MathJax.
- **Work-up, purification & analytical cards:** dedicated forms for extraction, column chromatography, TLC, GC, recrystallisation, distillation, melting point, optical rotation, NMR, IR, UV/Vis, fluorescence, EPR, MS/HRMS, XRD, GC-MS, LC-MS and cyclic voltammetry. Values such as column yield (`f(x) Ausbeute: 87 %`), HRMS error (`Δ = +1.6 ppm`), `ΔEp`, `|ipa/ipc|` and extinction coefficients are calculated automatically. Attach raw **`.txt` / `.csv` files** (Shimadzu UVProbe, LabSolutions RF-6000, PalmSens PSTrace CV/DPV or generic 2-column data) to **UV/Vis, fluorescence or CV** cards and ChemJournal plots them automatically – with multi-file overlays, hover readout and vector SVGs in PDF exports. Drag cards by their colored stripe to reorder or nest them (e.g. TLC directly under a column fraction).

| | |
|---|---|
| ![Reagent table with storage location, CAS numbers and LaTeX procedure](docs/screenshots/tables.png) | ![Product yield, liquid-liquid extraction, column chromatography and nested TLC](docs/screenshots/analysis.png) |
| ![NMR card with linked PDF report, HRMS with Δ ppm and melting point](docs/screenshots/nmr-card.png) | ![Interactive cyclic voltammetry plot with ΔEp, peak midpoint and ipa/ipc ratio](docs/screenshots/plots-cv.png) |

---

## Smart Extract & Built-in Calculator

### Smart Extract

Paste an experimental procedure from a paper or Supporting Information and Smart Extract turns it into clean reagent-table rows (name, equivalents, molar amount, volume, mass). It first repairs typical copy-from-PDF artefacts (glued words, `•C`, hyphenation), then uses a rule-based parser combined with a local token-tagging model (Create ML on macOS, equivalent n-gram classifier on Linux) to ignore temperatures, reaction times, concentrations and work-up steps.

[![Smart Extract demo: English indole coupling procedure parsed into 4 table rows](docs/smart-extract.gif)](docs/Smart-Extract-Demo.mp4)

<sub>Real literature-style text (`4-bromoanisole`, `THF`, `indole`, `Cs₂CO₃`, `80 °C`, `16 h`) parsed locally in real time – nothing leaves your computer ([MP4](docs/Smart-Extract-Demo.mp4)).</sub>

![Smart Extract modal with procedure text](docs/screenshots/smart-extract.png)

Evaluated on hand-annotated paragraphs from real papers (`macos/Tools/SmartExtractEval`): **100 % of rows correct** (33/33 public cases, 146 rows; 58/58 on the extended private corpus). On 28 held-out paragraphs from 2024/25 open-access articles (CC BY 4.0 via Europe PMC) that were never inspected during development, accuracy reaches **85.7 % of rows completely correct on macOS and 87.5 % on Linux**.

### Built-in Lab Calculator

A lightweight toolbar calculator with an editable expression line sits right next to your reagent and yield tables – ideal for quick tare subtractions like weighing a flask before and after isolation (`28.42 - 26.80 = 1.62 g` for `CJ-001`). Drag it away by its edge to keep it floating alongside your work, with configurable decimal point or comma.

[![Calculator demo: tare subtraction 28.42 - 26.80 = 1.62 g above CJ-001](docs/calculator.gif)](docs/Calculator-Demo.mp4)

<sub>Calculating the isolated mass of `4-methoxybiphenyl` (`28.42 − 26.80 = 1.62 g`, matching `1620 mg` / `87.9 %` below) ([MP4](docs/Calculator-Demo.mp4)).</sub>

![Toolbar calculator above product yield row](docs/screenshots/calculator.png)

---

## 100 % Offline Quantum-Mechanical NMR Simulator

Open the built-in NMR simulator right from the toolbar – no browser tab and no external website required. The local Python engine starts automatically on demand and runs 100 % offline on CPU/Apple Silicon, combining **RDKit** ETKDGv3 conformer ensembles with Boltzmann weighting, a local **NMRShiftDB2 HOSE** database + **Neural MLP** shift prediction, Haasnoot–de Leeuw–Altona Karplus couplings, and an **exact isotropic spin-Hamiltonian** solver (including 2nd-order effects like AB, ABX and AA'BB' roofing).

- **Multi-experiment support:** `¹H`, `¹³C{¹H}`, `DEPT-135`, and 2D correlation maps (`COSY`, `HSQC`, `HMBC`)
- **Interactive editor & spectrum:** OpenChemLib 2D structure editor with stereochemistry, bidirectional atom↔signal highlighting, signal scaling & zoom, solvent residual peaks, D₂O shake, manual δ/J overrides, editable signal table, ACS/RSC experimental-text export, and `.jdx`/JSON/CSV/SVG/PNG export
- **Projects & tabs:** save named molecules locally to reopen later and keep multiple simulations open simultaneously in tabs

[![Offline QM-NMR simulator demo for 4-methoxybiphenyl: 1H, 13C and COSY](docs/nmr-simulator.gif)](docs/NMR-Simulator-Demo.mp4)

<sub>Simulating `4-methoxybiphenyl` offline in `CDCl₃` at `400 MHz` – switching between `¹H`, `¹³C{¹H}` and `2D-COSY` ([MP4](docs/NMR-Simulator-Demo.mp4)).</sub>

| | | |
|---|---|---|
| ![1H-NMR simulation of 4-methoxybiphenyl](docs/screenshots/nmr-simulator.png) | ![13C{1H}-NMR simulation of 4-methoxybiphenyl](docs/screenshots/nmr-13c.png) | ![2D-COSY simulation of 4-methoxybiphenyl](docs/screenshots/nmr-cosy.png) |

---

## Multi-Agent AI Chat with Lab & Zotero Context

ChemJournal includes an optional side-by-side chat tab that connects to local CLI installations of **Claude Code**, **Codex**, or **Antigravity (Gemini)**. Permissions are configured **individually per agent** in Settings – you stay in full control of what each model can read and do.

- **Real context from your lab:** share journal text for the current conversation, attach individual files/folders via the compact **`Freigaben verwalten`** sheet (add via folder picker, grant or revoke permissions instantly with switches), and optionally link your local **Zotero library** read-only – including collection filtering – so the assistant can cite papers and compare your experimental conditions directly against stored PDFs.
- **Native ChemJournal JSON tools:** `literature`, `search`, `zotero`, `calculator`, `smart_extract`, `cas`, `inventory`, `convert_unit`, `reagent`, `yield`, `methods`, `analysis`, `nmr_simulate`, `nmr_jcamp`, `nmr_parse`, `nmr_solvents`, `structure_analyze`, `structure_export`, `export_pdf`, `export_experiment`, and `open_tool`.
- **Opt-in Shell / Python sandbox & inline plots:** disabled by default. When explicitly enabled, agents may inspect shared folders, unpack `.zip` archives (e.g. Bruker NMR raw data) into a scratch directory, plot spectra, and display PNG images inline right inside the chat. Press `Shift+Enter` for newlines and `Enter` to send.

| | |
|---|---|
| ![Compact Freigaben verwalten manager with folder, NMR data and Zotero library toggles](docs/screenshots/freigaben-zotero.png) | ![AI chat comparing CJ-001 against Miyaura_Suzuki_1995.pdf from the linked Zotero library](docs/screenshots/ai-zotero.png) |

<sub>Left: compact permission sheet with instant enable/revoke switches and Zotero collection picker. Right: live comparison table built from `CJ-001` (`yield` tool → `87.9 %`) and the linked PDF retrieved from the local Zotero library (`zotero` tool).</sub>

---

## Sidebar Multi-Select & Mini-PDF Drag-and-Slide Export

Select multiple experiments directly in the sidebar (with automatic selection reset when leaving selection mode), then reorder them visually in the **`PDF-Vorschau & Reihenfolge`** sheet using real rendered mini-A4 PDF previews. Drag & drop or use the arrow buttons to set the exact page order before exporting a single combined A4 PDF with page numbers.

[![PDF export demo: sidebar multi-select and mini-A4 drag-and-drop preview](docs/pdf-preview.gif)](docs/PDF-Export-Demo.mp4)

<sub>Selecting three experiments across projects, checking their rendered page counts (`2 S.`, `1 S.`, `1 S.`) and exporting a combined report ([MP4](docs/PDF-Export-Demo.mp4)).</sub>

![PDF preview and reorder sheet showing three mini-A4 pages](docs/screenshots/pdf-preview.png)

---

## Privacy & Sync

- **Local-first storage:** your entire journal lives in a single JSON file on your computer (or in your sync folder via iCloud Drive on macOS or Nextcloud/Dropbox on Linux – identical format on both platforms).
- **Minimal network activity:** ChemJournal itself only calls PubChem when you type a CAS number (sending only that CAS number). Smart Extract and the QM-NMR simulator run 100 % offline.
- **Explicit AI & Zotero control:** Zotero libraries are accessed strictly read-only on disk; shared folders and optional Shell/Python access are opt-in and can be toggled off at any time per agent.

---

## Building from source

**macOS** – Xcode 27 or newer, then open `macos/ChemJournal.xcodeproj` and run (⌘R). Tests: ⌘U, or

```bash
xcodebuild -project macos/ChemJournal.xcodeproj -scheme ChemJournal test
```

**Linux** – Node.js 24, see [`linux/README.md`](linux/README.md):

```bash
cd linux && npm install && npm run vendor && npm start
```

<sub>Note: screenshots and videos were captured on macOS with a synthetic example journal. Linux 1.6.6 provides feature parity and uses the exact same file format.</sub>

## Repository layout

```
macos/      SwiftUI app (Xcode project), tests, Smart Extract evaluation tool
linux/      Electron app with matching features and file format
training/   Generator for the Smart Extract training data (synthetic sentences) and datasets
examples/   Example experiments to import
docs/       Demo videos (MP4), preview GIFs and screenshots
```

## How this app was made

ChemJournal is an AI-assisted project: the code for the macOS app, the Linux version, Smart Extract, the training-data generator, the bundled offline QM-NMR simulator, the multi-agent AI chat (Claude Code, Codex, Antigravity) and the Zotero library integration was written with **Google Gemini Flash 3.8** and **Claude Opus 5.5** (Anthropic). The idea, the requirements from day-to-day lab work and all decisions come from me. Every feature is covered by automated tests (**183 on macOS, 54 on Linux**) and the Smart Extract evaluation corpus.

## License

ChemJournal is released under the [MIT License](LICENSE). Bundled third-party software: MathJax (Apache 2.0), Preact (MIT), htm (Apache 2.0), pdf.js (Apache 2.0), Electron (MIT) – license texts in `linux/src/renderer/vendor/` and `macos/ChemJournal/Resources/MathJax/`.

ChemJournal is a personal project, not affiliated with Apple, PubChem, Zotero or any publisher. Always double-check calculated quantities before you weigh anything out.
