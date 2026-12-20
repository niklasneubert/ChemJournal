# Änderungen

🇬🇧 [English version](CHANGELOG.md)

## 1.6.6 – 20. Dezember 2026 (macOS und Linux)

### Intelligente GFS-Backups, Bild-Deduplizierung & gzip-Komprimierung

- **Über 96 % weniger Speicherbedarf für Backups & Versionen:** In realen Journals bestanden **96,6 %** jeder
  Backup-Datei aus immer wieder kopierten Reaktionsbildern (`reactionImageData`). Ab sofort speichert ChemJournal jedes
  Bild nur noch **einmal** binär in `BackupBlobs/<sha256>.bin` und komprimiert Backups sowie Versions-Snapshots als
  Standard-gzip (`.json.gz`, identisch auf macOS & Linux).
  - Gemessen auf einer Kopie eines echten Journals (`22` Backups + `306` Versionen): **`139,6 MB` → `4,5 MB` (−96,8 %)**
    bei verlustfreier Wiederherstellung.
- **Gestaffelte GFS-Aufbewahrung (Grandfather–Father–Son)** – kurzfristig fein, langfristig verlässlich:
  - **0–7 Tage:** alle Tagesbackups
  - **8–30 Tage:** neuestes Backup pro Kalenderwoche
  - **31–365 Tage:** neuestes Backup pro Monat
  - **> 1 Jahr:** neuestes Backup pro Jahr (max. 3 Jahre)
  - Das neueste Backup bleibt immer erhalten; unveränderte Tagesduplikate werden übersprungen.
  - Manuelle Backups: max. **10 neueste**; Sicherheits-Backups je Typ: max. **5 neueste**.
  - Versionsverlauf pro Ansatz: `< 24 h` alle, `1–14 Tage` täglich, `15–90 Tage` wöchentlich, `> 90 Tage` monatlich,
    markierte immer (max. `200` unmarkierte pro Ansatz).
- **Verlustfreie automatische Migration & sichere Bereinigung:** Alte `.json`-Dateien bleiben lesbar und werden erst
  nach **erfolgreicher Roundtrip-Prüfung** auf `.json.gz` + `BackupBlobs/` umgestellt. Verwaiste Blobs werden nur
  gelöscht, wenn sämtliche verbleibenden Backups und Versionen lesbar sind. Auf macOS zusätzlich per Klick über
  **„Speicher optimieren“** unter *Einstellungen › Speicherort & Backups*.

### Vollständige englische Übersetzung

- **113+ fehlende englische Einträge** in macOS `Localizable.xcstrings` ergänzt (gesamt: **814 Einträge**).
- **202 fehlende englische Einträge** in Linux `i18n.js` ergänzt (Zotero, Freigaben-Manager, KI-Rechte pro Agent,
  Shell/Python-Opt-in, Seitenleisten-Mehrfachauswahl, PDF-Vorschau, UV/Vis-/Fluoreszenz-/CV-/DPV-Plots, Speicherplatz
  und GFS-Backups).

---

## 1.6.5 – 20. Dezember 2026 (macOS; Linux versionsgleich)

### Speicherplatz-Übersicht (macOS)

- **Neuer Bereich „Speicherplatz“ in den Einstellungen:** zeigt den gesamten Platzbedarf von ChemJournal
  (`ChemJournal.app`, Journal-Daten, tägliche Backups, Versionsverlauf, Zeichnungen, KI-Chat, CAS- & NMR-Daten sowie
  temporäre Dateien/Caches) mit interaktivem **Donut-Diagramm**, **segmentiertem Speicherbalken**, Prozentanteilen,
  Finder-Links und sicherer Ein-Klick-Bereinigung für temporäre Dateien & Caches (Journal, Backups und Versionen
  bleiben unberührt).

### UI-Verbesserungen & Fehlerbehebungen (macOS)

- **Stabile Einstellungs-Leiste ohne Flimmern:** `TabView`-Toolbar durch eine eigene, ruhige Kopfzeile mit sanft
  gleitendem `matchedGeometryEffect`-Indikator ersetzt.
- **Trennlinie bei „Gelöschte Ansätze“ korrigiert:** `HSplitView` durch `HStack` + `Divider()` ersetzt, sodass die
  vertikale Linie sauber unterhalb der Kopfzeile endet.
- **Flüssige Mehrfachauswahl in der Seitenleiste:** kein Neuaufbau der `List` mehr beim Klick auf *Auswählen* –
  Projektnamen und Ordnersymbole flackern nicht mehr, Checkboxen, Badges und Aktionsleiste animieren per `spring`.
- **Ruhiger Hover bei Spektren-Plots:** feste Kopfzeilenhöhe in `SpectrumChartView` und mehr Abstand auf der Y-Achse,
  sodass der Graph beim Überfahren mit der Maus nicht mehr verrückt.

*(Linux wird für Versionsgleichheit ebenfalls als 1.6.5 bereitgestellt; die obigen Fixes betrafen ausschließlich die macOS-SwiftUI-Oberfläche.)*

---

## 1.6.4 – 19. Dezember 2026 (macOS und Linux)

### Automatisches Plotten von UV/Vis-, Fluoreszenz-, CV- & DPV-Dateien

- **Datei anhängen genügt – keine manuelle Eingabe mehr:** `.txt`-, `.csv`-, `.tsv`- oder `.dat`-Messdateien einfach
  auf eine **UV/Vis-**, **Fluoreszenz-** oder **CV-Karte** verknüpfen oder per Drag & Drop ablegen. ChemJournal liest
  sie direkt vom Dateipfad (kein Aufblähen der JSON-Datei), cacht nach Änderungsdatum und rendert die Kurve sofort
  in der Karte sowie als scharfe Vektor-Grafik (SVG) im **PDF-Export**.
