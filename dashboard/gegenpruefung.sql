-- Gegenprüfung: drei Zahlen aus dem Dashboard mit SQL nachrechnen (Phase 6).
-- Autor: Rustam T.
--
-- Jede Abfrage rechnet eine Kennzahl aus kennzahlen.dax unabhängig von
-- Power BI nach, direkt auf den Tabellen im Schema public, nicht auf den
-- Sichten in bi. So prüft sie auch, ob die Sichten richtig sind.
-- Die Werte zum Vergleich trage ich unten im Ergebnisblock ein.
--
-- Aufruf:
--   docker compose exec -T postgres psql -U kvv -d kvv_fahrplan < dashboard/gegenpruefung.sql


-- 1. Abfahrten je 1.000 Einwohner, eine Gemeinde, ein Tag, aktueller Stand.
--    Im Bericht: Seite Bedienqualität, Tabelle, Gemeinde Karlsruhe, Slicer
--    auf den gewählten Kalendertag.
WITH eingabe AS (
    SELECT '08212000'::text AS ags, DATE '2026-11-24' AS tag
), aktuell AS (
    SELECT stand_sk FROM dim_stand ORDER BY abgerufen_utc DESC LIMIT 1
)
SELECT g.gemeinde, e.tag,
       sum(f.anzahl)                                          AS abfahrten,
       g.einwohner,
       round(sum(f.anzahl) * 1000.0 / g.einwohner, 1)         AS je_1000_einwohner
  FROM fakt_abfahrten f
  JOIN aktuell a USING (stand_sk)
  JOIN dim_haltestelle h USING (haltestelle_sk)
  JOIN ref_gemeinde g ON g.ags = h.gemeinde_ags
  JOIN eingabe e ON e.ags = g.ags AND f.datum = e.tag
 GROUP BY g.gemeinde, e.tag, g.einwohner;


-- 2. Stabilitätsquote ohne große Wechsel für eine Linie, über alle
--    Standpaare. Im Bericht: Seite Stabilität, Tabelle.
--    Bewusst über die Liniennummer und nicht über linie_sk: Hat die Linie
--    mehrere SCD2-Versionen oder eine Anruflinie zur selben Nummer, gehören
--    alle dazu, genau wie im Bericht. 164 ist die Linie mit den meisten
--    Änderungen bis zum 17.11.2026.
WITH eingabe AS (
    SELECT '164'::text AS linie
)
SELECT e.linie,
       sum(v.fahrten_alt) AS fahrten,
       sum(v.geaendert)   AS geaendert,
       round(100 * (1 - sum(v.geaendert)::numeric / sum(v.fahrten_alt)), 1) AS quote_prozent
  FROM fakt_vergleich_linie v
  JOIN dim_standpaar p USING (standpaar_sk)
  JOIN dim_linie l USING (linie_sk)
  JOIN eingabe e ON l.route_id IN (SELECT route_id FROM dim_linie WHERE ist_aktuell AND kurzname = e.linie)
 WHERE NOT p.ist_grosser_wechsel
 GROUP BY e.linie;


-- 3. Median des Vorlaufs über alle Änderungen. Im Bericht: Seite
--    Kurzfristigkeit, Karte, ohne Slicer.
--    percentile_disc liefert wie MEDIAN in DAX bei ganzen Zahlen einen
--    Wert, der wirklich vorkommt, solange die Anzahl ungerade ist. Bei
--    gerader Anzahl mittelt DAX die beiden mittleren Werte, deshalb steht
--    percentile_cont daneben.
SELECT count(*)                                                    AS aenderungen,
       percentile_disc(0.5) WITHIN GROUP (ORDER BY vorlauf_tage)   AS median_disc,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY vorlauf_tage)   AS median_wie_dax
  FROM fakt_aenderung;


-- Ergebnis der Gegenprüfung
-- Datum:
-- Stand im Bericht:
-- 1. Karlsruhe je 1.000 EW   SQL:          Dashboard:
-- 2. 164 Quote ohne große    SQL:          Dashboard:
-- 3. Vorlauf Median          SQL:          Dashboard:
