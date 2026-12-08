---
id: qa-testing
version: 1.0.0
---
# QA Testing — przewodnik praktyczny

## Workflow zadania
1. Zaplanuj poziomy testów wg ISTQB: komponentowe, integracyjne, systemowe, akceptacyjne — każdy poziom ma inny cel i zakres.
2. Rozdziel typy testów: funkcjonalne, niefunkcjonalne (wydajność, użyteczność), strukturalne (pokrycie kodu) i związane ze zmianą (confirmation + regresja).
3. Pisz testy automatyczne skupione na zachowaniu widocznym dla użytkownika, nie na szczegółach implementacji (np. `getByRole`/`getByLabel` zamiast klas CSS).
4. Izoluj każdy test: własny stan/dane wejściowe, zero zależności od kolejności wykonania innych testów.
5. Mockuj zależności zewnętrzne, zachowując kontrolowane dane testowe w środowisku stagingowym.
6. Po każdej poprawce błędu uruchom test potwierdzający oraz pakiet regresji obejmujący powiązane funkcje.

## Weryfikacja
- Każdy przypadek testowy ma jasne kryterium pass/fail powiązane z konkretnym wymaganiem/user story.
- Pakiet testów uruchomiony wielokrotnie daje identyczny wynik (brak „flaky” testów powodowanych czasem/kolejnością).
- Po poprawce defektu test potwierdzający przechodzi, a pakiet regresji nie wykazuje nowych niepowodzeń.

## Pułapki i wersje
- „Flaky testy” wynikające z niekontrolowanego czasu asynchronicznego — zamień ręczne opóźnienia na asercje czekające na konkretny stan.
- Testowanie zasobów zewnętrznych spoza kontroli zespołu powoduje niestabilne wyniki niezależne od jakości kodu.
- Nadmierne poleganie na testach e2e zamiast piramidy testów spowalnia pipeline CI.
- Brak rozróżnienia testu regresji od testu potwierdzającego prowadzi do niepełnego pokrycia po poprawce defektu.

## Bezpieczne granice
Nigdy nie uruchamiaj testów obciążeniowych/destrukcyjnych na środowisku produkcyjnym; dane testowe nie mogą zawierać rzeczywistych danych osobowych bez anonimizacji.

## Źródła
- [ISTQB Certified Tester Foundation Level Syllabus v4.0.1](https://www.istqb.org/wp-content/uploads/2024/11/ISTQB_CTFL_Syllabus_v4.0.1.pdf)
- [ISTQB Glossary](https://glossary.istqb.org)
- [ASTQB — Test Levels and Test Types](https://astqb.org/2-2-test-levels-and-test-types/)
- [Playwright — Best Practices](https://playwright.dev/docs/best-practices)
