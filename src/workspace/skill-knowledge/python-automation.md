---
id: python-automation
version: 1.0.0
---
# Python Automation — przewodnik praktyczny

## Workflow zadania
1. Izoluj zależności w wirtualnym środowisku (`python -m venv .venv`) dla każdego projektu automatyzacji, zamiast instalować globalnie.
2. Parsuj argumenty wiersza poleceń przez `argparse` zamiast ręcznego `sys.argv`, dodając `--help` i walidację typów.
3. Zamiast `print()` do diagnostyki użyj modułu `logging` z poziomami (DEBUG/INFO/WARNING/ERROR) i konfigurowalnym handlerem.
4. Operacje na plikach/sieci obuduj w `try/except` z konkretnymi wyjątkami (nie gołym `except:`), aby skrypt kończył się czytelnym komunikatem.
5. Pisz skrypty idempotentne dla zadań cyklicznych — ponowne uruchomienie nie powinno duplikować efektów.
6. Dodaj punkt wejścia `if __name__ == "__main__":` i testy jednostkowe (`pytest`) dla logiki odizolowanej od I/O.

## Weryfikacja
- Uruchomienie skryptu bez wymaganego argumentu zwraca czytelny komunikat błędu, nie surowy traceback.
- Logi zawierają znacznik czasu i poziom ważności, co można zweryfikować wywołaniem skryptu z poziomem DEBUG.
- Testy jednostkowe (`pytest`) przechodzą dla logiki biznesowej odizolowanej od operacji I/O.

## Pułapki i wersje
- Używanie `os.system()`/`shell=True` w `subprocess` z danymi niezaufanymi otwiera na wstrzyknięcie poleceń.
- Brak jawnego kodowania plików (zawsze podawaj `encoding="utf-8"` przy otwieraniu plików tekstowych).
- Różnice między Python 3.8 a 3.11+ w `asyncio` i `typing` (np. `list[int]` zamiast `List[int]` od 3.9) — sprawdź minimalną wspieraną wersję.
- Automatyczne skrypty bez blokady równoległego uruchomienia (file lock) mogą się nakładać przy harmonogramie cron.

## Bezpieczne granice
Nigdy nie osadzaj kluczy API/haseł w kodzie źródłowym; nie wykonuj kodu z nieanalizowanego wejścia użytkownika (`eval`/`exec`).

## Źródła
- [Python Docs — venv](https://docs.python.org/3/library/venv.html)
- [Python Docs — argparse](https://docs.python.org/3/library/argparse.html)
- [Python Docs — Logging HOWTO](https://docs.python.org/3/howto/logging.html)
- [PEP 8 — Style Guide for Python Code](https://peps.python.org/pep-0008/)
