-- Berichtsschicht für Power BI (Phase 6).
-- Autor: Rustam T.
--
-- Power BI liest nur aus dem Schema bi. Im Navigator von Power BI sieht man
-- dadurch genau die Tabellen, die ins Modell gehören, und keine Staging-
-- oder Prüftabellen. Alles hier sind Sichten. Sie rechnen nichts Neues,
-- sondern bringen das Sternschema in die Form, die ein Bericht braucht:
-- lesbare Namen, aktuelle Bezeichnungen für Slicer, Sortierspalten.
--
-- Was hier NICHT passiert: Fachlogik. Betriebstage, Abfahrten und Diff
-- stehen weiter in Python und in sql/05 bis sql/09. DAX rechnet nur Summen,
-- Quoten und Vergleiche (E19).
--
-- Die Datei darf beliebig oft laufen. Weil sich Spalten von Sichten mit
-- CREATE OR REPLACE nicht umbenennen oder entfernen lassen, baue ich das
-- Schema jedes Mal neu. Es enthält nur Sichten, es geht also nichts verloren.

-- ------------------------------------------------------------------ Gemeinden
-- Name, Kreis und Einwohner jeder Gemeinde aus der VG250-EW des BKG
-- (Stand 31.12.2025, dl-de/by-2-0). Befüllt von laden/lade_postgres.py.
-- Liegt im Schema public, weil es echte Daten sind und keine Sicht.

CREATE TABLE IF NOT EXISTS ref_gemeinde (
    ags            text     PRIMARY KEY,      -- Amtlicher Gemeindeschlüssel, 8 Stellen
    gemeinde       text     NOT NULL,
    art            text     NOT NULL,         -- Stadt, Gemeinde, Große Kreisstadt ...
    kreis_ags      text     NOT NULL,         -- die ersten 5 Stellen des AGS
    kreis          text     NOT NULL,
    einwohner      integer  NOT NULL,
    flaeche_km2    numeric(8,2) NOT NULL,
    ist_kerngebiet boolean  NOT NULL          -- E11: die vier Kreise ganz im KVV
);

DROP SCHEMA IF EXISTS bi CASCADE;
CREATE SCHEMA bi;

-- ------------------------------------------------------------------ dim_stand
-- Alle Stände für die Überblicksseite. "rolle" sagt, welche zwei Stände in
-- bi.fakt_abfahrten stehen (E19): der aktuelle und der davor.

CREATE VIEW bi.dim_stand AS
WITH r AS (
    SELECT s.*, row_number() OVER (ORDER BY s.abgerufen_utc DESC) AS rang
      FROM dim_stand s
)
SELECT stand_sk,
       stand_id,
       (abgerufen_utc AT TIME ZONE 'Europe/Berlin')        AS abgerufen,
       (abgerufen_utc AT TIME ZONE 'Europe/Berlin')::date  AS abruf_datum,
       to_char(abgerufen_utc AT TIME ZONE 'Europe/Berlin', 'DD.MM.YYYY HH24:MI') AS bezeichnung,
       feed_version, feed_von, feed_bis, horizont_von, horizont_bis,
       round(groesse_bytes / 1048576.0, 1)                 AS groesse_mb,
       CASE rang WHEN 1 THEN 'aktuell' WHEN 2 THEN 'vorheriger' ELSE 'Archiv' END AS rolle,
       rang AS rang_sort
  FROM r;

-- ------------------------------------------------------------------ dim_gemeinde
-- Nur Gemeinden, die im Bericht vorkommen können: das ganze Kerngebiet
-- (auch eine Gemeinde ohne Haltestelle soll auf der Karte als leer zu sehen
-- sein) und jede andere Gemeinde, in der eine KVV-Station liegt.
-- karten_id ist der Schlüssel, über den die Formenkarte die Fläche aus der
-- TopoJSON-Datei findet (dashboard/gemeinden_kerngebiet.topojson).

CREATE VIEW bi.dim_gemeinde AS
SELECT g.ags, g.gemeinde, g.art, g.kreis_ags, g.kreis, g.einwohner, g.flaeche_km2,
       round(g.einwohner / g.flaeche_km2, 0) AS einwohner_je_km2,
       g.ist_kerngebiet,
       CASE WHEN g.ist_kerngebiet THEN 'Kerngebiet' ELSE 'Randgebiet' END AS gebiet,
       g.ags AS karten_id
  FROM ref_gemeinde g
 WHERE g.ist_kerngebiet
    OR EXISTS (SELECT 1 FROM dim_haltestelle h WHERE h.gemeinde_ags = g.ags);

