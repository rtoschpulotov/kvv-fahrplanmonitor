# Dashboard (Phase 6)

Das Dashboard zeigt in sechs Seiten, was das Archiv über den KVV-Fahrplan weiß: wie gut jeder Ort angebunden ist, wo abends Schluss ist und wie oft und wie kurzfristig sich der Fahrplan ändert.

Wer keine Power BI hat, findet jede Seite als Bild im Haupt-README und den ganzen Bericht als PDF in diesem Ordner.

| Datei | Inhalt |
|---|---|
| `kvv-fahrplanmonitor.pbix` | der Bericht für Power BI Desktop |
| `KVV-Fahrplanmonitor.pdf` | der Bericht als PDF-Export |
| `kennzahlen.dax` | alle DAX-Kennzahlen als Text, damit Änderungen in Git sichtbar sind |
| `gemeinden_kerngebiet.topojson` | Gemeindeflächen des Kerngebiets für die Formenkarte, erzeugt von `karte.py` |
| `gegenpruefung.sql` | SQL-Abfragen, mit denen ich drei Zahlen aus dem Bericht nachgerechnet habe |

Die Aufteilung zwischen SQL und DAX und warum Power BI nur zwei Stände im Detail bekommt, steht in E19 (`docs/entscheidungen.md`).

## Datenmodell

Power BI liest ausschließlich das Schema `bi` (`sql/11_bi.sql`). Darin liegen nur Sichten, keine Staging- oder Prüftabellen.

```
                    dim_stand          dim_datum         dim_stunde
                        │                  │                  │
                        ▼                  ▼                  ▼
  dim_gemeinde ──► fakt_abfahrten ◄── dim_haltestelle    dim_linie
        │               ▲                                     │
        └──► fakt_abend_gemeinde                              │
                                                              ▼
  dim_standpaar ──► fakt_vergleich_linie, fakt_aenderung, fakt_aenderung_halt
                                   (dazu dim_linie, dim_haltestelle, dim_datum)

  fakt_abruf ◄── dim_datum
```

Alle Beziehungen sind n:1 von der Fakten- zur Dimensionstabelle, mit einfacher Filterrichtung. Eine Dimension filtert die Fakten, nie umgekehrt, und zwei Faktentabellen sind nie direkt verbunden.

**Historisierte Dimensionen (SCD2).** `dim_haltestelle` und `dim_linie` enthalten jede Version als eigene Zeile. Die Fakten zeigen über den Surrogatschlüssel auf die Version, die zum Stand gehörte. Für Slicer, Tabellen und Achsen nehme ich aber `name_aktuell` bzw. `linie`: Das ist der Name der jüngsten Version und steht in jeder Zeile derselben Station gleich. Eine umbenannte Haltestelle erscheint so nur einmal in der Auswahl, und ihre alten Abfahrten zählen trotzdem zu ihr. Wer wissen will, wie sie damals hieß, findet das in `name_damals`.

## So baue ich das Dashboard nach

### 1. Daten vorbereiten

```
docker compose up -d
python laden/lade_postgres.py
```

Das Ladeskript spielt `sql/11_bi.sql` ein und füllt beim ersten Lauf `ref_gemeinde` (Einwohner je Gemeinde) aus der VG250-EW. Die TopoJSON-Datei liegt schon im Repo. Neu erzeugen muss man sie nur bei einer neuen VG250 (`python dashboard/karte.py`).

### 2. Power BI einstellen

Unter *Datei > Optionen und Einstellungen > Optionen*:

- *Aktuelle Datei > Daten laden*: "Beziehungen automatisch erkennen" und "Automatische Datums-/Uhrzeitangabe" ausschalten. Die Beziehungen lege ich selbst an, und für Datumswerte gibt es `dim_datum`. Die automatische Datumstabelle würde für jede Datumsspalte eine versteckte Tabelle anlegen.
- *Global > Vorschaufeatures*: "Formenkarte-Visual" einschalten und Power BI neu starten. Die Formenkarte ist noch eine Vorschaufunktion.

### 3. Verbindung und Import

*Start > Daten abrufen > PostgreSQL-Datenbank*

- Server: `localhost:5433`
- Datenbank: `kvv_fahrplan`
- Datenkonnektivitätsmodus: **Importieren**
- Anmeldung: Reiter *Datenbank*, Benutzer und Passwort aus der `.env`

Meldet Power BI einen Fehler mit Verschlüsselung oder Zertifikat: Der Postgres-Container läuft ohne SSL. Unter *Datei > Optionen und Einstellungen > Datenquelleneinstellungen* die Quelle `localhost:5433;kvv_fahrplan` wählen, *Berechtigungen bearbeiten* und "Verschlüsselte Verbindungen verwenden" abwählen. Das ist in Ordnung, weil die Datenbank nur auf 127.0.0.1 lauscht und die Verbindung den Rechner nicht verlässt.

Im Navigator alle 13 Einträge aus `bi` wählen und *Daten transformieren* klicken. In Power Query:

- Jede Abfrage so umbenennen, dass das Präfix `bi` wegfällt (`bi dim_stand` wird `dim_stand`). Die Kennzahlen in `kennzahlen.dax` verwenden diese Namen.
- Datentypen prüfen: `datum`, `abendtag`, `abruf_datum` als Datum, `abgerufen` als Datum/Uhrzeit, die Schlüssel als ganze Zahl. Power BI erkennt das bei Postgres meistens richtig.
- *Schließen und übernehmen*.

### 4. Modell

**Beziehungen** (Modellansicht, jeweils n:1, Kreuzfilterrichtung "Einfach"):

| von | nach |
|---|---|
| fakt_abfahrten[stand_sk] | dim_stand[stand_sk] |
| fakt_abfahrten[datum] | dim_datum[datum] |
| fakt_abfahrten[stunde] | dim_stunde[stunde] |
| fakt_abfahrten[haltestelle_sk] | dim_haltestelle[haltestelle_sk] |
| fakt_abfahrten[linie_sk] | dim_linie[linie_sk] |
| fakt_abfahrten[gemeinde_ags] | dim_gemeinde[ags] |
| fakt_abend_gemeinde[stand_sk] | dim_stand[stand_sk] |
| fakt_abend_gemeinde[abendtag] | dim_datum[datum] |
| fakt_abend_gemeinde[gemeinde_ags] | dim_gemeinde[ags] |
| fakt_vergleich_linie[standpaar_sk] | dim_standpaar[standpaar_sk] |
| fakt_vergleich_linie[linie_sk] | dim_linie[linie_sk] |
| fakt_aenderung[standpaar_sk] | dim_standpaar[standpaar_sk] |
| fakt_aenderung[datum] | dim_datum[datum] |
| fakt_aenderung[linie_sk] | dim_linie[linie_sk] |
| fakt_aenderung[erste_haltestelle_sk] | dim_haltestelle[haltestelle_sk] |
| fakt_aenderung_halt[standpaar_sk] | dim_standpaar[standpaar_sk] |
| fakt_aenderung_halt[linie_sk] | dim_linie[linie_sk] |
| fakt_aenderung_halt[haltestelle_sk] | dim_haltestelle[haltestelle_sk] |
| fakt_abruf[datum] | dim_datum[datum] |

**Datumstabelle:** `dim_datum` auswählen, *Tabellentools > Als Datumstabelle markieren*, Spalte `datum`.

**Sortierung** (*Spaltentools > Nach Spalte sortieren*):

- dim_stunde[band] nach band_sort
- dim_datum[tagestyp] nach tagestyp_sort
- dim_linie[linie] nach linie_sort
- dim_standpaar[bezeichnung] nach paar_sort
- dim_stand[bezeichnung] nach stand_sk

**Ausblenden** (in der Berichtsansicht): alle `_sk`-Spalten, `gemeinde_ags`, `karten_id` außer in dim_gemeinde, die Sortierspalten.

**Kennzahlen:** Mit *Start > Daten eingeben* eine leere Tabelle `_Kennzahlen` anlegen und darin jede Kennzahl aus `kennzahlen.dax` als *Neues Measure* einfügen. Danach die leere Spalte der Tabelle ausblenden, dann zeigt Power BI die Tabelle mit einem Rechner-Symbol ganz oben in der Feldliste. Formate: Quoten und Anteile als Prozent mit einer Nachkommastelle, Takt und je-1000-Werte mit einer Nachkommastelle, Zählwerte ohne.

### 5. Seiten

Höchstens sechs Seiten. Jede beantwortet eine Frage.

**Überblick:** Wie groß ist das Archiv, seit wann läuft es, wie viele Stände, wie viele Änderungen?
Karten mit *Sammeln seit*, *Abrufe*, *Abrufe fehlgeschlagen*, *Stände*, *Änderungen*, *Letzter Stand*. Ein gestapeltes Säulendiagramm: Achse dim_datum[datum], Wert *Abrufe*, Legende fakt_abruf[status]. Daneben eine Tabelle der Standpaare mit *Änderungen* und *Stabilitätsquote*.

