# Die Befehle, die ich am häufigsten brauche.
# Autor: Rustam T.

.PHONY: start stopp status installieren landing abfrage test profil laden pruefen aenderungen messen spark-bauen parquet spark-vergleich spark-aenderungen spark-messen karte gegenpruefung

start:
	docker compose up -d

stopp:
	docker compose down

status:
	docker compose ps

installieren:
	pip install -r requirements-analyse.txt

# Releases holen, fehlende Manifeste nachbauen, alles in MongoDB schreiben.
# Darf beliebig oft laufen.
landing:
	python sammler/lade_landing_zone.py

# Welche GTFS-Dateien haben sich je Stand geändert?
abfrage:
	python analyse/geaenderte_dateien.py

# Tests für die Betriebstag-Logik (Phase 2)
test:
	python -m pytest

# Profil eines Stands, zum Beispiel: make profil STAND=data/raw/kvv_gtfs_2026-11-04T120817Z.zip
profil:
	python analyse/profil.py $(STAND)

# Alle noch nicht geladenen Stände ins Sternschema (Phase 3), danach die
# Änderungen zwischen den Ständen (Phase 4). Darf beliebig oft laufen.
laden:
	python laden/lade_postgres.py

# Nur die Prüfabfragen auf das Sternschema
pruefen:
	python laden/lade_postgres.py --nur-pruefen

# Nur die Änderungen zwischen Ständen nachladen (Phase 4)
aenderungen:
	python laden/lade_aenderungen.py

# Phase 5: Pandas messen (Laufzeit und Speicher für alle Standpaare)
messen:
	python analyse/messung.py

# Phase 5: Spark. Alles läuft im Container, Java und Spark braucht der
# Rechner selbst nicht. Postgres muss laufen (make start).
spark-bauen:
	docker compose build spark

# ZIP -> Parquet und alle Abfahrten je Stand. Darf beliebig oft laufen.
parquet:
	docker compose run --rm spark python3 spark/parquet.py
	docker compose run --rm spark python3 spark/abfahrten.py

# Rechnen Pandas und Spark dasselbe? Exit-Code 1 bei Unterschied.
spark-vergleich:
	docker compose run --rm spark python3 spark/vergleich.py

# Änderungen mit Spark nach PostgreSQL (Gegenstück zu make aenderungen)
spark-aenderungen:
	docker compose run --rm spark python3 spark/aenderungen.py

spark-messen:
	docker compose run --rm spark python3 spark/messung_spark.py

# Phase 6: Gemeindeflächen als TopoJSON für die Formenkarte in Power BI.
# Nur nötig, wenn eine neue VG250 erscheint. Die Datei liegt im Repo.
karte:
	python dashboard/karte.py

# Phase 6: drei Zahlen aus dem Dashboard mit SQL nachrechnen
gegenpruefung:
	docker compose exec -T postgres sh -c 'psql -U "$$POSTGRES_USER" -d "$$POSTGRES_DB"' < dashboard/gegenpruefung.sql
