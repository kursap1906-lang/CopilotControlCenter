---
id: python
version: 1.0.0
---

# Python — wiedza operacyjna

## Workflow zadania
Zawsze pracuj w izolowanym środowisku wirtualnym (`venv`), konwencjonalnie w katalogu `.venv` lub `venv` w katalogu projektu — środowisko jest „jednorazowe”, nie powinno trafiać do Git i musi być łatwe do odtworzenia na dowolnej maszynie poleceniem instalującym zależności z pliku requirements/lock.

Pamiętaj, że runtime Pythona nie wymusza adnotacji typów (`typing`) — są one wykorzystywane przez narzędzia zewnętrzne (mypy, pyright, IDE), nie przez interpreter; nie polegaj na nich jako na walidacji danych wejściowych w runtime, lecz traktuj je jako dokumentację i wsparcie statycznej analizy. Python 3.12 wprowadza nową, zwięzłą składnię parametrów typów i instrukcję `type` dla aliasów generycznych, ułatwiając pracę ze statycznymi type checkerami bez dodatkowych importów z modułu `typing`.

Instaluj pakiety wyłącznie wewnątrz aktywnego venv, nigdy globalnie, chyba że użytkownik wyraźnie tego zażąda — `pip install` wykonane wewnątrz aktywowanego środowiska trafia automatycznie tam, bez wpływu na system.

## Pułapki i wersje
Python 2 jest całkowicie wycofany (EOL od 2020) — nowy kod musi celować wyłącznie w Python 3, nie mieszaj składni międzywersyjnej. Moduł `distutils` został usunięty w Python 3.12 — kod lub pakiety polegające na nim wymagają `setuptools` lub innej alternatywy. Python 3.13 wprowadza eksperymentalny tryb free-threaded (PEP 703) i JIT compiler (PEP 744) — nie zakładaj ich stabilności ani kompatybilności wstecznej w kodzie produkcyjnym.

## Bezpieczne granice
Nie instaluj pakietów globalnie poza aktywnym środowiskiem wirtualnym (bez aktywnego venv lub bez jawnej zgody na `--user`) — zawsze twórz lub aktywuj venv przed instalacją zależności. Nie commituj katalogów `venv`/`.venv` ani plików `.env` z sekretami do repozytorium. Nie wyłączaj type-checkingu (masowe usuwanie `# type: ignore`, wyłączanie mypy w CI) bez zgody użytkownika.

## Weryfikacja
- Uruchom `python -m pytest` wewnątrz aktywnego `venv` i potwierdź, że wszystkie testy przechodzą.
- Uruchom `mypy`/`pyright` na zmienionych plikach i sprawdź brak nowych błędów typów.

## Źródła
- [Python Docs — typing module](https://docs.python.org/3/library/typing.html)
- [Python Docs — venv module](https://docs.python.org/3/library/venv.html)
- [Python Docs — What's New in Python 3.12](https://docs.python.org/3/whatsnew/3.12.html)
- [Python Docs — What's New in Python 3.13](https://docs.python.org/3/whatsnew/3.13.html)