- **Direkte Unterstützung realer Geräteformate:**
  - **Shimadzu UVProbe** (`.txt`, `.spc - RawData`): Tab-getrennte UV/Vis-Spektren; leere/gesättigte Zeilen werden
    sauber übersprungen.
  - **Shimadzu LabSolutions RF-6000** (`.txt`): Emissions-/Anregungsspektren inkl. ausgelesener Metadaten (`Gerät`,
    `Spektrentyp`, `λex`).
  - **PalmSens PSTrace CV & DPV** (`.csv` / `.txt`): UTF-16-LE mit führendem und abschließendem BOM, wissenschaftliche
    Notation, automatische `V`/`µA`-Erkennung, erhaltene CV-Hystereseschleife sowie automatische DPV-Erkennung.
  - **Generischer Zwei-Spalten-Fallback:** Tab, Semikolon, Komma oder Leerzeichen mit Punkt oder deutschem Komma.
- **Interaktive Darstellung & Überlagerungen:** Raster, gerundete Achs-Ticks, Nulllinien für CV/bipolare Kurven,
  automatische Peak-Kennwerte (`λmax`, `λem,max`, `Imax`/`Imin`), **Live-Hover-Readout** (macOS) sowie farbige
  **Überlagerung mit klickbarer Legende** bei mehreren Dateien an derselben Karte.

### Fehlerbehebungen & Feinschliff

- Bezeichnung bei Säulenchromatographie von *„Wiederfindung“* auf **„Ausbeute“** geändert (macOS & Linux).
- KI-Chat `LabToolCall`-Parsing erweitert, damit numerische und boolesche JSON-Werte in `values` direkt als Tool-Aufruf
  ausgeführt werden (macOS).
- Markdown-Tabellenfehler im Alt-Text des CV-Plots (`ipa/ipc`) in beiden READMEs behoben.

---

## 1.6.3 – 19. Dezember 2026 (macOS und Linux)

### Zotero-Bibliotheksintegration

- **Lokale Zotero-Bibliotheken direkt in „Freigaben verwalten“ verknüpfen:** Über **Zotero …** lässt sich die
  Standard-Bibliothek (`~/Zotero`) mit einem Klick verbinden oder ein beliebiger Zotero-Datenordner (mit
  `zotero.sqlite` und `storage/`) wählen. Jeder Eintrag zeigt live die Anzahl der Publikationen und PDFs,
  lässt sich per Schalter einzeln **zulassen** oder **entziehen** und bietet einen **Sammlungs-Picker**
  (*Alle Sammlungen* oder gezielt eine Sammlung inkl. aller Untersammlungen).
- **100 % offline & strikt schreibgeschützt:** Vor jeder Abfrage werden `zotero.sqlite` samt `-wal` / `-shm` in ein
  privates Temp-Verzeichnis kopiert, read-only geöffnet (`SQLite3` auf macOS, integriertes `node:sqlite` auf Linux)
  und sofort wieder gelöscht – eine laufende Zotero-Instanz wird niemals gesperrt oder verändert. Bei Freigabe der
  gesamten Bibliothek wird `storage/` mit freigegeben; bei einer einzelnen Sammlung bleibt das übrige
  `storage/`-Verzeichnis verborgen.
- **Neues natives KI-Werkzeug `zotero` (für Claude Code, Codex & Antigravity):**
  - `action: "collections"` listet alle Zotero-Sammlungen inkl. Hierarchiepfad und Eintragsanzahl.
  - `action: "search"` (Standard) durchsucht Titel, Autoren, Jahr, Journal, DOI, Abstract, Tags, Sammlungen und
    PDF-Dateinamen inkl. exaktem lokalem PDF-Pfad.
  - `action: "fulltext"` (macOS) durchsucht zusätzlich die Volltexte der verknüpften PDFs über `ChatLiterature`.
- **Abwärtskompatible Speicherung:** `zotero: <pfad>` (optional `| collection=<KEY>`) bzw. `# zotero-off: <pfad>`
  in `Freigaben.txt`.

---

## 1.6.2 – 19. Dezember 2026 (macOS und Linux)

### KI-Chat

- **Voller Funktions- und Rechte-Gleichstand für Claude Code, Codex und Antigravity:** Alle drei Agenten unterstützen
  nun mehrere benannte Gespräche, Ordner-/Dateifreigaben (`Freigaben.txt`), lokale Bruker-`acqus`-Auswertung,
  Dateisuchindex, lokale Literatursuche, alle 20 nativen ChemJournal-JSON-Laborwerkzeuge, optionale
  Shell-/Python-Freigabe (standardmäßig **AUS**), aktive Warn-Pill sowie sichere Inline-Bilder/Plots (inklusive
  `~/.claude` und `~/.codex`).
- **Individuelle Rechte pro Agent in den Einstellungen:** Für `Claude Code`, `Codex` und `Antigravity` lassen sich
  alle vier Bereiche getrennt und dauerhaft konfigurieren:
  - Ordner- und Dateifreigaben (`Freigaben.txt`) nutzen
  - Native ChemJournal-Laborwerkzeuge erlauben (strikt nur JSON-Protokoll, kein Shell/MCP)
  - Shell / Python für Auswertung freigegebener Dateien erlauben (Opt-in, Standard AUS, gesperrt ohne Dateifreigabe)
  - Lokale Bilder & Plots inline im Chat anzeigen
- **Kompakte grafische Freigaben-Verwaltung:** Ein Klick auf **Freigaben bearbeiten …** öffnet ein übersichtliches
  Fenster, in dem Ordner und Dateien direkt per Auswahldialog hinzugefügt werden (keine Pfadangabe nötig) und sich
  per Schalter einzeln **zulassen** oder **entziehen** lassen (abwärtskompatibel als `# off: <pfad>` in
  `Freigaben.txt`). Fehlende Pfade werden markiert; Einträge lassen sich im Dateimanager anzeigen oder entfernen.
