# Changelog

🇩🇪 [Deutsche Version](CHANGELOG.de.md)

## 1.6.6 – 20 December 2026 (macOS and Linux)

### Smart GFS backups, image deduplication & gzip compression

- **96 % smaller backups & version history:** real-world analysis showed reaction scheme images (`reactionImageData`)
  accounted for **96.6 %** of each backup file and were duplicated across every snapshot. ChemJournal now stores each
  unique image once in a shared content-addressed binary store (`BackupBlobs/<sha256>.bin`) and compresses backup and
  version JSONs using standard RFC-1952 gzip (`.json.gz`, readable with `gunzip` and `node:zlib`).
  - Measured on a copy of a real journal (`22` backups + `306` versions): **`139.6 MB` → `4.5 MB` (-96.8 %)** while
    keeping full byte-for-byte restore fidelity.
- **Tiered Grandfather–Father–Son (GFS) retention** – short-term granularity plus reliable long-term restore points:
  - **0–7 days:** all daily backups kept
  - **8–30 days:** newest backup per ISO week
  - **31–365 days:** newest backup per month
  - **> 1 year:** newest backup per year (up to 3 years)
  - Newest backup is always preserved; unchanged daily duplicates are skipped automatically.
  - Manual backups keep the **10 newest**; safety backups keep the **5 newest** per type.
  - Per-experiment version history: `< 24 h` all, `1–14 d` daily, `15–90 d` weekly, `> 90 d` monthly, pinned always kept
    (max `200` unpinned per experiment).
- **Lossless automatic migration & safe GC:** legacy `.json` backups and version snapshots stay readable and are
  migrated to `.json.gz` + `BackupBlobs/` **only after passing a verified roundtrip decode**. Orphan blob garbage
  collection aborts safely if any snapshot cannot be parsed. On macOS, a **Speicher optimieren** (*Optimize storage*)
  button is also available in *Settings › Storage & Backups*.

### Complete English translation audit

- Added **113+ missing English strings** to macOS `Localizable.xcstrings` (total: **814 keys**).
- Added **202 missing English strings** to Linux `i18n.js` covering Zotero, share management, per-agent AI permissions,
  Shell/Python opt-in, sidebar multi-select, PDF preview, UV/Vis/fluorescence/CV/DPV file plotting, storage overview,
  and GFS backups.

---

## 1.6.5 – 20 December 2026 (macOS; Linux version-aligned)

### Storage overview (macOS)

- **New *Speicherplatz* settings tab:** shows the total disk footprint of ChemJournal (`ChemJournal.app`, journal
  files, daily backups, version history, drawings, AI chat, CAS & NMR databases, and temporary files/caches) with an
  interactive SwiftUI **donut chart**, a **horizontal segmented bar**, per-category percentages, Finder reveal buttons,
  and a safe one-click cleanup for temporary files & caches (never touches journal data, backups, or versions).

### UI polish & fixes (macOS)

- **Settings window overhaul:** replaced the legacy `TabView` toolbar with a custom, rock-solid header bar featuring a
  smooth sliding `matchedGeometryEffect` active indicator – eliminating tab-bar flicker when switching categories.
- **Deleted experiments divider fix:** replaced `HSplitView` with `HStack` + `Divider()` so the vertical separator
  stops cleanly below the settings header bar.
- **Smooth sidebar multi-select:** removed `isSelectingForExport` from the sidebar `List` `.id(...)` and kept
  `NavigationLink` rows stable, eliminating project-header flicker and enabling smooth spring animations for checkboxes,
  order badges, and the bottom action bar.
- **Spectrum plot hover fix:** locked the `SpectrumChartView` header height and widened the left y-axis margin so
  hovering over UV/Vis, fluorescence, CV, or DPV curves never shifts the plot vertically.

*(Linux is rebuilt as 1.6.5 for version alignment; the fixes above applied only to the macOS SwiftUI interface.)*

---

## 1.6.4 – 19 December 2026 (macOS and Linux)

### Automatic UV/Vis, fluorescence, CV & DPV plotting