**Bedienqualität:** Wie gut ist welcher Ort angebunden?
Seitenfilter dim_stand[rolle] = aktuell und dim_gemeinde[ist_kerngebiet] = Wahr. Formenkarte: *Ort* dim_gemeinde[karten_id], *Farbsättigung* *Abfahrten je 1000 Einwohner*. Unter *Format > Karteneinstellungen > Kartentyp* "Benutzerdefinierte Karte" wählen und `gemeinden_kerngebiet.topojson` laden. Unter *Kartenschlüssel anzeigen* lässt sich prüfen, ob alle 57 Gemeinden einen Wert bekommen. Daneben eine Tabelle mit dim_gemeinde[gemeinde], einwohner, *Abfahrten je Tag* und *Abfahrten je 1000 Einwohner*. Slicer für dim_datum[tagestyp]. Darunter eine Tabelle der Stationen (dim_haltestelle[name_aktuell]) mit *Mittlerer Takt (Min)* und ein Slicer für dim_stunde[stunde] als Bereich, voreingestellt auf 6 bis 19.

**Abend und Sonntag:** Wo endet der Takt?
Seitenfilter dim_stand[rolle] = aktuell. Slicer für dim_datum[tagestyp]. Formenkarte wie oben, Farbsättigung *Letzte Abfahrt (Stunde, typisch)*. Tabelle mit dim_gemeinde[gemeinde], *Letzte Abfahrt (Text)*, *Abende ohne Abfahrt ab 20 Uhr*, *Abende im Zeitraum*, *Abfahrten ab 20 Uhr je Abend*, sortiert nach *Abende ohne Abfahrt ab 20 Uhr* absteigend.

**Stabilität:** Welche Linien und Haltestellen ändern sich am häufigsten?
Slicer für dim_standpaar[paarart]. Balkendiagramm dim_linie[linie] nach *Änderungen*, Filter *Top N* = 15. Tabelle mit dim_linie[linie], verkehrsmittel, *Stabilitätsquote*, *Stabilitätsquote ohne große Wechsel*. Balkendiagramm dim_haltestelle[name_aktuell] nach *Standpaare mit Änderung*, Top 15.

**Kurzfristigkeit:** Wie früh werden Änderungen veröffentlicht?
Säulendiagramm: Achse fakt_aenderung[vorlauf_stufe] (aufsteigend nach Achse sortieren, die Ziffer vorne sorgt für die Reihenfolge), Wert *Änderungen*. Karten mit *Vorlauf Median (Tage)* und *Anteil kurzfristig (bis Vortag)*. Slicer für fakt_aenderung[art_text] und dim_standpaar[paarart].

**Methode:** Datenquelle, Lizenz, Stand, Grenzen, Link zum Repo. Ein Textfeld, Vorschlag für den Inhalt steht unten.

### 6. Ablage

- Speichern als `dashboard/kvv-fahrplanmonitor.pbix`.
- *Datei > Exportieren > In PDF exportieren* nach `dashboard/KVV-Fahrplanmonitor.pdf`.
- Jede Seite als Bild nach `docs/bilder/dashboard_1_ueberblick.png` bis `dashboard_6_methode.png` (Windows: Win+Umschalt+S). Die Bilder bindet das Haupt-README ein.

Eine Online-Veröffentlichung gibt es nicht. "Im Web veröffentlichen" braucht ein Geschäfts- oder Schulkonto mit Power-BI-Lizenz. Für ein Repo, das man sich ansieht, reichen Bilder und PDF.

## Textvorschlag für die Seite Methode

> **Datenquelle:** Soll-Fahrplan des Karlsruher Verkehrsverbunds (GTFS) über MobiData BW, Lizenz CC0. Gemeindegrenzen und Einwohner: © BKG (2026) dl-de/by-2-0, VG250-EW Stand 31.12.2025.
>
> **Sammeln:** Ein GitHub-Workflow lädt den Fahrplan zweimal täglich. Ein Stand ist ein Export mit neuem Inhalt. Gesammelt wird seit dem 03.11.2026.
>
> **Abfahrten:** Halt einer Fahrt an einer Station, an dem man einsteigen kann. Je Stand werden die 14 Tage ab dem Abruf ausgewertet. Im Detail zeigt der Bericht den aktuellen und den vorherigen Stand.
>
> **Grenzen:** Soll-Fahrplan, keine Echtzeit. Abfahrten je Einwohner nur im Kerngebiet (Stadt und Landkreis Karlsruhe, Landkreis Rastatt, Baden-Baden), weil in Randgemeinden Busse anderer Verbünde fehlen. Letzte Abfahrt auf die Stunde genau. Züge, die nicht im KVV-Feed stehen, fehlen auch hier. Graben-Neudorf zum Beispiel erscheint abends fast ohne Angebot, obwohl dort S-Bahnen und Regionalzüge halten (Abgleich mit kvv.de in Phase 2). Die Sammelläufe starten oft Stunden später als geplant, der Vorlauf von Änderungen ist deshalb eher zu kurz gemessen.
>
> **Code und Herleitung:** github.com/rtoschpulotov/kvv-fahrplanmonitor