- **CLI-Leitplanken für alle drei Agenten:**
  - **Claude Code:** `--tools ""` ohne Freigaben; `--tools "Read,Glob,Grep" --add-dir …` mit Ordnerfreigaben;
    `--tools "Read,Glob,Grep,Bash"` + `--disallowedTools` (`rm`, `rmdir`, `sudo`, `chmod`, `chown`, `curl`, `wget`,
    `ssh`, `scp`) nur bei aktivem Shell-Opt-in.
  - **Codex:** `--sandbox read-only` + `--disable shell_tool` ohne Shell; `--sandbox workspace-write` +
    `--add-dir …` bei Shell-Opt-in (`computer_use`, `browser_use`, `in_app_browser` und `apps` bleiben aus).
  - **Antigravity:** unverändert `--sandbox` + `--mode plan` (AUS) bzw. `--mode auto` + `command(*)` + Deny-Liste (AN).

### Seitenleiste & PDF-Export

- **Mehrfachauswahl direkt in der Seitenleiste:** Über die neue Schaltfläche **Auswählen** (`checkmark.circle`) in
  der Seitenleiste oder per Rechtsklick (*Für PDF-Export markieren*) lassen sich mehrere Ansätze in gewünschter
  Reihenfolge markieren. Nummerierte Badges (`1`, `2`, …) zeigen die Reihenfolge im PDF; eine Aktionsleiste unten
  bietet **Alle**, **Leeren**, **Fertig** und **Als PDF exportieren**. Beim Verlassen des Auswahlmodus wird die
  Auswahl automatisch geleert und Badges/Leiste werden ausgeblendet.
- **Mini-PDF-Vorschau & Drag-&-Slide-Sortierung:** Vor dem gemeinsamen PDF-Export (aus der Seitenleiste, aus dem
  Menü-Auswahldialog oder bei einem Projekt mit > 1 Ansatz) öffnet sich ein Vorschaufenster mit echten gerenderten
  A4-Mini-Vorschauen samt Seitenanzahl, Entfernen-Button (`×`) und flüssiger Drag-&-Drop-Umsortierung (inkl. `‹`/`›`-Pfeilen).

---

## 1.6.1 – 19. Dezember 2026 (macOS und Linux)

> **Linux 1.6.1 Gleichstand-Release:** Die Linux-Version zieht direkt von `1.2.2` auf `1.6.1` nach und enthält
> **alle** Funktionen aus `1.2.3`, `1.3.0`, `1.4.0`, `1.5.0`, `1.5.1`, `1.6.0` und `1.6.1` (optionale Lagerspalte,
> Zugegeben-Häkchen, Zeilen per Ziehen umsortieren, Stern–Volmer-Analyse mit SVG-Diagramm, überarbeitete
> Analytikformulare mit einklappbaren „Weiteren Angaben“, Flüssig-Flüssig-Extraktion, HPLC/UHPLC,
> Cyclovoltammetrie mit SVG-Grafik, eigene Methodensymbole, projektbezogene XLSX/CSV/TSV-Lagerlisten,
> gezieltes Duplizieren, Tag-Farben ändern, mehrstufige Analytik-Verschachtelung, PDF-Sammelexport, rollierende
> Monatssicherung, UV/Vis-Konzentrationseinheiten `mol/L`/`mM`/`µM`, eingebündelter Offline-QM-NMR-Simulator
> mit 2D-NMR / 3D-GNN / 8×–45× Beschleunigung, Multi-Gesprächs-KI-Chat mit 20 nativen JSON-Laborwerkzeugen,
> optionaler Shell-/Python-Freigabe mit Sandbox + Deny-Liste, `Shift + Enter`-Composer, Inline-Bildern/Plots
> sowie Überlaufschutz). Hinweis: Für den Offline-NMR-Simulator unter Linux wird eine Python-3-Umgebung mit
> RDKit, NumPy und FastAPI benötigt (z. B. `~/.local/share/ChemJournal/nmr_venv/bin/python3` oder `NMR_PYTHON`).

### KI-Chat

- **Optionale Shell-/Python-Freigabe für freigegebene Dateien (Opt-in, standardmäßig AUS):** ein neuer, dauerhaft
  gespeicherter Schalter in der Seitenleiste erlaubt `run_command`, Shell und Python ausschließlich zum Auflisten
  freigegebener Ordner, zum Entpacken von Archiven (z. B. `.zip`) in ein temporäres/Scratch-Verzeichnis sowie zum
  Auslesen, Auswerten und Plotten von Dateien inklusive binärer Rohdaten (z. B. Bruker-NMR-Dateien `fid`/`1r`). Bei
  aktiver Freigabe erscheint über dem Eingabefeld eine orange Pill **„Shell / Python aktiv“** mit direktem
  Ausschalten-Knopf.
  - **AUS (Standard):** unveränderte harte Einschränkung (keine Shell, kein `run_command`, kein Python) und
    `--mode plan`.
  - **AN:** läuft weiterhin in `--sandbox` mit `--mode auto`, `command(*)` in `permissions.allow` sowie einer
    expliziten `permissions.deny`-Sperrliste (`rm`, `rmdir`, `sudo`, `chmod`, `chown`, `curl`, `wget`, `ssh`, `scp`).
    Originaldateien dürfen nicht verändert werden, und alle 20 nativen ChemJournal-Werkzeuge nutzen weiterhin strikt
    nur das JSON-Protokoll (kein Shell/MCP). Die aktive Freigabe bleibt auch in Folgeschritten nach nativen
    Werkzeugaufrufen erhalten.
- **Neue Zeile per `Shift + Enter` ohne Absenden:** Das Eingabefeld nutzt nun einen eigenen AppKit-`NSTextView`-Wrapper
  (`Shift + Enter` bzw. Numpad-Enter und `Option + Enter` fügen `\n` an der Cursorposition ein oder ersetzen eine
  Markierung). `Enter` und `⌘↩` senden weiterhin; `Tab` und `Shift + Tab` behalten ihre normale Fokus-Navigation;
  aktive IME-Kompositionen (`hasMarkedText`) werden nicht gestört. Die Höhe wächst bis zu 10 Zeilen mit
  seiteneffektfreier Messung (kein automatisches Runterscrollen oder Springen der Zeile beim Drücken der Leertaste).