- **Attach raw files and plot automatically – zero manual data entry:** link or drag & drop `.txt` / `.csv` / `.tsv` /
  `.dat` files directly onto **UV/Vis**, **Fluorescence**, or **CV** analysis cards. ChemJournal reads them straight
  from disk (no journal bloat), caches by modification time, and immediately renders the curve inside the card and
  as crisp vector SVG graphics in **PDF exports**.
- **Native instrument format support:**
  - **Shimadzu UVProbe** (`.txt`, `.spc - RawData`): tab-separated UV/Vis spectra; empty/saturated absorbance rows are
    skipped cleanly.
  - **Shimadzu LabSolutions RF-6000** (`.txt`): emission/excitation fluorescence spectra including extracted metadata
    (`Instrument`, `Spectrum Type`, `λex`).
  - **PalmSens PSTrace CV & DPV** (`.csv` / `.txt`): UTF-16 LE with leading & trailing BOM, scientific notation,
    automatic `V`/`µA` unit detection, CV hysteresis loop order preserved, and automatic DPV detection.
  - **Generic two-column fallback:** tab, semicolon, comma, or whitespace with `.` or `,` decimal separators.
- **Interactive plotting & multi-file overlays:** gridlines, rounded axis ticks, zero crosshairs for electrochemical
  curves, peak detection (`λmax`, `λem,max`, `Imax`/`Imin`), **live hover readout** (macOS), and automatic color-coded
  **overlays with toggleable legend** when multiple files are linked to the same card.

### Fixes & polish

- Renamed German column-chromatography recovery label from *"Wiederfindung"* to **"Ausbeute"** (macOS & Linux).
- Fixed AI chat `LabToolCall` decoding when models send numeric or boolean JSON values inside `values` (macOS).
- Fixed README Markdown table rendering for the CV plot `ipa/ipc` alt text.

---

## 1.6.3 – 19 December 2026 (macOS and Linux)

### Zotero library integration

- **Link local Zotero libraries directly in *Manage shares*:** click **Zotero …** to connect your default
  `~/Zotero` library with one click (or choose any custom Zotero data directory containing `zotero.sqlite` and
  `storage/`). Each linked library displays live item/PDF counts, supports enabling or revoking access via the
  same toggle as folders, and includes a **collection picker** (*All collections* or any specific collection
  including sub-collections).
- **100 % offline, strictly read-only snapshot access:** every query copies `zotero.sqlite` (plus `-wal` / `-shm`)
  to a private temporary directory, opens it read-only (`SQLite3` on macOS, built-in `node:sqlite` on Linux), and
  immediately deletes the copy – a running Zotero instance is never locked or modified. Whole-library links also
  expose `storage/` for direct reading; single-collection links keep unrelated PDF folders hidden.
- **New native AI lab tool `zotero` (for Claude Code, Codex & Antigravity):**
  - `action: "collections"` lists all Zotero collections with hierarchy paths and item counts.
  - `action: "search"` (default) searches titles, authors, years, journals, DOIs, abstracts, tags, collections and
    PDF filenames, returning exact bibliographic metadata and local PDF paths.
  - `action: "fulltext"` (macOS) additionally searches inside the linked PDF full texts via `ChatLiterature`.
- **Backward-compatible storage:** saved in `Freigaben.txt` as `zotero: <path>` (optional `| collection=<KEY>`)
  and `# zotero-off: <path>` when revoked.

---

## 1.6.2 – 19 December 2026 (macOS and Linux)

### AI chat

- **Full feature and permission parity for Claude Code, Codex and Antigravity:** all three agents now support
  multiple named conversations, shared folders/files (`Freigaben.txt`), local Bruker `acqus` metadata extraction,
  the shared file index, local literature search, all 20 native ChemJournal JSON lab tools, opt-in Shell / Python
  access (default **off**), active amber warning pill, and safe inline local images/plots (including `~/.claude`
  and `~/.codex` roots).
- **Per-agent permission toggles in Settings:** each agent (`Claude Code`, `Codex`, `Antigravity`) now has its own
  independent persistent settings for:
  - Shared folders and files (`Freigaben.txt`)
  - Native ChemJournal lab tools (JSON protocol only, no Shell/MCP)
  - Shell / Python for analyzing shared files (opt-in, default off, disabled when shared files are off)
  - Inline local images & plots in chat