-- ------------------------------------------------------------------ dim_haltestelle
-- Jede SCD2-Version ist eine Zeile, denn die Fakten zeigen auf die Version,
-- die zum Stand gehörte (haltestelle_sk). Für Slicer und Tabellen gibt es
-- dazu den Namen der aktuellen Version (name_aktuell). Eine umbenannte
-- Station erscheint dadurch nur einmal in der Auswahl, und ihre alten
-- Abfahrten zählen trotzdem zu ihr. Die Koordinaten sind ebenfalls die
-- aktuellen, damit eine Station auf der Karte nicht als zwei Punkte
-- erscheint, nur weil sie um ein paar Meter verlegt wurde.

CREATE VIEW bi.dim_haltestelle AS
SELECT h.haltestelle_sk,
       h.station_id,
       h.name                   AS name_damals,
       a.name                   AS name_aktuell,
       a.lat, a.lon,
       coalesce(a.gemeinde, 'außerhalb Deutschlands') AS gemeinde,
       h.ist_aktuell            AS ist_aktuelle_version,
       (h.gueltig_von AT TIME ZONE 'Europe/Berlin') AS gueltig_von,
       CASE WHEN h.ist_aktuell THEN NULL ELSE (h.gueltig_bis AT TIME ZONE 'Europe/Berlin') END AS gueltig_bis
  FROM dim_haltestelle h
  -- Jede Station hat eine aktuelle Version, oder sie ist aus dem Feed
  -- verschwunden. Dann nehme ich die letzte, die es gab.
  JOIN LATERAL (
        SELECT x.name, x.lat, x.lon, x.gemeinde
          FROM dim_haltestelle x
         WHERE x.station_id = h.station_id
         ORDER BY x.gueltig_von DESC
         LIMIT 1
       ) a ON true;

-- ------------------------------------------------------------------ dim_linie
-- Gleiches Muster wie bei den Haltestellen. linie_sort sortiert S1, S2, S11
-- in der Reihenfolge, die man erwartet, und nicht S1, S11, S2.
--
-- 39 Liniennummern gibt es im Feed doppelt, etwa 203 als de:kvv:00203_:
-- und de:kvv:00203_:A:. Die zweite ist die Anruflinie (Anrufsammeltaxi) zur
-- selben Nummer, oft mit einem anderen Betreiber. Für Fahrgäste ist das eine
-- Linie. Im Bericht gruppiere ich deshalb nach der Nummer (linie), beide
-- route_id landen in derselben Zeile. Wer sie trennen will, nimmt
-- ist_anruflinie dazu.

CREATE VIEW bi.dim_linie AS
SELECT l.linie_sk,
       l.route_id,
       l.kurzname              AS kurzname_damals,
       a.kurzname              AS linie,
       a.langname,
       a.verkehrsmittel,
       a.betreiber,
       (l.route_id LIKE '%:A:') AS ist_anruflinie,
       l.ist_aktuell           AS ist_aktuelle_version,
       coalesce(substring(a.kurzname FROM '^[^0-9]*'), '') || lpad(coalesce(substring(a.kurzname FROM '[0-9]+'), '0'), 4, '0')
                               AS linie_sort
  FROM dim_linie l
  JOIN LATERAL (
        SELECT x.kurzname, x.langname, x.verkehrsmittel, x.betreiber
          FROM dim_linie x
         WHERE x.route_id = l.route_id
         ORDER BY x.gueltig_von DESC
         LIMIT 1
       ) a ON true;

-- ------------------------------------------------------------------ dim_datum, dim_stunde
-- Power BI braucht für "Als Datumstabelle markieren" eine lückenlose Reihe
-- ohne Duplikate. dim_datum ist das schon. Ich ergänze nur Spalten zum
-- Sortieren und Beschriften.

CREATE VIEW bi.dim_datum AS
SELECT d.datum, d.jahr, d.monat, d.iso_woche, d.wochentag_nr, d.wochentag,
       left(d.wochentag, 2)                         AS wochentag_kurz,
       to_char(d.datum, 'DD.MM.')                   AS tag_monat,
       d.ist_feiertag, d.feiertag, d.tagestyp,
       CASE d.tagestyp WHEN 'Werktag' THEN 1 WHEN 'Samstag' THEN 2 ELSE 3 END AS tagestyp_sort,
       d.ist_schulferien, d.ferien
  FROM dim_datum d;

CREATE VIEW bi.dim_stunde AS
SELECT stunde,
       lpad(stunde::text, 2, '0') || ' Uhr' AS stunde_text,
       band, band_sort
  FROM dim_stunde;