- **Lokale Bilder & Plots direkt inline:** Markdown-Bilder (`![alt](/pfad/plot.png)` oder `file://`) und lokale
  Bildlinks aus erlaubten Verzeichnissen (Antigravity-Brain-Ordner, ChemJournal-KI-Arbeitsordner, Temp-Ordner sowie
  Ordner aus `Freigaben.txt`) werden direkt im Chat als gecachte Base64-Data-URIs dargestellt (`.png`, `.jpg`,
  `.jpeg`, `.gif`, `.webp`, `.svg` bis 15 MB) – inklusive hellem Hintergrund für gute Lesbarkeit transparenter
  Matplotlib-Plots im Dunkelmodus. Ein Klick auf Bild oder Link öffnet das Original in Vorschau. Unterstriche in
  Dateinamen werden nicht mehr als Kursivschrift interpretiert; Codeblöcke bleiben unverändert.

### Behoben

- **Überlauf in Chat-Blasen:** Lange, zusammenhängende Zeichenketten (z. B. JSON-Hinweise von `nmr_simulate` und lange
  `file://`-Pfade) laufen nicht mehr über den Blasen- oder Fensterrand hinaus (`box-sizing: border-box`,
  `overflow-wrap: anywhere`, `overflow-x: hidden` sowie breitenbegrenzte `pre`-, `table`- und MathJax-Blöcke).

## 1.6.0 – 15. Dezember 2026 (macOS)

### Offline-NMR-Simulator

- **8×–45× schnellere Simulations-Engine:** Optimierungen am Konformer-Sampling und am quantenmechanischen Solver
  senken die mittlere Laufzeit über den 91-Molekül-Benchmark von ~785 ms auf ~96–104 ms (z. B. Testosteron von
  45,7 s auf ~0,6–0,7 s) ohne Genauigkeitsverlust.
- **2D-NMR-Spektren Ende-zu-Ende:** interaktive **COSY**-, multiplizitätseditierte **HSQC**- (CH/CH₃ vs. CH₂) und
  3D-Karplus-**HMBC**-Spektren in Backend und Viewer.
- **Lokales 3D-MPNN-GNN + MLP-Ensemble:** ein reines NumPy-3D-Graph-Neural-Network ergänzt das bisherige MLP- und
  NMRShiftDB2-HOSE-Modell – weiterhin zu 100 % offline auf der CPU.
- **Messbare Genauigkeitsgewinne (91-Molekül-Benchmark-Sprint):** kalibrierte Haasnoot–de Leeuw–Altona-Karplus-
  Parameter, kernabhängiges HOSE/MLP-Blending und Inkremente für funktionelle Gruppen verbessern die Ergebnisse auf
  dem 19-Molekül-ChemJournal-Referenzset (¹H MAE 0,237 → 0,212 ppm, ¹³C MAE 2,291 → 2,076 ppm, J MAE
  0,917 → 0,810 Hz; Fernkopplungen ⁴J+ MAE 0,374 → 0,206 Hz).

## 1.5.1 – 8. Dezember 2026 (macOS)

### KI-Chat & Laborwerkzeuge

- **Mehrere benannte Gespräche:** eigene Antigravity-Chats anlegen, wechseln und umbenennen – jeweils mit eigenem
  Verlauf, eigener Sitzung und eigenem Entwurf. Bestehende Einzelgespräche werden automatisch übernommen.
- **Ordner-Freigaben & lokale Rohdaten-Hilfen:** Dateien oder Ordner über `Freigaben.txt` freigeben (Einzeldateien
  werden isoliert als temporäre Kopien bereitgestellt). ChemJournal indexiert freigegebene Dateinamen, durchsucht
  lokale PDF-, Text- und Markdown-Literatur direkt mit Datei- und Seitenangabe und liest Bruker-`acqus`-Messparameter
  aus verschachtelten `.zip`-Archiven lokal aus.
- **Native ChemJournal-Fachwerkzeuge:** 20 strukturierte JSON-Werkzeuge (Suche, Taschenrechner, Einheitenumrechnung,
  Ansatz-/Ausbeuterechnung, Smart Extract, CAS-Abfrage, Lagerabfrage, Analytikmethoden, NMR-Parse/Lösungsmittel/
  Simulation/JCAMP-Export, Strukturanalyse/-export, PDF-/Ansatzexport, Oberflächen öffnen) mit automatischem Fallback,
  falls ein externer Werkzeugaufruf abgelehnt wird.

### Einheiten & PDF-Export

- **UV/Vis-Konzentrationseinheiten:** in UV/Vis-Einträgen zwischen `mol/L`, `mM` und `µM` umschalten (gespeichert
  wird weiterhin in der Basiseinheit `mol/L` mit 4-stelliger Anzeige). Karten-Zusammenfassung und PDF-Export folgen
  automatisch der gewählten Einheit.

## 1.5.0 – 28. November 2026 (macOS)

### Eingebauter Offline-NMR-Simulator

- **Ersetzt den externen Website-Link** durch einen vollständig eingebetteten, zu 100 % offline laufenden
  quantenmechanischen ¹H-, ¹³C- und DEPT-135-NMR-Simulator direkt in ChemJournal (OpenChemLib-2D-Struktureditor inkl.
  Stereochemie, RDKit-ETKDGv3-Konformer-Ensembles mit Boltzmann-Gewichtung, NMRShiftDB2-HOSE + ML-Hybrid-Shifts,
  Haasnoot–de Leeuw–Altona-Kopplungen, exakte Spin-Hamiltonian-Simulation inkl. Effekten 2. Ordnung, interaktives
  Zoomen/Skalieren/Integrieren, D₂O-Shake, Lösungsmittel-Restsignale, bidirektionale Atom-Signal-Zuordnung sowie
  Export als ACS/RSC-Text, JCAMP-DX, CSV, SVG und JSON).
