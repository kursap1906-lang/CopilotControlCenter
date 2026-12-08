---
id: flutter-implementation
version: 1.0.0
---
# Flutter Implementation — przewodnik praktyczny

## Workflow zadania
1. Dziel duże widgety na mniejsze, lokalne komponenty — ogranicza to zasięg `setState()` i liczbę rebuildów.
2. Używaj konstruktorów `const` dla widgetów niezmiennych, aby framework mógł ponownie wykorzystywać instancje bez przebudowy.
3. Dla list/siatek z wieloma elementami stosuj `ListView.builder`/`GridView.builder` zamiast budowania wszystkich elementów naraz.
4. Unikaj kosztownych operacji (I/O, obliczenia, zapytania) wewnątrz `build()` — przenieś je do warstwy logiki (Bloc/Riverpod/Provider).
5. Wybierz jedno rozwiązanie do zarządzania stanem i stosuj je konsekwentnie w całym projekcie.
6. Diagnozuj jank w widoku Performance Flutter DevTools przed i po wprowadzeniu optymalizacji.

## Weryfikacja
- Widok Performance w DevTools nie pokazuje przekroczonych klatek (jank) podczas scrollowania list na docelowym urządzeniu.
- Brak wywołań sieciowych/bazodanowych bezpośrednio w metodzie `build()` — zweryfikowane przeglądem kodu.
- Listy dynamiczne korzystają z wariantu `.builder`, a widgety statyczne są oznaczone `const` tam, gdzie to możliwe.

## Pułapki i wersje
- Wywołanie `setState()` wysoko w drzewie przebudowuje całe poddrzewo — lokalizuj stan jak najniżej, gdzie faktycznie się zmienia.
- Nadużycie `IntrinsicHeight`/`IntrinsicWidth` wymusza dodatkowe przebiegi layoutu i kosztuje wydajność.
- `Opacity` i zbędne przycinanie (clipping) są kosztowne — rozważ `FadeTransition` dla animacji przezroczystości.
- API i domyślne zachowania zmieniają się między kanałami stable/beta SDK — przed aktualizacją sprawdź listę breaking changes.

## Bezpieczne granice
Nie przechowuj sekretów/kluczy API w kodzie klienckim Fluttera (łatwe do wyodrębnienia z APK/IPA) — korzystaj z backendu pośredniczącego.

## Źródła
- [Flutter — Performance best practices](https://docs.flutter.dev/perf/best-practices)
- [Flutter — Performance overview](https://docs.flutter.dev/perf)
- [Flutter — Breaking changes](https://docs.flutter.dev/release/breaking-changes)