-- ------------------------------------------------------------------ fakt_abfahrten
-- Nur der aktuelle und der vorherige Stand (E19). Jeder Stand bringt rund
-- 660.000 Zeilen mit, das Archiv wächst also jeden Werktag um so viel.
-- Für die Fragen im Bericht reichen zwei Stände: "wie ist es jetzt" und
-- "was hat sich zum letzten Stand geändert". Die Geschichte über alle Stände
-- steckt in den Änderungsfakten weiter unten, und die sind klein.
--
-- gemeinde_ags hängt direkt am Fakt und nicht nur an der Haltestelle. So
-- ist dim_gemeinde eine eigene Dimension am Stern und filtert die Fakten
-- direkt. Läge sie hinter dim_haltestelle (Schneeflocke), wäre "Abfahrten
-- je 1.000 Einwohner" umständlicher, weil die Einwohner dann nicht im
-- selben Filterweg lägen.
--
-- im_gemeinsamen_horizont: Der Horizont rückt mit jedem Stand weiter. Ein
-- Vergleich "aktuell gegen vorher" über alle Tage würde deshalb vor allem
-- messen, dass hinten ein Tag dazukommt und vorne einer wegfällt. Verglichen
-- werden darum nur Tage, die beide Stände abdecken.

CREATE VIEW bi.fakt_abfahrten AS
WITH zwei AS (
    SELECT stand_sk, horizont_von, horizont_bis
      FROM dim_stand
     ORDER BY abgerufen_utc DESC
     LIMIT 2
), gemeinsam AS (
    SELECT max(horizont_von) AS von, min(horizont_bis) AS bis FROM zwei
)
SELECT f.stand_sk, f.datum, f.stunde, f.haltestelle_sk, f.linie_sk,
       h.gemeinde_ags,
       f.anzahl,
       (f.datum BETWEEN g.von AND g.bis) AS im_gemeinsamen_horizont
  FROM fakt_abfahrten f
  JOIN zwei z USING (stand_sk)
  JOIN dim_haltestelle h USING (haltestelle_sk)
  CROSS JOIN gemeinsam g;

-- ------------------------------------------------------------------ Abend je Gemeinde
-- Für die Seite "Abend und Sonntag". Das Abendfenster läuft von 4 Uhr bis
-- 4 Uhr am Folgetag (E11), ein Nachtbus um 0:30 gehört also noch zum Abend
-- davor. Das passt nicht zum Kalendertag in fakt_abfahrten, deshalb rechne
-- ich das Fenster hier in SQL und nicht in DAX.
--
-- Die Körnung des Fakts ist die Stunde. "Letzte Abfahrt" heißt hier also:
-- die letzte Stunde, in der noch etwas fährt. 23 bedeutet 23:00 bis 23:59,
-- 25 bedeutet 1:00 bis 1:59 in der Nacht danach. Minutengenau steht es in
-- analyse/nachschlagen.py, für eine Karte reicht die Stunde.
--
-- Jede Gemeinde des Kerngebiets bekommt für jeden Abend eine Zeile, auch
-- ohne eine einzige Abfahrt. Sonst fehlte gerade die Gemeinde, um die es
-- auf dieser Seite geht.
--
-- Nur Abende, deren Fenster ganz im Horizont des Stands liegt. Für den
-- letzten Tag fehlen sonst die Stunden nach Mitternacht.

CREATE VIEW bi.fakt_abend_gemeinde AS
WITH zwei AS (
    SELECT stand_sk, horizont_von, horizont_bis
      FROM dim_stand
     ORDER BY abgerufen_utc DESC
     LIMIT 2
), fenster AS (
    SELECT f.stand_sk,
           CASE WHEN f.stunde < 4 THEN f.datum - 1 ELSE f.datum END AS abendtag,
           CASE WHEN f.stunde < 4 THEN f.stunde + 24 ELSE f.stunde END AS stunde_im_fenster,
           h.gemeinde_ags, f.anzahl
      FROM fakt_abfahrten f
      JOIN zwei z USING (stand_sk)
      JOIN dim_haltestelle h USING (haltestelle_sk)
     WHERE h.gemeinde_ags IS NOT NULL
), je AS (
    SELECT stand_sk, abendtag, gemeinde_ags,
           sum(anzahl)                                           AS abfahrten,
           coalesce(sum(anzahl) FILTER (WHERE stunde_im_fenster >= 20), 0) AS abfahrten_ab_20,
           max(stunde_im_fenster)                                AS letzte_stunde
      FROM fenster
     GROUP BY 1, 2, 3
), raster AS (
    SELECT z.stand_sk, t::date AS abendtag, g.ags AS gemeinde_ags
      FROM zwei z
     CROSS JOIN generate_series(z.horizont_von, z.horizont_bis - 1, interval '1 day') AS t
     CROSS JOIN ref_gemeinde g
     WHERE g.ist_kerngebiet
)
SELECT r.stand_sk, r.abendtag, r.gemeinde_ags,
       coalesce(j.abfahrten, 0)       AS abfahrten,
       coalesce(j.abfahrten_ab_20, 0) AS abfahrten_ab_20,
       j.letzte_stunde,
       (coalesce(j.abfahrten_ab_20, 0) = 0) AS ohne_abfahrt_ab_20
  FROM raster r
  LEFT JOIN je j USING (stand_sk, abendtag, gemeinde_ags);

