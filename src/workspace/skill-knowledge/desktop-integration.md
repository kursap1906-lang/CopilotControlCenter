---
id: desktop-integration
version: 1.0.0
---
# Desktop Integration — przewodnik praktyczny

## Workflow zadania
1. Oddzielaj proces główny (dostęp do systemu/plików) od procesu renderera (UI) — komunikuj się wyłącznie przez zdefiniowany kanał IPC.
2. Włącz izolację kontekstu (`contextIsolation: true`) i wyłącz `nodeIntegration` w rendererze — udostępniaj API przez `preload.js` z `contextBridge`.
3. Integruj z funkcjami systemowymi (tray, powiadomienia, skróty globalne, menu natywne) i testuj je osobno na każdej docelowej platformie.
4. Zaimplementuj auto-aktualizację z podpisem kodu, aby użytkownicy nie instalowali niezaufanych binarek.
5. Konfiguruj pakowanie per platforma (instalatory MSI/DMG/AppImage) z poprawnymi uprawnieniami i ikonami.
6. Testuj zachowanie offline oraz przy ograniczonych uprawnieniach systemowych (np. brak zapisu w katalogu chronionym).

## Weryfikacja
- Aplikacja uruchomiona z czystego profilu systemowego (bez środowiska deweloperskiego) działa poprawnie na każdej docelowej platformie.
- Nawigacja do zewnętrznego URL otwiera domyślną przeglądarkę, a nie okno aplikacji — sprawdzone ręcznie.
- Renderer ładujący treść zdalną ma wyłączony `nodeIntegration` i włączoną `contextIsolation` — zweryfikowane w konfiguracji okna.

## Pułapki i wersje
- Włączony `nodeIntegration` razem z ładowaniem zdalnej/niezaufanej treści umożliwia wykonanie dowolnego kodu Node.js z poziomu strony webowej.
- Domyślne wartości `contextIsolation` zmieniały się między wersjami frameworka — zawsze sprawdź ustawienia domyślne bieżącej wersji.
- Brak walidacji danych przesyłanych przez IPC z renderera do procesu głównego otwiera furtkę do eskalacji uprawnień.
- Różnice w uprawnieniach systemowych (sandboxing macOS, UAC Windows) wymagają osobnych testów per platforma.

## Bezpieczne granice
Traktuj każdy renderer wyświetlający treść spoza kontrolowanego źródła jako niezaufany; nie udostępniaj mu pełnego API Node.js/systemu plików bezpośrednio.

## Źródła
- [Electron Docs — Security](https://www.electronjs.org/docs/latest/tutorial/security)
- [Electron Docs — Context Isolation](https://www.electronjs.org/docs/latest/tutorial/context-isolation)
- [Electron Docs — Application Distribution](https://www.electronjs.org/docs/latest/tutorial/application-distribution)
