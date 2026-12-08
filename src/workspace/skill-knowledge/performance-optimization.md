---
id: performance-optimization
version: 1.0.0
---
# Performance Optimization — przewodnik praktyczny

## Workflow zadania
1. Zmierz przed optymalizacją: zbierz dane terenowe (CrUX) i laboratoryjne (Lighthouse) dla Core Web Vitals — LCP, INP, CLS.
2. Optymalizuj LCP (cel <2.5s): priorytetyzuj ładowanie głównego obrazu/tekstu (`fetchpriority="high"`, preload krytycznych zasobów), skróć czas odpowiedzi serwera.
3. Optymalizuj INP (cel <200ms): dziel długie zadania JS na mniejsze fragmenty, odkładaj mniej istotną pracę przez `requestIdleCallback`/web workers.
4. Optymalizuj CLS (cel <0.1): rezerwuj miejsce dla obrazów/fontów (`width`/`height`, `aspect-ratio`), unikaj wstrzykiwania treści nad istniejącą zawartością.
5. Redukuj rozmiar i liczbę zasobów: code-splitting, lazy loading obrazów poniżej folda, kompresja, minifikacja.
6. Zweryfikuj poprawę na realnym 75. percentylu użytkowników (dane terenowe), nie tylko w jednorazowym teście laboratoryjnym.

## Weryfikacja
- Raport z danych terenowych (CrUX/Search Console) pokazuje, że min. 75% wizyt osiąga próg „good” dla LCP, INP i CLS.
- Audyt Lighthouse po zmianach pokazuje wyższy wynik Performance niż przed optymalizacją, przy tej samej metodologii pomiaru.
- Brak blokujących renderowanie skryptów synchronicznych w `<head>` bez `defer`/`async` — zweryfikowane przeglądem źródła strony.

## Pułapki i wersje
- INP zastąpiło FID jako oficjalny Core Web Vital w marcu 2024 — starsze raporty/narzędzia odwołujące się do FID są nieaktualne.
- Optymalizacja wyłącznie pod testy laboratoryjne bez weryfikacji danych terenowych realnych użytkowników.
- Zastosowanie `loading="lazy"` do obrazu LCP opóźnia jego wyświetlenie — nie stosuj lazy loading do głównego obrazu powyżej folda.
- Nadmierna liczba bibliotek stron trzecich bez kontroli ładowania degraduje INP.

## Bezpieczne granice
Nie wprowadzaj optymalizacji kosztem usunięcia walidacji danych/bezpiecznych nagłówków (np. nie wyłączaj CSP dla przyspieszenia ładowania skryptów).

## Źródła
- [web.dev — Core Web Vitals](https://web.dev/articles/vitals)
- [Google Search Central — Understanding Core Web Vitals](https://developers.google.com/search/docs/appearance/core-web-vitals)
- [web.dev — Learn Core Web Vitals](https://web.dev/explore/learn-core-web-vitals)