- **Automatischer Server-Start:** Das lokale Simulations-Backend startet automatisch beim Öffnen des NMR-Tabs
  (behebt die Start-Race-Condition `Swift.CancellationError`).
- **Benannte Projekte & Multi-Tab:** Moleküle/Simulationen als benannte Projekte speichern und wieder öffnen, ohne sie
  neu zeichnen zu müssen, sowie mehrere NMR-Simulationen gleichzeitig in Tabs bearbeiten.

## 1.4.0 – 28. November 2026 (macOS)

### KI-Chat & eigenes Projekt

- **Gespräche fortsetzen:** KI-Unterhaltungen bleiben nach dem Schließen erhalten und lassen sich beim nächsten Öffnen
  nahtlos weiterführen. Antigravity nutzt dafür ein eigenes ChemJournal-Projekt.
- **Aktueller Journalkontext:** Der gewählte Agent erhält aktuelle Journaltexte und Messwerte als Kontext (nur bei
  Änderungen neu übertragen); verknüpfte Dateien werden lediglich mit ihrem Namen referenziert.
- **Eigene Symbolleisten-Knöpfe:** NMR-Simulation, SciFinder und der gewählte KI-Assistent besitzen jeweils eine eigene
  Schaltfläche; Assistent und Chat-Modus werden in *Einstellungen › Allgemein* gewählt.

### Projektbezogene Lagerlisten

- **XLSX-, CSV- oder TSV-Lagerlisten verknüpfen:** CAS- und Lagerspalte einmalig zuordnen; die Ansatzgrößentabelle
  schlägt Standorte automatisch anhand der CAS-Nummer nach und bietet bei mehreren Treffern eine Auswahl.
- **Lagerspalte breiter ziehen:** lange Schrank- oder Fachangaben lassen sich bequem lesen.

### PDF-Export, Duplizieren & Tags

- **PDF-Sammelexport:** mehrere Ansätze auswählen, in die gewünschte Reihenfolge bringen und gemeinsam als eine PDF
  exportieren – inklusive Projektkopf, Seitenumbrüchen und Fußzeile jedes Ansatzes.
- **Gezieltes Duplizieren:** beim Kopieren eines Ansatzes lassen sich alle Felder einzeln auswählen (Ausbeute,
  Beobachtungen und Analytik sind standardmäßig abgewählt).
- **Tag-Verwaltung:** per Rechtsklick auf einen Tag Farbe oder Name ändern oder den Tag überall löschen.

### Aufreinigung & Analytik

- **Mehrstufige Verschachtelung:** Analytikkarten lassen sich über mehrere Ebenen unterordnen; die horizontale
  Ziehstrecke bestimmt die Einrücktiefe, und Herauslösen verschiebt den gesamten Zweig sauber mit.
- **Einfacher aufklappen:** „Weitere Angaben“ und die Feldauswahl beim Kopieren reagieren über die gesamte Kopfzeile.

### Backups & Zuverlässigkeit

- **Tages- und Monatssicherungen:** Tagesbackups decken die letzten 30 Tage ab; zusätzlich bleibt eine rollierende
  Monatssicherung über längere Nutzungspausen erhalten. Die ältere Monatskopie wird erst entfernt, nachdem der
  Nachfolger auf Lesbarkeit geprüft wurde.

## 1.3.0 – 25. November 2026 (macOS)

### Aufreinigung & Analytik

- **Aufgeräumte Formulare:** häufig benötigte Felder stehen direkt oben; seltenere Parameter lassen sich bei Bedarf
  unter „Weitere Angaben“ aufklappen.
- **Neue eigene Formulare:** dedizierte Eingabemasken für **Flüssig-Flüssig-Extraktion** und **HPLC/UHPLC**.
- **Cyclovoltammetrie (CV):** neue Methode für Elektroden, Elektrolyt, Scanparameter und Peakpotential-Auswertung,
  inklusive Voltammogramm-Ansicht und Vektorgrafik im PDF-Export.
- **Eigene Methodensymbole:** neue Symbole für CV und HPLC sowie überarbeitete Symbole für GC-MS und LC-MS zur
  schnelleren Unterscheidung.

### Prüfungen & Kompatibilität

- **Sicherere Berechnungen:** Drehwert und Stern–Volmer-Auswertung prüfen alle benötigten Eingaben vor der Berechnung.
- **Rückwärtskompatibilität:** ältere Analytikeinträge behalten alle gespeicherten Werte und Dateiverknüpfungen in den
  überarbeiteten Formularen.

## 1.2.3 – 24. November 2026 (macOS)

### Ansatzgrößentabelle

- **Optionale Spalte „Lager“** direkt neben dem Namen für den schnellen Zugriff am Abzug.
- **Zugegebene Chemikalien abhaken:** Fortschritt während der Reaktionsführung direkt in der Tabelle verfolgen.
- **Ganze Zeilen verschieben:** Chemikalien per Drag & Drop umsortieren; Bezugschemikalie und berechnete Äquivalente
  bleiben dabei konsistent.

### Integrierte Werkzeuge, Auswertung & Darstellung

- **Integrierte Web-Werkzeuge & KI-Chat:** NMR-Vorhersage, SciFinder und der gewählte KI-Assistent als Tabs in
  ChemJournal sowie direkter Chat über lokal installierte Agenten (Claude Code, Codex, Antigravity) inkl. Modellwahl
  und Anmeldestatus in *Einstellungen › Allgemein*.
- **Stern–Volmer-Auswertung:** neue Methode in „Aufreinigung & Analytik“ mit eigenem Symbol, linearer Auswertung und
  Diagramm.
- **LaTeX- & PDF-Verbesserungen:** Formel-Rendering in allen Textfeldern, Analytikkarten und im PDF-Export
  (Seitenleiste als Klartext) sowie lesbarere Einheiten für `n`, `V` und `m` im PDF.

### Behoben

