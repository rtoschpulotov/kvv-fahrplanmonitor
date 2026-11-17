"""
Gemeindeflächen des Kerngebiets als TopoJSON für die Formenkarte in Power BI.
Autor: Rustam T.

Warum TopoJSON: Die Formenkarte ("Shape Map") in Power BI nimmt eigene
Flächen nur als TopoJSON an. GeoJSON oder ein GeoPackage versteht sie nicht.
TopoJSON speichert jede gemeinsame Grenze zweier Gemeinden nur einmal. Die
Datei wird dadurch deutlich kleiner, und beim Vereinfachen bleiben
Nachbargemeinden lückenlos aneinander.

Warum vereinfachen: Die VG250 ist für den Maßstab 1:250.000 gezeichnet. Für
eine Karte mit 57 Gemeinden auf einer Berichtsseite sind das viel mehr
Punkte als nötig, und Power BI wird damit spürbar langsamer. Ich vereinfache
mit einer Toleranz von 50 Metern. Bei der Größe der Karte im Bericht ist der
Unterschied nicht zu sehen.

Warum WGS84: Die Formenkarte erwartet Längen- und Breitengrade. Die VG250
liegt in ETRS89 / UTM 32N (Meter), deshalb rechne ich um. Vereinfacht wird
vorher, solange die Toleranz noch in Metern angegeben werden kann.

Jede Fläche trägt als Eigenschaft den AGS. Darüber verbindet Power BI sie
mit bi.dim_gemeinde[karten_id].

Aufruf (aus dem Repo-Ordner):
    python dashboard/karte.py
Die Gemeindegrenzen werden wie in laden/lade_postgres.py gesucht
(Umgebungsvariable KVV_GEODATEN oder ../geodaten).

Lizenz der Flächen: © BKG (2026) dl-de/by-2-0, Quellenvermerk im README.
"""

import os
import sys
from pathlib import Path

import topojson

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "analyse"))

from gemeinden import KERNGEBIET, lies_gemeinden  # noqa: E402

STANDARD_GEODATEN = REPO.parent / "geodaten" / "vg250-ew_12-31.utm32s.gpkg.ebenen"
ZIEL = REPO / "dashboard" / "gemeinden_kerngebiet.topojson"
TOLERANZ_METER = 50


def finde_gpkg() -> Path:
    pfad = Path(os.environ.get("KVV_GEODATEN", STANDARD_GEODATEN))
    gpkg = pfad if pfad.suffix == ".gpkg" else next(pfad.rglob("*.gpkg"), None)
    if gpkg is None or not gpkg.exists():
        raise SystemExit(f"Gemeindegrenzen nicht gefunden unter {pfad}.")
    return gpkg


def main() -> int:
    g = lies_gemeinden(finde_gpkg())
    g = g[g["kreis"].isin(KERNGEBIET)].copy()
    # Eine Gemeinde kann in der VG250 aus mehreren Teilflächen bestehen
    # (Exklaven). Für die Karte fasse ich sie zu einer Zeile je AGS zusammen,
    # sonst gäbe es den Schlüssel mehrfach.
    g = g.dissolve(by="ags", as_index=False, aggfunc="first")
    g = g[["ags", "gemeinde", "geometry"]].rename(columns={"ags": "AGS", "gemeinde": "Gemeinde"})

    # Erst topologisch vereinfachen (in Metern), dann nach WGS84.
    topo = topojson.Topology(g, prequantize=False, toposimplify=TOLERANZ_METER, object_name="gemeinden")
    vereinfacht = topo.to_gdf().set_crs(g.crs, allow_override=True).to_crs("EPSG:4326")
    # prequantize auf 1e5 Schritte: bei rund 60 km Ausdehnung etwa 1 Meter.
    ergebnis = topojson.Topology(vereinfacht, prequantize=100_000, object_name="gemeinden")
    ZIEL.write_text(ergebnis.to_json(), encoding="utf-8")

    print(f"{len(g)} Gemeinden nach {ZIEL.relative_to(REPO)} geschrieben, "
          f"{ZIEL.stat().st_size / 1024:.0f} KB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