- **Compact graphical shared-sources manager:** clicking **Manage shares** opens a compact sheet where folders and
  files are added via native pickers (no manual path typing), individually enabled or revoked via toggles (stored
  backward-compatibly as `# off: <path>` in `Freigaben.txt`), revealed in the file manager, or removed. Missing
  paths are clearly marked.
- **Enforced CLI guardrails across all agents:**
  - **Claude Code:** `--tools ""` without folders; `--tools "Read,Glob,Grep" --add-dir …` with shared folders;
    `--tools "Read,Glob,Grep,Bash"` + `--disallowedTools` (`rm`, `rmdir`, `sudo`, `chmod`, `chown`, `curl`, `wget`,
    `ssh`, `scp`) only when Shell opt-in is enabled.
  - **Codex:** `--sandbox read-only` + `--disable shell_tool` without Shell; `--sandbox workspace-write` +
    `--add-dir …` with Shell opt-in (`computer_use`, `browser_use`, `in_app_browser` and `apps` stay disabled).
  - **Antigravity:** unchanged `--sandbox` + `--mode plan` (off) / `--mode auto` + `command(*)` + deny list (on).

### Sidebar & PDF export

- **Multi-select directly in the sidebar:** click the new **Select** button (`checkmark.circle`) in the sidebar
  toolbar (or right-click an experiment → *Mark for PDF export*) to pick multiple experiments in exact order.
  Selected experiments show numbered order badges (`1`, `2`, …); a bottom action bar provides **All**, **Clear**,
  **Done**, and **Export as PDF**. Leaving selection mode automatically clears the selection and hides the bar/badges.
- **Mini-PDF preview & drag-and-slide reorder dialog:** exporting multiple experiments (from the sidebar, the
  menu-bar selection sheet, or a multi-experiment project) opens a preview window with real rendered A4 first-page
  thumbnails, page counts, hover-to-remove buttons, and live drag-and-slide reordering (plus `‹`/`›` arrow fallbacks)
  before combining the PDFs in the exact chosen order.

---

## 1.6.1 – 19 December 2026 (macOS and Linux)

> **Linux 1.6.1 parity release:** Linux now catches up from `1.2.2` to `1.6.1`, bringing **all** features added
> across `1.2.3`, `1.3.0`, `1.4.0`, `1.5.0`, `1.5.1`, `1.6.0` and `1.6.1` (optional storage column, added
> checkboxes, drag-to-reorder reagent rows, Stern–Volmer analysis with SVG plot, reworked analysis forms with
> collapsible additional details, liquid–liquid extraction, HPLC/UHPLC, cyclic voltammetry with SVG plot,
> custom method icons, project XLSX/CSV/TSV chemical inventory lookup, selective duplication, tag recoloring,
> multi-level analysis nesting, batch PDF export, rolling monthly backups, UV/Vis `mol/L`/`mM`/`µM` units,
> bundled offline QM-NMR simulator with 2D NMR / 3D-GNN / 8×–45× speedup, multi-conversation AI chat with
> 20 native JSON lab tools, opt-in Shell/Python toggle with sandbox + deny list, `Shift + Enter` composer,
> inline local images/plots, and overflow fixes). Note: to run the offline NMR simulator on Linux, provide a
> Python 3 environment with RDKit, NumPy and FastAPI (e.g. `~/.local/share/ChemJournal/nmr_venv/bin/python3`
> or `NMR_PYTHON`).

### AI chat

- **Optional Shell / Python access for shared files (opt-in, default off):** a new persistent toggle in the chat
  sidebar lets you allow `run_command`, Shell and Python strictly for listing shared folders, extracting archives
  (e.g. `.zip`) into a temporary/scratch directory, and reading, analyzing or plotting files including binary raw data
  (e.g. Bruker NMR `fid`/`1r`). When enabled, an orange **“Shell / Python active”** badge with a one-click disable
  button appears above the composer.
  - **Off (default):** unchanged strict restriction (no Shell, no `run_command`, no Python) and `--mode plan`.
  - **On:** runs inside `--sandbox` with `--mode auto`, `command(*)` in `permissions.allow`, and an explicit
    `permissions.deny` list (`rm`, `rmdir`, `sudo`, `chmod`, `chown`, `curl`, `wget`, `ssh`, `scp`). Original files
    must not be modified, and all 20 native ChemJournal tools remain strictly restricted to the JSON protocol (no
    Shell/MCP). Active opt-in is now also preserved across follow-up turns after native tool calls.