- **Absturz beim Tabellenwechsel/-bearbeiten:** Ein Absturz beim Ansatzwechsel oder beim Bearbeiten einer unmittelbar
  zuvor verschobenen oder entfernten Tabellenzeile wurde behoben.

## 1.2.2 – 5. November 2026 (macOS und Linux)

- **Gekoppelte Methoden GC-MS und LC-MS** in „Aufreinigung & Analytik“ (Gruppe Analytik), jeweils mit eigenem Formular:
  GC-MS mit Säule, Temperaturprogramm, Trägergas, Ionisierung (EI/CI/FI), Massenbereich, Retentionszeiten, Reinheit und
  m/z-Signalen; LC-MS mit Säule, Eluent/Gradient, Fluss, Ionisierung (ESI/APCI/APPI), Modus, Retentionszeiten, Ion,
  m/z gefunden und Reinheit. Neue Symbole (Chromatogramm-Peak mit Massenspektrum). Ältere Dateilisten mit „GC-MS“ bzw.
  „LC-MS“ im Dateinamen werden der passenden Methode zugeordnet.
- **Behoben (macOS):** Ein neu eingetippter Name in den Ansatzgrößen oder bei der Ausbeute ging verloren, wenn man
  danach direkt zu einem anderen Ansatz wechselte (er wurde erst beim Verlassen des Feldes gespeichert). Jetzt wird
  jeder Tastendruck sofort gespeichert; die Formatierung (z. B. H₂O) folgt weiterhin beim Verlassen des Feldes.
- **Behoben (macOS):** Der abgelöste Taschenrechner war im dunklen Modus von ChemJournal hell – er folgt jetzt der
  Einstellung *Darstellung › Erscheinungsbild*.
- **Behoben (macOS):** Beim leichten Scrollen wurde der Titel eines Ansatzes an der Unterkante der Symbolleiste hart
  abgeschnitten. Der Inhalt gleitet jetzt weich unter die Symbolleiste.

## 1.2.1 – 3. November 2026 (macOS und Linux)

### Taschenrechner

- **Neu in der Symbolleiste:** ein kleiner Taschenrechner für + − × ÷, Klammern, Potenz, Wurzel, Prozent und
  Vorzeichenwechsel – mit Punkt-vor-Strich und Zwischenergebnis schon während der Eingabe.
- **Rechnung bearbeiten:** In die Rechnungszeile klicken, mit ← → den Cursor bewegen, mit der Löschtaste Zeichen
  entfernen; Ziffern und Rechenzeichen landen an der Cursorposition. Nach „=“ bleibt die Aufgabe stehen und lässt sich
  ändern, das Ergebnis rechnet sofort mit. Return rechnet, eingetipptes `*` und `/` werden zu × und ÷.
- **Frei schwebend:** Den Rechner am Rand wegziehen – er löst sich als kleines Fenster mit Schließen-Knopf und bleibt
  offen, bis man ihn schließt. Unter Linux schwebt er innerhalb des ChemJournal-Fensters.
- **Dezimaltrennzeichen** Punkt (Standard) oder Komma: *Einstellungen › Allgemein › Taschenrechner*. Beim Tippen
  gelten Punkt und Komma immer als Dezimalzeichen.

### Tags

- **21 statt 11 Farben:** zehn neue, gut unterscheidbare Farben (Gold, Limette, Fuchsia, Oliv, Koralle, Marine,
  Schiefer, Waldgrün, Weinrot, Lavendel), jeweils mit eigenem Ton für hellen und dunklen Modus. Ein Tag hat auf Mac
  und Linux dieselbe Farbe. Durch die größere Auswahl bekommen bestehende Tags einmalig eine neue Farbe.

### Symbole

- **Neu gezeichnete Symbole** für die Analytik und Aufreinigung, die zeigen, wie die Methode bzw. ihr Spektrum
  aussieht: Säule mit Banden, DC-Platte, Chromatogramm (GC), Kristalle, Destille, NMR-Multipletts, IR-Banden,
  UV/Vis-Absorptionsbanden, MS-Strichspektrum, EPR-Ableitungssignal, Bragg-Reflexion (XRD) und [α] im Drehpfeil
  (Drehwert); dazu neue Symbole für „Skalieren“ und den Taschenrechner.

### Behoben

- **Namensspalte breiter/schmaler ziehen** (Ansatzgrößen und Ausbeute): Auf dem Mac sprang die Trennlinie beim Ziehen
  hin und her, statt dem Mauszeiger zu folgen. Jetzt läuft sie gleichmäßig mit; unter Linux wird beim Ziehen
  höchstens einmal pro Bild neu gezeichnet.

### Kompatibilität

- Gleiches Dateiformat wie 1.2. Die Einstellung für den Taschenrechner gilt je Computer.

## 1.2 – 2. November 2026 (macOS und Linux)

### Aufreinigung & Analytik

- **Reihenfolge per Ziehen:** Den farbigen Streifen links an einer Karte gedrückt halten und die Karte an die
  gewünschte Stelle ziehen.
- **Einträge unterordnen:** Eine Karte nach rechts ziehen – oder ⋯ › „Unterordnen unter“ – ordnet sie unter einen
  anderen Eintrag (z. B. DC und Säule unter das ¹H-NMR des Produkts). Untergeordnete Einträge sind eingerückt,
  werden mit dem übergeordneten Eintrag eingeklappt und wandern beim Verschieben mit. Nach links ziehen oder
  „Herauslösen“ macht das rückgängig. Ältere Versionen zeigen solche Einträge einfach wieder untereinander.
- **Behoben:** „Hinzufügen“ hat Werte und Probe vom letzten Eintrag derselben Methode übernommen. Neue Einträge sind
  jetzt immer leer.

### Smart Extract

