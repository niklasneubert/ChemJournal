# Changelog

🇩🇪 [Deutsche Version](CHANGELOG.de.md)

## 1.4.0 – 28 November 2026 (macOS)

- Continue an AI conversation after reopening ChemJournal. Antigravity uses a dedicated ChemJournal project. The selected agent receives journal text and measurements as context. Linked files are referenced by name.
- Select multiple experiments in the desired order and export them as one PDF. Right-click a tag to change its color, rename it or delete it.
- Choose which fields to include when duplicating an experiment. Yield, observations and analysis are off by default. Analysis cards support several levels of nesting, with horizontal drag distance controlling the intended depth.
- Link an XLSX, CSV or TSV inventory to a project and map its CAS and location columns. The reagent table looks up storage locations by CAS number and offers a choice when several match. Drag the storage column wider to read long entries.
- NMR Simulation, SciFinder and the selected assistant have separate toolbar buttons. Choose the assistant in Settings. Click anywhere on the additional-details or copy-options heading to expand it.
- Daily backups cover the last 30 days. One rolling monthly backup also survives longer breaks. An older monthly copy is retired only after ChemJournal verifies its replacement.

## 1.3.0 – 25 November 2026 (macOS)

- Reworked the workup and analysis forms. Frequently used fields appear first, with additional details available on demand. Liquid–liquid extraction and HPLC/UHPLC have dedicated forms.
- Added cyclic voltammetry with electrode and electrolyte details, scan parameters, and peak-potential evaluation. HPLC, GC-MS and LC-MS have distinct method icons.
- Earlier analysis entries retain their recorded values and linked files when opened in the revised forms. Calculations such as optical rotation and Stern–Volmer fits now check the required inputs.

## 1.2.3 – 24 November 2026 (macOS)

- Show an optional storage column beside the reagent name. Tick a reagent as added, or drag the whole row to change its position. The reference reagent and its calculated equivalents stay consistent.
- Fixed a crash that could occur when switching experiments or editing a table after a row had moved or been removed.
- Since the previous public release, the Mac app also includes integrated web tools and AI chat, Stern–Volmer analysis with a plot, and improved unit formatting in PDF exports.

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