-- ------------------------------------------------------------------ Standpaare und Änderungen
-- Hier alle Standpaare, nicht nur die letzten zwei. Die Änderungsfakten
-- sind klein, und Stabilität und Kurzfristigkeit sind gerade Fragen über
-- die ganze Laufzeit des Archivs.

CREATE VIEW bi.dim_standpaar AS
SELECT p.standpaar_sk,
       a.stand_id AS stand_alt, n.stand_id AS stand_neu,
       (n.abgerufen_utc AT TIME ZONE 'Europe/Berlin')::date AS abruf_neu_datum,
       to_char(a.abgerufen_utc AT TIME ZONE 'Europe/Berlin', 'DD.MM.') || ' → ' ||
       to_char(n.abgerufen_utc AT TIME ZONE 'Europe/Berlin', 'DD.MM.YYYY') AS bezeichnung,
       p.ist_grosser_wechsel,
       CASE WHEN p.ist_grosser_wechsel THEN 'großer Fahrplanwechsel' ELSE 'laufende Änderung' END AS paarart,
       p.fehler_dazwischen > 0 AS vorlauf_ungenau,
       p.stunden_dazwischen,
       p.standpaar_sk AS paar_sort
  FROM dim_standpaar p
  JOIN dim_stand a ON a.stand_sk = p.stand_sk_alt
  JOIN dim_stand n ON n.stand_sk = p.stand_sk_neu;

-- Je Standpaar und Linie: wie viele Fahrten im Fenster, wie viele davon
-- geändert. Grundlage der Stabilitätsquote. Die Quote selbst rechnet DAX aus
-- den Summen, nicht als Mittel von Quoten (Fallstrick aus der Aufgabe).
CREATE VIEW bi.fakt_vergleich_linie AS
SELECT standpaar_sk, linie_sk, fahrten_alt, fahrten_neu, geaendert, hinzu
  FROM fakt_vergleich_linie;

-- Eine Zeile je geänderter Fahrt an einem Tag. vorlauf_stufe wie in
-- v_kurzfristigkeit (sql/09), die Ziffer vorne sortiert die Stufen.
CREATE VIEW bi.fakt_aenderung AS
SELECT a.aenderung_id, a.standpaar_sk, a.kalendertag AS datum, a.linie_sk,
       a.erste_haltestelle_sk,
       a.art,
       CASE a.art WHEN 'neu' THEN 'Fahrt neu' WHEN 'entfallen' THEN 'Fahrt entfallen'
                  WHEN 'betriebstage' THEN 'andere Betriebstage' WHEN 'halteverlauf' THEN 'anderer Halteverlauf'
                  ELSE 'andere Zeiten' END AS art_text,
       a.verschiebung_min,
       a.vorlauf_tage,
       CASE WHEN a.vorlauf_tage = 0  THEN '1 am selben Tag'
            WHEN a.vorlauf_tage = 1  THEN '2 am Vortag'
            WHEN a.vorlauf_tage <= 7 THEN '3 bis 7 Tage'
            WHEN a.vorlauf_tage <= 14 THEN '4 bis 14 Tage'
            WHEN a.vorlauf_tage <= 28 THEN '5 bis 4 Wochen'
            ELSE '6 mehr als 4 Wochen' END AS vorlauf_stufe
  FROM fakt_aenderung a;

-- Welche Stationen eine Änderung berührt. Eine geänderte Fahrt kann viele
-- Stationen betreffen, deshalb eine eigene Tabelle und keine Spalte.
CREATE VIEW bi.fakt_aenderung_halt AS
SELECT standpaar_sk, linie_sk, haltestelle_sk, art, count(*) AS fahrten
  FROM fakt_aenderung_halt
 GROUP BY 1, 2, 3, 4;

-- ------------------------------------------------------------------ Überblick
-- Jeder Abruf aus dem Register, auch die ohne neuen Stand und die
-- fehlgeschlagenen. Daraus kommen "seit wann läuft es" und "wie oft hat es
-- geklappt".
CREATE VIEW bi.fakt_abruf AS
SELECT (abgerufen_utc AT TIME ZONE 'Europe/Berlin')        AS abgerufen,
       (abgerufen_utc AT TIME ZONE 'Europe/Berlin')::date  AS datum,
       status,
       round(groesse_bytes / 1048576.0, 1)                 AS groesse_mb
  FROM abruf;