- **`Shift + Enter` inserts a newline without sending:** the composer now uses a dedicated AppKit `NSTextView` wrapper
  (`keyCode` 36 and Numpad 76 with Shift or Option insert `\n` at the cursor or replace the active selection).
  `Enter` and `⌘↩` still send; `Tab` and `Shift + Tab` keep focus navigation; active IME composition
  (`hasMarkedText`) is never interrupted. Height grows smoothly up to 10 lines with side-effect-free measurement
  (preventing auto-scroll jumps or line jitter when typing spaces or text).
- **Inline local images & plots:** Markdown images (`![alt](/path/to/plot.png)` or `file://`) and local image links
  from allowed directories (Antigravity brain folders, ChemJournal AI workspace, temp folders, and folders listed in
  `Freigaben.txt`) now render directly inline (`.png`, `.jpg`, `.jpeg`, `.gif`, `.webp`, `.svg` up to 15 MB) with a
  cached Base64 data URI and a light backdrop for dark-mode readability of matplotlib plots. Clicking an image or its
  local link opens the original file in Preview. Filenames with underscores are protected from italic formatting, and
  code blocks stay untouched.

### Fixed

- **Chat message overflow:** long unbroken strings (such as `nmr_simulate` JSON notice boxes and long `file://`
  paths) no longer spill past chat bubbles or the window edge (`box-sizing: border-box`, `overflow-wrap: anywhere`,
  `overflow-x: hidden`, and width-bounded `pre`, `table` and display MathJax containers).

## 1.6.0 – 15 December 2026 (macOS)

### Offline NMR simulator

- **8×–45× faster simulation engine:** conformer and quantum-mechanical solver optimizations reduce average runtime
  across a 91-molecule benchmark from ~785 ms to ~96–104 ms (e.g. testosterone from 45.7 s down to ~0.6–0.7 s) with
  no accuracy loss.
- **2D NMR spectra end-to-end:** added interactive **COSY**, multiplicity-edited **HSQC** (distinguishing CH/CH₃ from
  CH₂), and 3D-Karplus **HMBC** correlation spectra in both backend and spectrum viewer.
- **Local 3D-MPNN graph neural network + MLP shift ensemble:** integrated a pure-NumPy 3D message-passing neural
  network alongside the existing MLP and NMRShiftDB2 HOSE predictors – still 100 % offline on CPU.
- **Measured accuracy gains (91-molecule benchmark sprint):** calibrated Haasnoot–de Leeuw–Altona Karplus parameters,
  nucleus-aware HOSE/MLP blending, and functional-group ¹H/¹³C increments reduced errors on the 19-molecule
  ChemJournal reference set (¹H MAE 0.237 → 0.212 ppm, ¹³C MAE 2.291 → 2.076 ppm, J MAE 0.917 → 0.810 Hz;
  long-range ⁴J+ MAE 0.374 → 0.206 Hz).

## 1.5.1 – 8 December 2026 (macOS)

### AI chat & lab tools

- **Multiple named conversations:** create, switch between and rename separate Antigravity chats with independent
  history, sessions and drafts. Existing single-chat transcripts migrate automatically.
- **Folder sharing & local raw-data helpers:** share files or folders via `Freigaben.txt` (single files are isolated
  as temporary copies). ChemJournal indexes shared filenames, searches local PDF/text/Markdown literature directly
  with file and page references, and reads Bruker `acqus` metadata from nested `.zip` archives locally.
- **Native ChemJournal lab tools:** added 20 structured JSON tools (search, calculator, unit conversion, reagent and
  yield math, Smart Extract, CAS lookup, inventory lookup, analysis methods, NMR parse/solvents/simulate/JCAMP export,
  structure analyze/export, PDF/experiment export, open tool views) with automatic fallback if an external tool call
  is auto-denied.

### Units & PDF export

- **UV/Vis concentration units:** switch between `mol/L`, `mM` and `µM` in UV/Vis entries (values stay stored in base
  unit `mol/L` with 4-digit display formatting). Both the analysis card summary and PDF export follow the selected
  unit.

## 1.5.0 – 28 November 2026 (macOS)

