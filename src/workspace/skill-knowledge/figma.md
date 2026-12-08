---
id: figma
version: 1.0.0
---

# Figma — wiedza operacyjna

## Workflow zadania
Rozróżniaj zakres dwóch API: REST API (asynchroniczne, zewnętrzne, autentykacja przez access token lub OAuth2) do automatyzacji CI/eksportu assetów na zapisanym pliku, oraz Plugin API (JavaScript + HTML UI, komunikacja przez globalny obiekt `figma`) do pracy w czasie rzeczywistym wewnątrz otwartego dokumentu. Do eksportu grafik używaj REST API Images endpoint (PNG/SVG/JPG) zamiast ręcznego screenshotowania.

Pliki Figma są drzewem node'ów: `DocumentNode` (root) → `PageNode` (jedna lub więcej stron) → warstwy jako children. Figma stosuje dynamic page loading — nie wszystkie strony są w pełni załadowane w pamięci jednocześnie, więc nie zakładaj natychmiastowej dostępności danych całego pliku. Odpowiedź `GET /v1/files/:key` zawiera m.in. `document`, `components` (mapa node ID → metadane), `componentSets` i `styles` — sprawdzaj te mapy, by poprawnie identyfikować instancje pochodzące z bibliotek.

Pamiętaj o kluczowym ograniczeniu Plugin API: wiele właściwości node'ów (np. `fills`, `selection`) jest `readonly` — nie można ich mutować in-place. Skopiuj cały obiekt/tablicę, zmodyfikuj kopię i przypisz ją na nowo w całości.

## Pułapki i wersje
Próba bezpośredniej mutacji readonly-properties rzuci błąd w runtime pluginu. Mylenie zakresu REST API (operacje asynchroniczne na zapisanym pliku) z Plugin API (operacje w aktywnej sesji edytora) prowadzi do błędnych założeń o synchronizacji danych.

## Bezpieczne granice
Nie publikuj automatycznie bibliotek komponentów ani style guide'ów (publish library) i nie nadpisuj głównych komponentów (master components) w design systemie bez wyraźnej zgody człowieka — zmiany propagują się do wszystkich instancji w organizacji. Nie usuwaj ani nie nadpisuj stron czy node'ów bez kopii zapasowej lub wersji.

## Weryfikacja
- Po operacji na node'ach sprawdź w panelu warstw, że struktura drzewa (liczba stron/warstw) odpowiada oczekiwaniom.
- Dla eksportu przez REST API zweryfikuj kod odpowiedzi HTTP 200 oraz poprawny format wygenerowanego pliku (PNG/SVG).

## Źródła
- [Figma Developers — REST API](https://developers.figma.com/docs/rest-api/)
- [Figma Developers — File Endpoints](https://developers.figma.com/docs/rest-api/file-endpoints/)
- [Figma Developers — Accessing the Document](https://developers.figma.com/docs/plugins/accessing-document/)
- [Figma Developers — Editing Properties](https://developers.figma.com/docs/plugins/editing-properties/)
