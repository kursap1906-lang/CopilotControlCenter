---
id: postgresql
version: 1.0.0
---

# PostgreSQL — wiedza operacyjna

## Workflow zadania
Diagnozuj wolne zapytania przez `EXPLAIN (ANALYZE, BUFFERS)` — pamiętaj, że `ANALYZE` faktycznie wykonuje zapytanie, więc dla mutujących zapytań (INSERT/UPDATE/DELETE) owijaj diagnostykę w `BEGIN; ... ROLLBACK;`, nigdy nie uruchamiaj jej bezpośrednio na danych produkcyjnych bez transakcji wycofywalnej.

Dobieraj typ indeksu do wzorca zapytań: domyślny B-tree obsługuje `<, <=, =, >=, >`, `BETWEEN`, `IN`, `IS NULL`, sortowanie oraz `LIKE 'foo%'` (dopasowanie prefiksu); GIN sprawdza się dla danych kompozytowych — JSONB, tablice, full-text search (`tsvector`); Hash wyłącznie dla równości; GiST/SP-GiST dla danych geometrycznych i zakresowych.

PostgreSQL implementuje realnie trzy poziomy izolacji transakcji (Read Committed domyślnie, Repeatable Read, Serializable) — Read Uncommitted zachowuje się jak Read Committed. Repeatable Read nie dopuszcza phantom read, a Serializable może zgłaszać błędy serializacji wymagające retry logiki w aplikacji. Przy masowym ładowaniu danych wyłącz autocommit, użyj jednej transakcji i preferuj `COPY` zamiast serii pojedynczych `INSERT`.

## Pułapki i wersje
`pg_upgrade` do przejścia między wersjami major wymaga zatrzymania starego klastra, kompatybilnych flag `initdb`/`configure` i reinstalacji plików rozszerzeń — nie wykonuj ponownie `CREATE EXTENSION` dla już istniejących rozszerzeń na nowym klastrze. Flagi `--blobs`/`-b` i `--no-blobs`/`-B` w `pg_dump` są oznaczone jako przestarzałe.

## Bezpieczne granice
Nie wykonuj `DROP TABLE`/`DROP DATABASE`, `TRUNCATE`, destrukcyjnych migracji ani `pg_upgrade`/major version upgrade na środowisku produkcyjnym bez wyraźnego potwierdzenia człowieka. Nie zmieniaj poziomu izolacji globalnie (`ALTER SYSTEM`) bez zgody — stosuj go per-transakcja, gdy to konieczne. Nie uruchamiaj `EXPLAIN ANALYZE` na mutujących zapytaniach na produkcji bez `BEGIN...ROLLBACK`. Nie modyfikuj danych uwierzytelniających w `pg_hba.conf` automatycznie.

## Weryfikacja
- Uruchom `EXPLAIN (ANALYZE, BUFFERS)` na zapytaniu i potwierdź użycie oczekiwanego indeksu zamiast Seq Scan.
- Sprawdź w `pg_stat_activity`/logach brak zawieszonych transakcji po zakończeniu operacji.

## Źródła
- [PostgreSQL Docs — EXPLAIN](https://www.postgresql.org/docs/current/sql-explain.html)
- [PostgreSQL Docs — Index Types](https://www.postgresql.org/docs/current/indexes-types.html)
- [PostgreSQL Docs — Transaction Isolation](https://www.postgresql.org/docs/current/transaction-iso.html)
- [PostgreSQL Docs — pg_upgrade](https://www.postgresql.org/docs/current/pgupgrade.html)