- Genauer bei Supporting Informations: Zusammensetzungen in der Mengenklammer („97 % (w/w) A, 3 % B, 157 mg“),
  Ausbeuten in Klammern, „0.20 mmol scale“, Vorschrift-Kürzel (GPA–GPH), Fällen/Anreiben/Ansäuern, NMR-Proben und
  Aliquots, Silbentrennung nach Lokanten. An 334 von Hand geprüften SI-Absätzen: 87.8 % → 93.3 % richtige Zeilen,
  deutlich weniger falsche Zusatzzeilen; die Kontrollsets bleiben unverändert.

### Sonstiges

- Neues App-Symbol.

### Kompatibilität

- Gleiches Dateiformat wie 1.1. Version 1.1 kann mit 1.2 bearbeitete Journale öffnen; untergeordnete Einträge
  stehen dann einfach untereinander, und Speichern mit 1.1 hebt die Unterordnung auf (die Einträge selbst bleiben).

## 1.1 – 31. Oktober 2026 (macOS und Linux)

Die größte Aktualisierung seit 1.0: Einheiten per Klick, Reinheit, Markierungen und Tags, ein komplett neuer
Bereich „Aufreinigung & Analytik“ mit 14 Methoden, ReShiki als freies Zeichenprogramm und vieles mehr.

