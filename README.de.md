# ChemJournal

**Elektronisches Laborjournal für die Synthesechemie – nativ auf dem Mac, auch für Linux.**

ChemJournal ordnet deine Synthesen nach Projekt, Ansatz und Stufe: Ansatzgrößen-Tabellen, die selbst rechnen,
Reaktionsgleichungen, Vorschriften mit chemischen Formeln, Ausbeuten und Analysedateien – und bei Bedarf alles
als sauberes PDF.

🇬🇧 [English version](README.md)

> 🤖 **Mit KI entwickelt:** ChemJournal wurde mithilfe von **Google Gemini Flash 3.8** und **Claude Opus 5.5**
> (Anthropic) programmiert. Mehr dazu unter [Wie die App entstanden ist](#wie-die-app-entstanden-ist).

![ChemJournal](docs/screenshots/overview.png)

### Kurz vorgestellt

[![ChemJournal in Aktion: Ansatzgrößen mit CAS-Autofill, Suche und Smart Extract](docs/demo.gif)](docs/ChemJournal-Demo.mp4)

<sub>50 Sekunden Rundgang in Echtzeit – Klick öffnet das Video in voller Auflösung mit 60 Bildern pro Sekunde
([MP4](docs/ChemJournal-Demo.mp4)).</sub>

## Download

Die aktuelle Version gibt es unter **[Releases](../../releases/latest)** – was neu ist, steht im
**[Changelog](CHANGELOG.de.md)**:

| System | Version | Datei |
|---|---|---|
| macOS 15 (Sequoia) oder neuer, Apple-Chip und Intel | 1.6.3 | [`ChemJournal-1.6.3-macOS.dmg`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.3/ChemJournal-1.6.3-macOS.dmg) |
| Linux x86_64 (die meisten PCs) | 1.6.3 | [`ChemJournal-1.6.3-x86_64.AppImage`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.3/ChemJournal-1.6.3-x86_64.AppImage) |
| Linux ARM64 | 1.6.3 | [`ChemJournal-1.6.3-arm64.AppImage`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.3/ChemJournal-1.6.3-arm64.AppImage) |
| Linux als Archiv | 1.6.3 | [`ChemJournal-1.6.3-x64.tar.gz`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.3/ChemJournal-1.6.3-x64.tar.gz) / [`ChemJournal-1.6.3-arm64.tar.gz`](https://github.com/niklasneubert/ChemJournal/releases/download/v1.6.3/ChemJournal-1.6.3-arm64.tar.gz) |

**macOS:** .dmg öffnen und ChemJournal in den Ordner *Programme* ziehen. Die App ist nicht von Apple beglaubigt
(dafür bräuchte es ein kostenpflichtiges Entwicklerkonto). Beim ersten Start blockiert macOS sie deshalb einmal:
*Systemeinstellungen › Datenschutz & Sicherheit* öffnen und **Dennoch öffnen** klicken.

**Linux:** AppImage ausführbar machen und starten, keine Installation nötig:

```bash
chmod +x ChemJournal-1.6.3-x86_64.AppImage
./ChemJournal-1.6.3-x86_64.AppImage
```

Zum Ausprobieren mit Daten: einen der [Beispiel-Ansätze](examples/) über
*Ablage › Ansatz importieren (.chemjournal)* laden.

## Funktionen

- **Projekte → Ansätze → Stufen**, jede Stufe mit eigenem Datum, Ansätze per Drag & Drop verschieben, Volltextsuche
- **Ansatzgrößen, die rechnen:** Masse, Volumen oder Stoffmenge eingeben, der Rest folgt aus Molmasse, Dichte,
  Reinheit und Äquivalenten; ändert sich der Leit-Reaktand, rechnen alle Zeilen mit; ganzen Ansatz skalieren;
  Klick auf die Einheit einer Spalte wechselt zwischen mol/mmol/µmol, ml/µl oder g/mg
- **CAS-Autofill:** CAS-Nummer eintippen, Molmasse und Dichte kommen aus PubChem – und werden lokal gespeichert,
  beim nächsten Mal also sofort und auch offline eingetragen
- **Smart Extract:** Vorschrift aus einem Paper oder einer SI einfügen, die Tabelle füllt sich (Deutsch und Englisch)
- **ChemDraw oder ReShiki:** *In ChemDraw zeichnen* klicken, Reaktionsgleichung zeichnen, ⌘S – sie landet
  als hochaufgelöstes Bild im Ansatz (so ist das Schema in den Screenshots entstanden) und bleibt 7 Tage lang
  bearbeitbar. Das kostenlose, quelloffene [ReShiki](https://reshiki.com) funktioniert genauso (unter Linux ist es das Zeichenprogramm). Ohne beides einfach
  ein Bild oder PDF hineinziehen oder einfügen
- **Aufreinigung & Analytik:** Formulare für NMR, IR, UV/Vis, EPR, MS, XRD, GC-MS, LC-MS, Säulenchromatographie, DC, GC,
  Umkristallisation, Destillation, Schmelzpunkt und Drehwert – mit verknüpften Spektren, berechneten Werten
  (Δ ppm, ε, Wiederfindung, [α]) und einer Zeile für den Experimentalteil und das PDF; Karten am Farbstreifen verschieben und Einträge
  einander unterordnen (z. B. DC und Säule unter das NMR des Produkts)
- **Markierungen und Tags:** wichtige Ansätze mit Stern markieren, eigene Tags vergeben, Seitenleiste filtern
- **Formeln:** `$…$` (LaTeX) und `\ce{…}` (mhchem) in Zusammenfassung, Vorgehen und Beobachtung, automatisch
  gesetzt beim Verlassen des Feldes, komplett offline
- **Taschenrechner in der Symbolleiste:** kleiner Rechner mit bearbeitbarer Rechnungszeile; am Rand weggezogen
  schwebt er frei neben der Arbeit (Dezimalpunkt oder -komma, siehe *Einstellungen › Allgemein*)
- **Suche nach Chemikalien:** `n-BuLi` findet auch „n-Butyllithium“, „BuLi“ und Zeilen, die nur CAS 109-72-8 haben
- **Ausbeute** gegen einen wählbaren Bezugs-Reaktanden, mit theoretischer Masse
- **PDF-Export** auf A4 mit Seitenzahlen, je Ansatz oder für ein ganzes Projekt
- **Versionsverlauf je Ansatz**, tägliche Backups, die sich **per Klick zurückspielen** lassen, gelöschte Ansätze wiederherstellen, Rückgängig/Wiederholen
- **Oberfläche auf Deutsch oder Englisch** – Standard Deutsch, umschaltbar in den Einstellungen
- **Sync** über iCloud Drive (macOS) oder einen Sync-Ordner wie Nextcloud/Dropbox (Linux) – gleiches Dateiformat
- Hell- und Dunkelmodus

| | |
|---|---|
| ![Ansatzgrößen](docs/screenshots/tables.png) | ![Vorgehen, Beobachtung, Ausbeute](docs/screenshots/yields.png) |
| ![Smart Extract](docs/screenshots/smart-extract.png) | ![Suche: „toluene“ findet „Toluol“](docs/screenshots/search.png) |
| ![Dunkelmodus](docs/screenshots/dark-mode.png) | ![PDF-Export](docs/screenshots/pdf-export.png) |

<sub>Screenshots und Video: die Mac-App (Version 1.0) mit Beispieldaten. Linux 1.6.1 hat die Funktionen von macOS
1.6.1 und dasselbe Dateiformat.</sub>

## Smart Extract

Erst werden typische Artefakte aus PDF-Kopien repariert (verklebte Wörter, `•C` statt `°C`, Silbentrennung), dann
liest ein regelbasierter Parser Zahl + Einheit, ignoriert Temperaturen, Zeiten, Konzentrationen, Kolbengrößen und
Aufarbeitungsschritte und ordnet die Mengen den Namen zu. Was ein Chemikalienname ist, entscheidet ein kleines
Modell, trainiert auf synthetischen Sätzen (Create ML auf dem Mac, gleichwertiger Klassifikator unter Linux).

[![Smart Extract: Vorschrift einfügen, Extrahieren klicken – die Ansatzgrößen füllen sich](docs/smart-extract.gif)](docs/Smart-Extract-Demo.mp4)

<sub>Eine englische Vorschrift in der App, in Echtzeit: Temperatur, Reaktionszeit und Aufarbeitung werden ignoriert
([MP4](docs/Smart-Extract-Demo.mp4)).</sub>

Gemessen an von Hand annotierten Absätzen aus echten Veröffentlichungen: **100 % der Zeilen richtig** (33/33
öffentliche Fälle). Auf 95 weiteren Absätzen aus Open-Access-Artikeln 2024/25 (CC BY 4.0, über Europe PMC) sind
in den 28 zurückgehaltenen, während der Entwicklung nie angesehenen Absätzen **85,7 % der Zeilen komplett richtig
(macOS) bzw. 87,5 % (Linux)** – vor 1.0.3 waren es 83,0 % bzw. 83,9 %. Alles läuft lokal – kein Text verlässt
deinen Rechner.

## Datenschutz

Das Journal ist eine JSON-Datei auf deinem Rechner (oder im Sync-Ordner). Die einzige Netzwerkanfrage ist die
PubChem-Suche, und die enthält nur die eingetippte CAS-Nummer.

## Selbst bauen

**macOS:** Xcode 27 oder neuer, `macos/ChemJournal.xcodeproj` öffnen, ⌘R. **Linux:** Node.js 24, siehe
[`linux/README.md`](linux/README.md).

## Wie die App entstanden ist

ChemJournal ist ein KI-gestütztes Projekt: Der Code der Mac-App, der Linux-Version, von Smart Extract, des
Trainingsdaten-Generators, des eingebündelten Offline-QM-NMR-Simulators, des Multi-Agenten-KI-Chats (Claude Code,
Codex, Antigravity) sowie der Zotero-Bibliotheksintegration wurde mit **Google Gemini Flash 3.8** und
**Claude Opus 5.5** (Anthropic) geschrieben. Idee, Anforderungen aus dem Laboralltag und alle Entscheidungen kommen
von mir. Jede Funktion ist durch automatische Tests abgedeckt (173 unter macOS, 45 unter Linux) und durch das
Smart-Extract-Testkorpus.

## Lizenz

[MIT](LICENSE). Mitgelieferte Software: MathJax, htm, pdf.js (Apache 2.0), Preact, Electron (MIT).
Privates Projekt, ohne Verbindung zu Apple, PubChem oder Verlagen. Berechnete Mengen vor dem Einwiegen bitte
immer gegenprüfen.