### Built-in offline NMR simulator

- **Replaces the external website link** with a fully embedded, 100 % offline quantum-mechanical ¹H, ¹³C and DEPT-135
  NMR simulator directly inside ChemJournal (OpenChemLib 2D structure editor with stereochemistry, RDKit ETKDGv3
  conformer ensembles with Boltzmann weighting, NMRShiftDB2 HOSE + ML hybrid shifts, Haasnoot–de Leeuw–Altona
  couplings, exact spin-Hamiltonian simulation including second-order effects, interactive zoom/scaling/integrals,
  D₂O shake, solvent residual peaks, bidirectional atom-signal highlighting, and ACS/RSC/JCAMP-DX/CSV/SVG/JSON
  export).
- **Automatic local server lifecycle:** starts the local simulation backend automatically when opening the NMR tab
  (fixing a startup `Swift.CancellationError` race condition).
- **Named projects & multi-tab workflow:** save and reopen named molecule/simulation projects so structures do not
  need to be redrawn, and open multiple NMR tabs simultaneously.

## 1.4.0 – 28 November 2026 (macOS)

### AI chat & dedicated workspace

- **Persistent conversations:** resume AI conversations right where you left off after reopening ChemJournal.
  Antigravity now runs inside a dedicated ChemJournal project.
- **Rich journal context:** the selected agent receives up-to-date journal text and measurements as context (synced
  only when changed); linked analysis files are referenced by filename without exposing unrelated folders.
- **Separate toolbar buttons:** NMR Simulation, SciFinder and the configured AI assistant each have their own toolbar
  button; choose the active assistant and chat mode in *Settings › General*.

### Project chemical inventory

- **Link XLSX, CSV or TSV inventories per project:** map the CAS and storage-location columns once; the reagent table
  automatically looks up storage locations by CAS number and lets you pick when multiple bottles/locations match.
- **Wider storage column:** drag the storage column wider to read long cabinet or shelf descriptions comfortably.

### PDF export, duplication & tags

- **Batch PDF export:** select multiple experiments across the journal, arrange them in the desired order and export
  them as one combined PDF while preserving each experiment's project header, page breaks and footer.
- **Selective duplication:** choose exactly which fields to include when duplicating an experiment (yield, observations
  and analysis entries are unchecked by default).
- **Tag management:** right-click any tag to change its color, rename it or delete it across the entire journal.

### Purification & analysis

- **Multi-level nesting:** nest analysis cards several levels deep; the horizontal drag distance determines the
  intended indentation level, and outdenting moves the whole branch cleanly.
- **Easier expansion:** click anywhere on the “Additional details” or copy-options heading row to toggle it open or
  closed.

### Backups & reliability

- **Daily + rolling monthly backups:** keeps daily backups for the last 30 days plus one rolling monthly backup that
  survives longer breaks. An older monthly backup is only retired after its replacement has been verified readable.

## 1.3.0 – 25 November 2026 (macOS)

### Purification & analysis forms

- **Streamlined card layouts:** frequently used fields now appear at the top of each form, while secondary parameters
  live inside a collapsible “Additional details” section.
- **New dedicated forms:** added tailored forms for **liquid–liquid extraction** and **HPLC/UHPLC**.
- **Cyclic voltammetry (CV):** new method capturing electrodes, electrolyte, scan parameters and peak-potential
  evaluation, complete with an interactive voltammogram view and embedded vector graphics in PDF exports.
- **Distinct method icons:** added custom icons for CV and HPLC and refined the GC-MS and LC-MS icons for quick
  visual distinction.

### Validation & compatibility

- **Safer calculations:** optical rotation and Stern–Volmer fits now validate all required inputs before computing.
- **Backward compatibility:** older analysis entries keep all previously recorded values and linked files when opened
  in the revised forms.

## 1.2.3 – 24 November 2026 (macOS)

### Reagent table

- **Optional “Storage” column** next to the reagent name for quick bench reference.
- **Check off added reagents:** tick each reagent once weighed/added to track progress during a reaction.
- **Drag entire rows to reorder:** move reagents up or down smoothly while keeping the reference reagent and all
  calculated equivalents consistent.

### Integrated tools, analysis & formatting