> **Linux:** Version 1.1 gibt es jetzt auch für Linux, mit denselben Funktionen und demselben Dateiformat
> (Unterschiede siehe [Linux](#linux) unten). Bitte alle Rechner auf 1.1 aktualisieren – ältere Versionen kennen
> die neuen Felder (Reinheit, Markierungen, Tags, Aufreinigung & Analytik) nicht und würden sie beim Speichern verwerfen.

### Ansatzgrößen und Ausbeute

- **Einheiten per Klick:** Ein Klick auf die Einheit im Spaltenkopf (z. B. „n (mol) ⌄“) wechselt zwischen
  mol/mmol/µmol, ml/l/µl und g/kg/mg/µg. Die ganze Spalte zeigt dann die Werte in dieser Einheit, und du tippst
  auch direkt in ihr. Die Wahl bleibt nach einem Neustart erhalten. Gespeichert wird weiter in mol/ml/g – das
  Dateiformat und alle Rechnungen bleiben gleich, „m theor.“ rechnet mit.
- **Reinheit:** neue Spalte „Reinheit (%)“ (leer = 100 %). n ist die Stoffmenge des reinen Stoffes, daraus folgen
  die Äquivalente; m ist die einzuwiegende Menge (m = n · M / Reinheit), V = m / d. Beispiel: NaH 60 % in
  Mineralöl, 9 mmol → 360 mg. Im PDF steht die Reinheit hinter dem Namen, z. B. „Carbazol (95 %)“.

### Reaktionsgleichung

- **ChemDraw öffnet im Querformat** (A4 quer, breites Fenster auf dem Bildschirm von ChemJournal).
- **Zeichnungen 7 Tage lang erneut bearbeiten:** ChemJournal hebt zu jedem importierten Bild die Zeichnung selbst
  auf. Mit „In ChemDraw bearbeiten“ oder einem Klick auf das Bild öffnet sie sich wieder; ⌘S ersetzt das Bild.
- **ReShiki als Zeichenprogramm:** [ReShiki](https://reshiki.com) ist kostenlos und quelloffen. In
  *Einstellungen › Allgemein › Reaktionsgleichung* wählst du ChemDraw oder ReShiki als Standard; das andere Programm
  erreichst du über das kleine + neben „Reaktionsgleichung“. Der Ablauf ist derselbe wie bei ChemDraw: zeichnen,
  ⌘S – das Bild wird übernommen, der Modus endet; ⌘D und „Beenden“ funktionieren ebenso. Eine gespeicherte
  Zeichnung öffnet sich immer in dem Programm, mit dem sie entstanden ist.
- **Bild kopieren und einfügen:** Der Knopf „Kopieren“ am Bild legt es in die Zwischenablage; in einem anderen
  Ansatz setzt „Aus Zwischenablage einfügen“ es ein – und es bleibt dort im Zeichenprogramm bearbeitbar. Einfügen
  geht auch mit Bildern aus anderen Programmen und mit direkt aus ChemDraw kopierten Zeichnungen.
- **Behoben:** ⌘S in ChemJournal löste während einer ChemDraw-Zeichnung einen Import aus („Import fehlgeschlagen“),
  statt das Journal zu speichern. Wird die Zeichnung in ChemDraw ohne Import geschlossen, endet der ChemDraw-Modus
  jetzt von selbst.

### Vorgehen und Beobachtung

- **Verbindungsnummern fett:** „(1)“, „(12)“ oder „(2a)“ erscheinen in der Vorschau und im PDF fett und ohne
  Klammern, wie in Veröffentlichungen. Mengen wie „(20 mL)“, „(2 h)“ oder „(95%)“ bleiben unverändert.

### Ansätze ordnen

- **Markieren:** Stern-Knopf im Ansatz oder per Rechtsklick in der Seitenleiste.
- **Eigene Tags** mit fester Farbe je Name: hinzufügen, entfernen, überall umbenennen oder löschen.
- **Filter** in der Seitenleiste: nur markierte Ansätze und/oder ein Tag; eine Leiste zeigt den aktiven Filter.
- Die Suche findet Tags, auch mit „#“.

### Aufreinigung & Analytik (ersetzt „Analyse & Daten“)

- **Beliebig viele Einträge pro Stufe**, jeder mit eigenem Formular, Feld „Probe“ und verknüpften Dateien
  (auch Ordner für NMR-Rohdaten, per Drag & Drop, „Im Finder zeigen“, Hinweis bei fehlender Datei).
- **14 Methoden in drei Gruppen:**
  - Chromatographie & Aufreinigung: Säulenchromatographie (LC), Dünnschichtchromatographie (DC),
    Gaschromatographie (GC), Umkristallisation, Destillation
  - Analytik: NMR-, IR-, UV/Vis- und EPR-Spektroskopie, Massenspektrometrie, Röntgenbeugung (XRD)
  - Weitere: Schmelzpunkt, Drehwert, Sonstiges
- **NMR:** mehrere Kerne/Experimente pro Eintrag (z. B. eine Datei mit ¹H, ¹³C und COSY), Frequenz, Lösungsmittel,
  Probenmasse, Temperatur, Signale, Anmerkungen.
- **Berechnete Werte:** Massenabweichung in ppm (MS), Extinktionskoeffizient ε (UV/Vis), Wiederfindung in %
  (Säule, Umkristallisation, Destillation), spezifischer Drehwert [α] und optische Reinheit.
- **Vorschläge** (⌄) für Lösungsmittel, Ionisierung, Detektion usw.; eigene Eingaben sind immer möglich. Ein neuer
  Eintrag derselben Methode übernimmt Lösungsmittel, Eluent usw. vom vorigen.
- **Eingeklappt** zeigt jede Karte eine Zeile wie in einer Experimentalbeschreibung, z. B.
  „¹H-NMR (400 MHz, CDCl₃, 12 mg): δ = 7.95 (d, J = 8.4 Hz, 2H) …“ oder „[α]D²⁰ = +25.3 (c 1.00, CHCl₃)“; über ⋯
  lässt sie sich kopieren, die Karte duplizieren oder verschieben.
- **PDF:** neuer Abschnitt „Aufreinigung & Analytik“ mit diesen Zeilen. Die Suche findet auch hier („Kieselgel“, „HRMS“ …).
- **Ältere Journale:** Bisher verknüpfte Dateien werden automatisch zu Einträgen (die Methode wird aus Dateiname und
  Beschreibung erraten) und zusätzlich weiter als einfache Dateiliste gespeichert.

### Einstellungen und Daten

- **CAS-Datenbank:** Molmasse und Dichte lassen sich direkt in der Tabelle ändern; geänderte Werte gelten als eigene
  Eingabe und haben Vorrang vor PubChem.
- **Backups:** tägliche Backups bleiben 30 Tage (bisher zusätzlich eines pro Monat für ein Jahr). Manuelle Backups
  bleiben immer.
- **Zeichenprogramm** für Reaktionsgleichungen wählbar (siehe oben).

### Oberfläche und Geschwindigkeit

- Die Knöpfe „Neu“ und „Filter“ in der Symbolleiste zeigen bei „Symbol und Text“ (Rechtsklick auf die Symbolleiste)
  ihren Namen.
- Der Kopieren-Knopf am Reaktionsbild ist auch im Dunkelmodus gut sichtbar.
- **Suche schneller:** bei großen Journalen etwa 2,5-mal schneller; die Seitenleiste rechnet die Suche nicht mehr neu,
  wenn sich nichts geändert hat (z. B. beim Auswählen eines Ansatzes).

### Linux

Linux 1.1 hat alles oben Genannte, mit diesen Unterschieden:

- **Zeichenprogramm ist ReShiki** (ChemDraw gibt es nicht für Linux): „In ReShiki zeichnen“, dann in ReShiki
  **Strg+S** – das Bild wird übernommen und der Modus endet; Strg+D und „Beenden“ funktionieren wie auf dem Mac,
  gespeicherte Zeichnungen lassen sich 7 Tage lang wieder öffnen. ChemJournal findet ReShiki im `PATH`, in
  `~/.local/bin`, `/opt` oder als AppImage in `~/Applications` bzw. `~/Downloads`; sonst unter
  *Einstellungen › Allgemein* wählen.
- Tastenkürzel mit **Strg** statt ⌘; „Im Finder zeigen“ heißt „Im Dateimanager zeigen“.
- Nicht unter Linux: die ChemDraw-eigenen Punkte (Querformat-Fenster, Einfügen von ChemDraw-Zeichnungen) und die
  Beschriftung der Symbolleiste (die Linux-Symbolleiste hat keinen Modus „Symbol und Text“).
- Die Linux-Version 1.1 wurde mit demselben Programmcode auf macOS geprüft (automatische Tests und Oberflächentest),
  noch nicht auf einem Linux-Rechner.

### Kompatibilität

- macOS 15 (Sequoia) oder neuer, Apple-Chip und Intel; Linux x86_64 und ARM64 (AppImage oder tar.gz).
- Bestehende Journale laden unverändert. Ältere ChemJournal-Versionen (macOS oder Linux vor 1.1) können ein mit 1.1
  bearbeitetes Journal öffnen, verwerfen beim Speichern aber die neuen Felder.

## 1.0.3 – 26. Oktober 2026

Smart Extract kommt mit echten Vorschriften aus der Literatur besser zurecht (95 neue Absätze aus
Open-Access-Artikeln, CC BY 4.0): Listen wie „1a (0.12 mmol), 2a (0.10 mmol)“, Mengen vor dem Namen, Aliase in
Klammern, Molmasse und Dichte in der Mengenklammer, nummerierte Schritte, Aufarbeitung und Produkte. Auf 28 nie
angesehenen Absätzen stieg der Anteil komplett richtiger Zeilen von 83,0 auf 85,7 % (macOS) bzw. 83,9 auf 87,5 % (Linux).

## 1.0.2 – 26. Oktober 2026

Jede Stufe zeigt ihr eigenes Datum. Behoben: Spaltenköpfe einer leeren Ausbeute-Tabelle rücken nicht mehr zusammen.

## 1.0.1 – 26. Oktober 2026

Oberfläche optional auf Englisch, Backups per Klick zurückspielen, mehrere Korrekturen (ChemDraw-Import nur bei ⌘S
und aus dem eigenen Dokument, breite Reaktionsgleichungen, Suche, Dunkelmodus, Datumsangaben).

## 1.0.0 – 25. Oktober 2026

Erste öffentliche Version: Projekte, Ansätze und Stufen, rechnende Ansatzgrößen, CAS-Autofill aus PubChem,
Smart Extract, Formeln, Suche nach Chemikalien, PDF-Export, Versionsverlauf, tägliche Backups, Rückgängig/Wiederholen,
gleiches Dateiformat auf macOS und Linux.
