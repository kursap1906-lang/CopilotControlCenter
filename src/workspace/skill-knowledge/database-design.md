---
id: database-design
version: 1.0.0
---
# Database Design — przewodnik praktyczny

## Workflow zadania
1. Zacznij od modelu encji-relacji: zidentyfikuj encje, atrybuty i kardynalności relacji przed tworzeniem tabel.
2. Normalizuj schemat do co najmniej 3NF (eliminacja redundancji, zależności przechodnich), chyba że świadomie denormalizujesz dla wydajności odczytu.
3. Definiuj klucze obce i ograniczenia integralności (`NOT NULL`, `UNIQUE`, `CHECK`) w bazie, nie tylko w warstwie aplikacji.
4. Dobieraj typ indeksu do wzorca zapytań: B-Tree jako domyślny, GIN/GiST dla JSONB/pełnotekstowego wyszukiwania, BRIN dla bardzo dużych, posortowanych tabel.
5. Twórz indeksy wielokolumnowe zgodnie z kolejnością filtrowania/sortowania w najczęstszych zapytaniach.
6. Weryfikuj plany zapytań przez `EXPLAIN ANALYZE` przed i po dodaniu indeksu, monitoruj wykorzystanie przez `pg_stat_user_indexes`.

## Weryfikacja
- `EXPLAIN ANALYZE` dla najczęstszych zapytań pokazuje użycie planowanego indeksu, a nie pełny skan tabeli.
- Każda tabela ma klucz główny, a relacje many-to-many są realizowane przez tabelę łączącą z kluczami obcymi.
- Próba wstawienia danych naruszających ograniczenia (`NOT NULL`/`UNIQUE`/`CHECK`) jest odrzucana przez bazę, nie tylko przez aplikację.

## Pułapki i wersje
- Nadmiarowe indeksowanie spowalnia zapisy (`INSERT`/`UPDATE`) i zwiększa zużycie dysku — każdy indeks trzeba uzasadnić konkretnym zapytaniem.
- Indeksy wyrażeniowe są wymagane, gdy zapytania filtrują po funkcji kolumny (np. `LOWER(email)`), inaczej indeks nie zostanie użyty.
- Brak reindeksowania przy silnie aktualizowanych tabelach prowadzi do „bloat” indeksów i spadku wydajności.
- Nadmierna denormalizacja bez udokumentowanego powodu utrudnia spójność danych przy współbieżnych zapisach.

## Bezpieczne granice
Nie przechowuj haseł/tokenów w postaci jawnej — używaj haszowania (bcrypt/argon2) na poziomie aplikacji; ogranicz uprawnienia kont bazodanowych zgodnie z zasadą najmniejszych uprawnień.

## Źródła
- [PostgreSQL Docs — Indexes](https://www.postgresql.org/docs/current/indexes.html)
- [PostgreSQL Docs — Performance Tips](https://www.postgresql.org/docs/current/performance-tips.html)
- [PostgreSQL Docs — Constraints](https://www.postgresql.org/docs/current/ddl-constraints.html)
