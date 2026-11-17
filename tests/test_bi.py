"""
Tests für die Berichtssichten im Schema bi (Phase 6).
Autor: Rustam T.

Geprüft wird, was in den Sichten an Logik steckt und im Bericht falsch
aussähe, ohne dass es jemand merkt: das Abendfenster über Mitternacht,
Gemeinden ohne Abfahrt, die Auswahl der zwei Stände, der gemeinsame
Horizont und der aktuelle Name einer umbenannten Haltestelle.

Die Fixtures db und bi stehen in tests/conftest.py. bi ist der Name des
Berichtsschemas im Test, damit die echten Sichten unberührt bleiben.
"""

from datetime import date, datetime, timezone

from test_scd2 import scd2, staging

KA = "08212000"      # Karlsruhe, Kerngebiet
LEER = "08215999"    # erfundene Gemeinde im Kerngebiet ohne Haltestelle
RAND = "08236999"    # erfundene Gemeinde außerhalb des Kerngebiets


def stand(conn, nr: int, tag: int, tage: int) -> int:
    """Stand nr, abgerufen am <tag>.11.2026 12 Uhr UTC, Horizont <tage> Tage."""
    von = date(2026, 11, tag)
    bis = date(2026, 11, tag + tage - 1)
    return conn.execute(
        """INSERT INTO dim_stand (stand_id, abgerufen_utc, inhalts_hash, zip_hash, groesse_bytes,
                                  horizont_von, horizont_bis)
           VALUES (%s, %s, 'h', 'z', 1048576, %s, %s) RETURNING stand_sk""",
        (f"s{nr}", datetime(2026, 11, tag, 12, tzinfo=timezone.utc), von, bis),
    ).fetchone()[0]


def gemeinden(conn) -> None:
    conn.execute(
        """INSERT INTO ref_gemeinde VALUES
           (%s, 'Karlsruhe', 'Stadt', '08212', 'Karlsruhe (Stadtkreis)', 300000, 173.4, true),
           (%s, 'Leerdorf', 'Gemeinde', '08215', 'Karlsruhe (Landkreis)', 1000, 10, true),
           (%s, 'Randdorf', 'Gemeinde', '08236', 'Enzkreis (Landkreis)', 2000, 20, false)""",
        (KA, LEER, RAND),
    )


def fahrt(conn, stand_sk: int, tag: int, stunde: int, anzahl: int = 1, station: str = "A") -> None:
    """Abfahrten an Station <station> (Linie r1) am <tag>.11. in Stunde <stunde>."""
    conn.execute(
        """INSERT INTO fakt_abfahrten
           SELECT %s, %s, %s, h.haltestelle_sk, l.linie_sk, %s
             FROM dim_haltestelle h, dim_linie l
            WHERE h.station_id = %s AND h.ist_aktuell AND l.route_id = 'r1' AND l.ist_aktuell""",
        (stand_sk, date(2026, 11, tag), stunde, anzahl, station),
    )


def test_abend_ueber_mitternacht_und_leere_gemeinde(db, bi):
    gemeinden(db)
    s = stand(db, 1, 10, 2)                 # Horizont 10. und 11.11.
    staging(db, {"A": ("Alpha", "49.0", "8.4")})
    scd2(db, s)
    fahrt(db, s, 10, 8)                     # Di 08 Uhr
    fahrt(db, s, 10, 21)                    # Di 21 Uhr
    fahrt(db, s, 11, 1, anzahl=2)           # Mi 01 Uhr, gehört zum Dienstagabend
    fahrt(db, s, 11, 4)                     # Mi 04 Uhr, gehört schon zum Mittwoch

    zeilen = db.execute(
        f"""SELECT abendtag, gemeinde_ags, abfahrten, abfahrten_ab_20, letzte_stunde, ohne_abfahrt_ab_20
              FROM {bi}.fakt_abend_gemeinde ORDER BY gemeinde_ags"""
    ).fetchall()

    # Nur der Dienstag: Für den Mittwochabend fehlt die Nacht danach im Horizont.
    # Randdorf fehlt, weil es nicht im Kerngebiet liegt.
    assert zeilen == [
        (date(2026, 11, 10), KA, 4, 3, 25, False),
        (date(2026, 11, 10), LEER, 0, 0, None, True),
    ]


def test_nur_zwei_staende_und_gemeinsamer_horizont(db, bi):
    gemeinden(db)
    staging(db, {"A": ("Alpha", "49.0", "8.4")})
    s1 = stand(db, 1, 10, 3)                # 10. bis 12.
    scd2(db, s1)
    s2 = stand(db, 2, 11, 3)                # 11. bis 13.
    scd2(db, s2)
    s3 = stand(db, 3, 12, 3)                # 12. bis 14.
    scd2(db, s3)
    for s, tage in ((s1, (10, 11, 12)), (s2, (11, 12, 13)), (s3, (12, 13, 14))):
        for t in tage:
            fahrt(db, s, t, 8)

    zeilen = db.execute(
        f"""SELECT stand_sk, datum, im_gemeinsamen_horizont
              FROM {bi}.fakt_abfahrten ORDER BY stand_sk, datum"""
    ).fetchall()
    d = lambda t: date(2026, 11, t)  # noqa: E731
    assert zeilen == [
        (s2, d(11), False), (s2, d(12), True), (s2, d(13), True),
        (s3, d(12), True), (s3, d(13), True), (s3, d(14), False),
    ]

    rollen = db.execute(f"SELECT stand_sk, rolle FROM {bi}.dim_stand ORDER BY stand_sk").fetchall()
    assert rollen == [(s1, "Archiv"), (s2, "vorheriger"), (s3, "aktuell")]


def test_umbenannte_haltestelle_hat_einen_aktuellen_namen(db, bi):
    gemeinden(db)
    s1 = stand(db, 1, 10, 1)
    staging(db, {"B": ("Beta", "49.0", "8.4")})
    scd2(db, s1)
    s2 = stand(db, 2, 11, 1)
    staging(db, {"B": ("Beta Nord", "49.0", "8.4")})
    scd2(db, s2)

    zeilen = db.execute(
        f"""SELECT name_damals, name_aktuell, ist_aktuelle_version
              FROM {bi}.dim_haltestelle ORDER BY gueltig_von"""
    ).fetchall()
    assert zeilen == [("Beta", "Beta Nord", False), ("Beta Nord", "Beta Nord", True)]


def test_gemeinde_im_bericht(db, bi):
    """Kerngebiet immer, Randgemeinde nur mit Haltestelle."""
    gemeinden(db)
    s = stand(db, 1, 10, 1)
    staging(db, {"A": ("Alpha", "49.0", "8.4")})
    scd2(db, s)
    ags = [r[0] for r in db.execute(f"SELECT ags FROM {bi}.dim_gemeinde ORDER BY ags")]
    assert ags == [KA, LEER]