- **Integrated web tools & AI chat:** open NMR prediction, SciFinder and your preferred AI assistant as tabs inside
  ChemJournal, or chat directly with locally installed agents (Claude Code, Codex, Antigravity) with model selection
  and login status in *Settings › General*.
- **Stern–Volmer analysis:** new method in “Purification & analysis” with its own icon, linear fit evaluation and
  plot.
- **LaTeX & PDF export improvements:** LaTeX formula rendering across text fields, analysis cards and PDF summaries
  (with plain-text titles in the sidebar) and cleaner unit formatting for `n`, `V` and `m` in PDF exports.

### Fixed

- **Crash on table edits/switching:** resolved a crash that could occur when switching experiments or editing a table
  right after a row had been moved or removed.

## 1.2.2 – 5 November 2026 (macOS and Linux)

- **Hyphenated methods GC-MS and LC-MS** in “Purification & analysis” (analysis group), each with its own form: GC-MS
  with column, temperature program, carrier gas, ionization (EI/CI/FI), mass range, retention times, purity and m/z
  signals; LC-MS with column, eluent/gradient, flow, ionization (ESI/APCI/APPI), mode, retention times, ion, m/z found
  and purity. New icons (chromatogram peak with mass spectrum). Older file lists with “GC-MS” or “LC-MS” in the file
  name are assigned to the matching method.
- **Fixed (macOS):** a newly typed name in the reagent or yield table was lost when you switched directly to another
  experiment (it was only saved when leaving the field). Every keystroke is now saved immediately; formatting (e.g.
  H₂O) is still applied when you leave the field.
- **Fixed (macOS):** the detached calculator was light while ChemJournal was in dark mode – it now follows
  *View › Appearance*.
- **Fixed (macOS):** when scrolling slightly, an experiment's title was cut off hard at the bottom edge of the toolbar.
  Content now slides softly under the toolbar.

## 1.2.1 – 3 November 2026 (macOS and Linux)

### Calculator

- **New in the toolbar:** a small calculator for + − × ÷, brackets, power, square root, percent and sign change –
  with correct operator precedence and a live intermediate result while you type.
- **Edit the calculation:** click into the calculation line, move the cursor with ← →, delete characters with the
  delete key; digits and operators are inserted at the cursor. After “=” the calculation stays and can be changed,
  the result updates immediately. Return calculates, typed `*` and `/` become × and ÷.
- **Floating:** drag the calculator away by its edge – it detaches into a small window with a close button and
  stays open until you close it. On Linux it floats inside the ChemJournal window.
- **Decimal separator** point (default) or comma: *Settings › General › Calculator*. When typing, both point and
  comma are always accepted as decimal separator.

### Tags

- **21 instead of 11 colors:** ten new, clearly distinct colors (gold, lime, fuchsia, olive, coral, navy, slate,
  forest, wine, lavender), each with its own shade for light and dark mode. A tag has the same color on Mac and
  Linux. Because there are more colors now, existing tags get a new color once.

### Icons

- **Newly drawn icons** for purification and analysis that show what the method or its spectrum looks like: column
  with bands, TLC plate, chromatogram (GC), crystals, still, NMR multiplets, IR bands, UV/Vis absorption bands, MS
  stick spectrum, EPR derivative signal, Bragg reflection (XRD) and [α] in a rotation arrow (optical rotation); plus
  new icons for “Scale” and the calculator.

### Fixed

- **Dragging the name column wider or narrower** (reagent and yield tables): on the Mac the divider jumped back and
  forth instead of following the mouse. It now follows smoothly; on Linux the table is redrawn at most once per frame
  while dragging.

### Compatibility

- Same file format as 1.2. The calculator setting is stored per computer.

## 1.2 – 2 November 2026 (macOS and Linux)

### Purification & analysis

- **Reorder by dragging:** hold the colored stripe on the left of a card and drag the card where you want it.
- **Nest entries:** drag a card to the right – or use ⋯ › “Nest under” – to place it under another entry (e.g. TLC
  and column under the product's ¹H NMR). Nested entries are indented, collapse together with their parent and move
  with it. Drag left or choose “Move out” to undo. Older versions simply show such entries one below the other.
- **Fixed:** “Add” copied the values and sample from the last entry of the same method. New entries are now always
  empty.

### Smart Extract

- More accurate with supporting information: compositions inside the amount brackets (“97 % (w/w) A, 3 % B,
  157 mg”), yields in brackets, “0.20 mmol scale”, procedure labels (GPA–GPH), precipitation/trituration/
  acidification, NMR samples and aliquots, hyphenation after locants. On 334 hand-checked SI paragraphs:
  87.8 % → 93.3 % correct rows with far fewer extra rows; the control sets are unchanged.

### Other

- New app icon.

### Compatibility

- Same file format as 1.1. Version 1.1 can open journals edited with 1.2; nested entries then appear one below
  the other, and saving with 1.1 removes the nesting (the entries themselves stay).

## 1.1 – 31 October 2026 (macOS and Linux)

The biggest update since 1.0: switch units with one click, purity, marks and tags, a completely new
“Purification & analysis” section with 14 methods, ReShiki as a free drawing program, and much more.

> **Linux:** version 1.1 is now available for Linux too, with the same features and file format
> (see [Linux](#linux) below for the differences). Please update all your computers to 1.1 – older versions
> don't know the new fields (purity, marks, tags, purification & analysis) and would drop them when they save.

### Reagent and yield tables

- **Units with one click:** click the unit in a column header (e.g. “n (mol) ⌄”) to switch between mol/mmol/µmol,
  ml/l/µl and g/kg/mg/µg. The whole column then shows its values in that unit, and you type in it directly. The
  choice is remembered. Values are still stored in mol/ml/g – the file format and all calculations stay the same,
  and “m theor.” follows the chosen unit.
- **Purity:** new column “Purity (%)” (empty = 100 %). n is the amount of the pure substance and drives the
  equivalents; m is the amount to weigh out (m = n · M / purity), V = m / d. Example: NaH 60 % in mineral oil,
  9 mmol → 360 mg. The PDF shows the purity after the name, e.g. “Carbazole (95 %)”.

### Reaction scheme

- **ChemDraw opens in landscape** (A4 landscape, a wide window on the screen ChemJournal is on).
- **Edit drawings again for 7 days:** ChemJournal keeps the drawing behind every imported image. “Edit in ChemDraw”
  or a click on the image reopens it; ⌘S replaces the image.
- **ReShiki as drawing program:** [ReShiki](https://reshiki.com) is free and open source. Choose ChemDraw or ReShiki
  as the default in *Settings › General › Reaction Scheme*; the other one is available from the small + next to
  “Reaction Scheme”. The workflow is the same as with ChemDraw: draw, press ⌘S – the image is imported and the mode
  ends; ⌘D and “Stop” work the same way. A saved drawing always opens in the program it was drawn with.
- **Copy and paste the image:** the “Copy” button on the image puts it on the clipboard; in another experiment,
  “Paste from clipboard” inserts it – and it stays editable in the drawing program. Pasting also works with images
  from other apps and with drawings copied straight from ChemDraw.
- **Fixed:** pressing ⌘S in ChemJournal during a ChemDraw drawing started an import (“Import failed”) instead of
  saving the journal. If you close the drawing in ChemDraw without importing, ChemDraw mode now ends by itself.

### Procedure and observation

- **Bold compound numbers:** “(1)”, “(12)” or “(2a)” appear bold and without parentheses in the preview and the
  PDF, as in publications. Quantities such as “(20 mL)”, “(2 h)” or “(95%)” stay as they are.

### Organising experiments

- **Mark** experiments with a star (in the experiment or by right-clicking it in the sidebar).
- **Your own tags**, each name with a fixed colour: add, remove, rename or delete everywhere.
- **Filter** the sidebar: marked experiments only and/or one tag; a bar shows the active filter.
- The search finds tags, with or without “#”.

### Purification & analysis (replaces “Analysis & data”)

- **Any number of entries per stage**, each with its own form, a “sample” field and linked files (folders for
  NMR raw data too, drag & drop, “Show in Finder”, a warning when a file is missing).
- **14 methods in three groups:**
  - Chromatography & purification: column chromatography (LC), thin-layer chromatography (TLC),
    gas chromatography (GC), recrystallisation, distillation
  - Analysis: NMR, IR, UV/Vis and EPR spectroscopy, mass spectrometry, X-ray diffraction (XRD)
  - Other: melting point, optical rotation, other
- **NMR:** several nuclei/experiments per entry (e.g. one file with ¹H, ¹³C and COSY), frequency, solvent,
  sample mass, temperature, signals, remarks.
- **Calculated values:** mass deviation in ppm (MS), extinction coefficient ε (UV/Vis), recovery in %
  (column, recrystallisation, distillation), specific rotation [α] and optical purity.
- **Suggestions** (⌄) for solvents, ionisation, detection etc.; you can always type your own. A new entry of the
  same method takes over solvent, eluent etc. from the previous one.
- **Collapsed,** every card shows one line as in an experimental section, e.g.
  “¹H-NMR (400 MHz, CDCl₃, 12 mg): δ = 7.95 (d, J = 8.4 Hz, 2H) …” or “[α]D²⁰ = +25.3 (c 1.00, CHCl₃)”; the ⋯ menu
  copies it, duplicates the card or moves it.
- **PDF:** a new “Purification & analysis” section with these lines. The search covers them too (“HRMS”, “CDCl₃” …).
- **Older journals:** previously linked files become entries automatically (the method is guessed from file name
  and description) and are still saved as a plain file list as well.

### Settings and data

- **CAS database:** molar mass and density can be edited right in the table; edited values count as your own and
  take precedence over PubChem.
- **Backups:** daily backups are kept for 30 days (previously also one per month for a year). Manual backups are
  always kept.
- **Drawing program** for reaction schemes (see above).

### Interface and speed

- The toolbar buttons “New” and “Filter” show their names in “Icon and Text” mode (right-click the toolbar).
- The copy button on the reaction image is easy to see in dark mode, too.
- **Faster search:** about 2.5× faster with large journals; the sidebar no longer recomputes the search when
  nothing has changed (e.g. when you select an experiment).

### Linux

Linux 1.1 has all of the above, with these differences:

- **ReShiki is the drawing program** (ChemDraw doesn't exist for Linux): “Draw in ReShiki”, then **Ctrl+S** in
  ReShiki – the image is imported and the mode ends; Ctrl+D and “Stop” work as on macOS, and saved drawings can be
  reopened for 7 days. ChemJournal finds ReShiki on the `PATH`, in `~/.local/bin`, `/opt` or as an AppImage in
  `~/Applications` or `~/Downloads`; otherwise choose it in *Settings › General*.
- Keyboard shortcuts use **Ctrl** instead of ⌘; “Show in Finder” is “Show in file manager”.
- Not on Linux: the ChemDraw-specific items (landscape window, pasting ChemDraw drawings) and the toolbar
  label setting (the Linux toolbar has no “Icon and Text” mode).
- Version 1.1 for Linux was checked on macOS with the same program code (automated tests and an interface test),
  not yet on a Linux computer.

### Compatibility

- macOS 15 (Sequoia) or newer, Apple Silicon and Intel; Linux x86_64 and ARM64 (AppImage or tar.gz).
- Existing journals load unchanged. Older ChemJournal versions (macOS or Linux before 1.1) can open a journal
  edited with 1.1 but drop the new fields when they save.

## 1.0.3 – 26 October 2026

Smart Extract handles real procedures from the literature better (95 new paragraphs from open-access articles,
CC BY 4.0): lists like “1a (0.12 mmol), 2a (0.10 mmol)”, amounts before the name, aliases in brackets, molar mass
and density in the quantity bracket, numbered steps, work-up and products. On 28 paragraphs never looked at during
development, completely correct rows went from 83.0 to 85.7 % (macOS) and from 83.9 to 87.5 % (Linux).

## 1.0.2 – 26 October 2026

Every stage shows its own date. Fixed: the column headers of an empty yield table no longer bunch together.

## 1.0.1 – 26 October 2026

Optional English interface, restore backups with one click, several fixes (ChemDraw import only on ⌘S and from
ChemJournal's own document, wide reaction schemes, search, dark mode, dates).

## 1.0.0 – 25 October 2026

First public release: projects, experiments and stages, reagent tables that calculate themselves, CAS autofill from
PubChem, Smart Extract, formulas, search by chemical, PDF export, version history, daily backups, undo/redo, the same
file format on macOS and Linux.
