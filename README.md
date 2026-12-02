# Color Picker

Minimaler Farbwähler für die macOS-Menüleiste.

- **Pick Color** friert den Bildschirm ein, zeigt Fadenkreuz und Lupe, Klick wählt jeden beliebigen Pixel.
- Danach erscheint ein kleines schwebendes Fenster mit HEX, RGB und HSL zum Kopieren.
- Verlauf der zuletzt gepickten Farben im Menüleisten-Popover.
- Startet automatisch bei jedem Login.

## Installation

DMG aus den [Releases](../../releases) laden, öffnen und **Color Picker** in „Programme“ ziehen.
Für die Lupe einmal unter *Systemeinstellungen → Datenschutz & Sicherheit → Bildschirm- & Systemaudioaufnahme* freigeben.

Voraussetzung: macOS 14 oder neuer (Liquid Glass ab macOS 26).

## Bauen

```bash
./build.sh            # bauen, signieren, nach /Applications installieren
./build.sh --release  # zusätzlich notarisierte DMG in dist/
```
