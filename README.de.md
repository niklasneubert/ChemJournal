# ChemJournal

**Elektronisches Laborjournal für die Synthesechemie – nativ auf dem Mac, auch für Linux.**

ChemJournal ordnet deine Synthesen nach Projekt, Ansatz und Stufe: Ansatzgrößen-Tabellen, die selbst rechnen, Reaktionsgleichungen, Vorschriften mit chemischen Formeln, Aufarbeitungs- und Analytikkarten mit verknüpften Spektren, ein 100 % offline laufender quantenmechanischer NMR-Simulator, ein kontextbewusster Multi-Agenten-KI-Chat mit Zotero-Anbindung und ein sauberer A4-PDF-Export.

🇬🇧 [English version](README.md)

> 🤖 **Mit KI entwickelt:** ChemJournal wurde mithilfe von **Google Gemini Flash 3.8** und **Claude Opus 5.5** (Anthropic) programmiert. Mehr dazu unter [Wie die App entstanden ist](#wie-die-app-entstanden-ist).

![ChemJournal Übersicht – Suzuki-Miyaura-Kreuzkupplung CJ-001](docs/screenshots/overview.png)

### Kurz vorgestellt

[![ChemJournal Komplett-Demo: Suzuki-Kupplung, Ansatzgrößen, LaTeX, Aufarbeitung, Säule, NMR und CV-Plot](docs/demo.gif)](docs/ChemJournal-Demo.mp4)

<sub>Vollständiger Rundgang anhand eines isolierten Beispiel-Journals (`CJ-001 · Suzuki-Kupplung` und `PC-001 · Stern–Volmer & CV`) – Klick öffnet das Video in voller Auflösung ([MP4](docs/ChemJournal-Demo.mp4)).</sub>

## Download

Die aktuelle Version gibt es unter **[Releases](../../releases/latest)** – was neu ist, steht im **[Changelog](CHANGELOG.de.md)**:

| System | Version | Datei |
|---|---|---|
| macOS 15 (Sequoia) oder neuer, Apple-Chip und Intel | 1.6.5 | [`ChemJournal-1.6.5-macOS.dmg`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.5/ChemJournal-1.6.5-macOS.dmg) |
| Linux x86_64 (die meisten PCs) | 1.6.5 | [`ChemJournal-1.6.5-x86_64.AppImage`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.5/ChemJournal-1.6.5-x86_64.AppImage) |
| Linux ARM64 | 1.6.5 | [`ChemJournal-1.6.5-arm64.AppImage`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.5/ChemJournal-1.6.5-arm64.AppImage) |
| Linux als Archiv | 1.6.5 | [`ChemJournal-1.6.5-x64.tar.gz`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.5/ChemJournal-1.6.5-x64.tar.gz) / [`ChemJournal-1.6.5-arm64.tar.gz`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.5/ChemJournal-1.6.5-arm64.tar.gz) |

**macOS:** `.dmg` öffnen und ChemJournal in den Ordner *Programme* ziehen. Die App ist nicht von Apple beglaubigt (dafür bräuchte es ein kostenpflichtiges Entwicklerkonto). Beim ersten Start blockiert macOS sie deshalb einmal: *Systemeinstellungen › Datenschutz & Sicherheit* öffnen und **Dennoch öffnen** klicken.

**Linux:** AppImage ausführbar machen und starten, keine Installation nötig:

```bash
chmod +x ChemJournal-1.6.5-x86_64.AppImage
./ChemJournal-1.6.5-x86_64.AppImage
```

Zum Ausprobieren mit Daten: einen der [Beispiel-Ansätze](examples/) über *Ablage › Ansatz importieren (.chemjournal)* laden.

---

## Ein kompletter Ansatz von Anfang bis Ende

Jeder Ansatz folgt der Struktur **Projekt → Ansatz → Stufe** – mit Tags, Stern-Markierungen, chemischer Volltextsuche (z. B. findet `n-BuLi` auch „n-Butyllithium“, „BuLi“ und CAS `109-72-8`), Drag & Drop zwischen Projekten, Versionsverlauf je Ansatz sowie täglichen Ein-Klick-Backups.

- **Ansatzgrößen, die mitdenken:** Masse, Volumen oder Stoffmenge eingeben, der Rest ergibt sich automatisch aus Molmasse, Dichte, Reinheit und Äquivalenten. Lagerort (`Lager`) eintragen, eingewogene Reagenzien abhaken (`Zugegeben`), Einheiten per Klick auf die Spaltenüberschrift wechseln (`mol/mmol/µmol`, `ml/µl`, `g/mg`), den ganzen Ansatz skalieren und fehlende Stoffdaten per **CAS-Autofill** (PubChem, danach lokal offline gecacht) laden.
- **Reaktionsgleichungen & Formelsatz:** **ChemDraw** oder das kostenlose, quelloffene **[ReShiki](https://reshiki.com)** direkt aus dem Ansatz starten (⌘S legt das hochaufgelöste Schema direkt ab, 7 Tage lang weiter bearbeitbar) oder beliebige Bilder/PDFs einfügen. `$…$` (LaTeX) und `\ce{…}` (mhchem) in Zusammenfassung, Vorgehen und Beobachtung werden beim Verlassen des Feldes komplett offline mit MathJax gesetzt.
- **Aufreinigung, Analytik & Plots:** Eigene Formulare für Extraktion, Säulenchromatographie, DC, GC, Umkristallisation, Destillation, Schmelzpunkt, Drehwert, NMR, IR, UV/Vis, Fluoreszenz, EPR, MS/HRMS, XRD, GC-MS, LC-MS und Cyclovoltammetrie (CV). Berechnete Werte wie **`f(x) Ausbeute: 87 %`**, HRMS-Abweichung (`Δ = +1.6 ppm`), `ΔEp`, `|ipa/ipc|` und Extinktionskoeffizienten erscheinen automatisch. Einfach Rohdaten (**`.txt` / `.csv`** – Shimadzu UVProbe, LabSolutions RF-6000, PalmSens PSTrace CV/DPV oder generische 2-Spalten-Daten) an **UV/Vis-, Fluoreszenz- oder CV-Karten** anhängen: ChemJournal plottet sie automatisch (inkl. Überlagerung mehrerer Dateien, Hover-Readout und Vektor-SVG im PDF). Karten lassen sich am Farbstreifen umsortieren oder ineinander schachteln.

| | |
|---|---|
| ![Ansatzgrößen-Tabelle mit Lagerort, CAS-Nummern und LaTeX-Vorgehen](docs/screenshots/tables.png) | ![Ausbeute, Extraktion, Säulenchromatographie und verschachtelte DC](docs/screenshots/analysis.png) |
| ![NMR-Karte mit verknüpftem PDF-Bericht, HRMS mit Δ ppm und Schmelzpunkt](docs/screenshots/nmr-card.png) | ![Interaktiver CV-Plot mit ΔEp, Peakmittelpotential und ipa/ipc-Verhältnis](docs/screenshots/plots-cv.png) |

---

## Smart Extract & integrierter Taschenrechner

### Smart Extract

Füge eine Versuchsvorschrift aus einem Paper oder einer Supporting Information ein – Smart Extract überführt sie automatisch in Zeilen der Ansatzgrößen-Tabelle (Name, Äquivalente, Stoffmenge, Volumen, Masse). Typische PDF-Kopierartefakte (verklebte Wörter, `•C`, Silbentrennung) werden zuerst bereinigt; anschließend trennen ein regelbasierter Parser und ein lokales Token-Modell (Create ML auf macOS, gleichwertiger n-Gramm-Klassifikator unter Linux) zuverlässig zwischen Reagenzien und Temperaturen, Reaktionszeiten, Konzentrationen oder Aufarbeitungsschritten.

[![Smart Extract Demo: Englische Indol-Kupplung in 4 Tabellenzeilen umgewandelt](docs/smart-extract.gif)](docs/Smart-Extract-Demo.mp4)

<sub>Reale Literaturvorschrift (`4-bromoanisole`, `THF`, `indole`, `Cs₂CO₃`, `80 °C`, `16 h`) in Echtzeit lokal analysiert – kein Text verlässt deinen Rechner ([MP4](docs/Smart-Extract-Demo.mp4)).</sub>

![Smart Extract Dialog mit englischer Vorschrift](docs/screenshots/smart-extract.png)

Gemessen an von Hand annotierten Absätzen aus echten Veröffentlichungen (`macos/Tools/SmartExtractEval`): **100 % der Zeilen richtig** (33/33 öffentliche Fälle, 146 Zeilen; 58/58 im erweiterten privaten Korpus). Auf 28 zurückgehaltenen Absätzen aus Open-Access-Artikeln 2024/25 (CC BY 4.0 via Europe PMC), die während der Entwicklung nie angesehen wurden, liegen **85,7 % der Zeilen auf macOS bzw. 87,5 % unter Linux** komplett richtig.

### Integrierter Labor-Taschenrechner

Direkt in der Symbolleiste sitzt ein kleiner Rechner mit bearbeitbarer Rechnungszeile – ideal für kurze Laborrechnungen wie die Taradifferenz nach dem Isolieren (`28.42 - 26.80 = 1.62 g` passend zu `1620 mg` / `87.9 %` in `CJ-001`). Am Rand weggezogen schwebt er frei neben deiner Arbeit (Dezimalpunkt oder -komma einstellbar).

[![Taschenrechner-Demo: Taradifferenz 28.42 - 26.80 = 1.62 g über CJ-001](docs/calculator.gif)](docs/Calculator-Demo.mp4)

<sub>Ausgerechnete isolierte Masse von `4-Methoxybiphenyl` direkt neben der Ausbeute-Zeile ([MP4](docs/Calculator-Demo.mp4)).</sub>

![Taschenrechner über der Ausbeute-Zeile](docs/screenshots/calculator.png)

---

## 100 % Offline QM-NMR-Simulator

Der integrierte NMR-Simulator startet per Klick aus der Symbolleiste – ohne Browser-Tab und ohne externe Website. Die lokale Python-Engine läuft automatisch im Hintergrund und komplett offline auf CPU/Apple Silicon: **RDKit**-ETKDGv3-Konformer-Ensembles mit Boltzmann-Gewichtung, lokale **NMRShiftDB2-HOSE**-Datenbank + **Neural MLP**, Haasnoot–de Leeuw–Altona-Karplus-Kopplungen und ein **exakter isotroper Spin-Hamiltonian-Solver** (inkl. Effekten 2. Ordnung wie AB, ABX und AA'BB'-Dacheffekt).

- **Experimenttypen:** `¹H`, `¹³C{¹H}`, `DEPT-135` sowie 2D-Spektren (`COSY`, `HSQC`, `HMBC`)
- **Interaktiver Editor & Spektrum:** OpenChemLib-2D-Editor inkl. Stereochemie, bidirektionale Atom↔Signal-Hervorhebung, Signal-Skalierung & Zoom, Lösungsmittel-Restsignale, D₂O-Austausch, manuelle δ/J-Überschreibungen, editierbare Signaltabelle, ACS/RSC-Text sowie `.jdx`/JSON/CSV/SVG/PNG-Export
- **Projekte & Tabs:** gezeichnete Moleküle benannt speichern, später wieder öffnen und mehrere Simulationen gleichzeitig in Tabs vergleichen

[![Offline QM-NMR-Simulator Demo für 4-Methoxybiphenyl: 1H, 13C und COSY](docs/nmr-simulator.gif)](docs/NMR-Simulator-Demo.mp4)

<sub>Offline-Simulation von `4-Methoxybiphenyl` in `CDCl₃` bei `400 MHz` – Wechsel zwischen `¹H`, `¹³C{¹H}` und `2D-COSY` ([MP4](docs/NMR-Simulator-Demo.mp4)).</sub>

| | | |
|---|---|---|
| ![1H-NMR-Simulation von 4-Methoxybiphenyl](docs/screenshots/nmr-simulator.png) | ![13C{1H}-NMR-Simulation von 4-Methoxybiphenyl](docs/screenshots/nmr-13c.png) | ![2D-COSY-Simulation von 4-Methoxybiphenyl](docs/screenshots/nmr-cosy.png) |

---

## Multi-Agenten-KI-Chat mit Laborjournal- & Zotero-Kontext

Im integrierten KI-Tab lassen sich lokale CLI-Installationen von **Claude Code**, **Codex** oder **Antigravity (Gemini)** einbinden. Alle Berechtigungen werden **individuell je Agent** in den Einstellungen verwaltet – du entscheidest exakt, worauf jedes Modell zugreifen darf.

- **Echter Kontext aus dem Laboralltag:** Journaltexte gezielt teilen, Ordner und Dateien im kompakten Fenster **`Freigaben verwalten`** bequem per Auswahldialog hinzufügen und per Schalter sofort zulassen oder entziehen sowie lokale **Zotero-Bibliotheken schreibgeschützt verknüpfen** (inkl. Sammlungs-Filter), damit die KI deine Versuche direkt mit gespeicherten Papern und PDFs abgleichen kann.
- **21 native ChemJournal-Werkzeuge (JSON-Protokoll):** `literature`, `search`, `zotero`, `calculator`, `smart_extract`, `cas`, `inventory`, `convert_unit`, `reagent`, `yield`, `methods`, `analysis`, `nmr_simulate`, `nmr_jcamp`, `nmr_parse`, `nmr_solvents`, `structure_analyze`, `structure_export`, `export_pdf`, `export_experiment` und `open_tool`.
- **Optionale Shell-/Python-Freigabe & Inline-Bilder:** standardmäßig AUS. Nur wenn explizit aktiviert, darf die KI freigegebene Ordner durchsuchen, `.zip`-Archive (z. B. Bruker-NMR-Rohdaten) in ein Scratch-Verzeichnis entpacken, Spektren plotten und erzeugte PNG-Grafiken direkt im Chat anzeigen. `Shift + Enter` erzeugt eine neue Zeile, `Enter` sendet die Nachricht ab.

| | |
|---|---|
| ![Kompaktes Fenster Freigaben verwalten mit Literatur, NMR-Daten und Zotero-Bibliothek](docs/screenshots/freigaben-zotero.png) | ![KI-Chat vergleicht CJ-001 direkt mit Miyaura_Suzuki_1995.pdf aus Zotero](docs/screenshots/ai-zotero.png) |

<sub>Links: kompakter Freigaben-Manager mit Ein/Aus-Schaltern und Zotero-Sammlungsauswahl. Rechts: automatischer Direktvergleich zwischen `CJ-001` (`yield`-Tool → `87,9 %`) und dem verknüpften PDF aus der lokalen Zotero-Bibliothek (`zotero`-Tool).</sub>

---

## Mehrfachauswahl & Mini-PDF-Vorschau beim Export

Mehrere Ansätze lassen sich direkt in der Seitenleiste auswählen (beim Verlassen des Auswahlmodus wird die Auswahl sauber zurückgesetzt). Im Fenster **`PDF-Vorschau & Reihenfolge`** erscheinen echte Mini-A4-Vorschauen mit Seitenzahl, die sich per Drag & Drop oder Pfeilen beliebig sortieren lassen, bevor ein gemeinsames A4-PDF mit Seitenzahlen exportiert wird.

[![PDF-Export Demo: Seitenleisten-Mehrfachauswahl und Mini-A4-Reihenfolge per Drag & Drop](docs/pdf-preview.gif)](docs/PDF-Export-Demo.mp4)

<sub>Drei Ansätze über zwei Projekte hinweg auswählen, Seitenumfang prüfen (`2 S.`, `1 S.`, `1 S.`) und gemeinsam als PDF ausgeben ([MP4](docs/PDF-Export-Demo.mp4)).</sub>

![PDF-Vorschau und Reihenfolge mit drei Mini-A4-Seiten](docs/screenshots/pdf-preview.png)

---

## Datenschutz & Sync

- **Lokal zuerst:** das gesamte Journal ist eine einzelne JSON-Datei auf deinem Rechner (oder in iCloud Drive unter macOS bzw. Nextcloud/Dropbox unter Linux – identisches Dateiformat).
- **Minimale Netzwerkzugriffe:** ChemJournal selbst kontaktiert ausschließlich PubChem, wenn du eine CAS-Nummer eintippst (es wird nur diese Nummer gesendet). Smart Extract und der QM-NMR-Simulator laufen zu 100 % offline.
- **Explizite Kontrolle über KI & Zotero:** Zotero-Bibliotheken werden strikt schreibgeschützt gelesen; Ordner- und Shell-/Python-Freigaben sind Opt-in und jederzeit je Agent widerrufbar.

---

## Selbst bauen

**macOS:** Xcode 27 oder neuer, `macos/ChemJournal.xcodeproj` öffnen und starten (⌘R). Tests: ⌘U oder

```bash
xcodebuild -project macos/ChemJournal.xcodeproj -scheme ChemJournal test
```

**Linux:** Node.js 24, siehe [`linux/README.md`](linux/README.md):

```bash
cd linux && npm install && npm run vendor && npm start
```

<sub>Hinweis: Screenshots und Videos stammen aus der macOS-App mit einem isolierten Beispiel-Journal. Linux 1.6.5 bietet Funktionsparität und nutzt exakt dasselbe Dateiformat.</sub>

## Wie die App entstanden ist

ChemJournal ist ein KI-gestütztes Projekt: Der Code der Mac-App, der Linux-Version, von Smart Extract, des Trainingsdaten-Generators, des eingebündelten Offline-QM-NMR-Simulators, des Multi-Agenten-KI-Chats (Claude Code, Codex, Antigravity) sowie der Zotero-Bibliotheksintegration wurde mit **Google Gemini Flash 3.8** und **Claude Opus 5.5** (Anthropic) geschrieben. Idee, Anforderungen aus dem Laboralltag und alle Entscheidungen kommen von mir. Jede Funktion ist durch automatische Tests abgedeckt (**182 unter macOS, 51 unter Linux**) und durch das Smart-Extract-Testkorpus.

## Lizenz

[MIT](LICENSE). Mitgelieferte Software: MathJax, htm, pdf.js (Apache 2.0), Preact, Electron (MIT). Privates Projekt, ohne Verbindung zu Apple, PubChem, Zotero oder Verlagen. Berechnete Mengen vor dem Einwiegen bitte immer gegenprüfen.
