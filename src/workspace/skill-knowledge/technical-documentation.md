---
id: technical-documentation
version: 1.0.0
---
# Technical Documentation — przewodnik praktyczny

## Workflow zadania
1. Sklasyfikuj dokument wg Diátaxis: tutorial (nauka przez działanie), przewodnik „jak zrobić” (konkretny cel), referencja (fakty, API) lub wyjaśnienie (kontekst, dlaczego).
2. Pisz w drugiej osobie, stroną czynną i krótkimi zdaniami — unikaj żargonu bez wyjaśnienia przy pierwszym użyciu.
3. Numeruj instrukcje krokowe i testuj je sekwencyjnie — czytelnik musi móc wykonać kroki dokładnie w podanej kolejności bez zgadywania.
4. Fragmenty kodu opatrz kontekstem (co robi polecenie, jakie są wymagania wstępne) i formatuj w blokach z oznaczeniem języka.
5. Dodaj sekcję troubleshooting dla najczęstszych błędów, z konkretnym komunikatem błędu i rozwiązaniem.
6. Utrzymuj dokumentację równolegle ze zmianami kodu — traktuj ją jako część definition of done dla funkcji.

## Weryfikacja
- Dokument ma jeden jasno określony typ (tutorial/how-to/reference/explanation), potwierdzony spójną strukturą nagłówków.
- Każdy krok instrukcji da się wykonać bez dodatkowej wiedzy niewspomnianej wcześniej w dokumencie — zweryfikowane przejściem krok po kroku.
- Wszystkie linki wewnętrzne/zewnętrzne prowadzą do istniejących, aktualnych zasobów.

## Pułapki i wersje
- Łączenie tutorialu z referencją API w jednym dokumencie myli czytelnika szukającego szybkiej odpowiedzi.
- Dokumentacja pisana w stronie biernej i bezosobowej utrudnia odbiorcy zrozumienie, kto ma wykonać jaką akcję.
- Brak wersjonowania dokumentacji względem wersji produktu prowadzi do instrukcji niezgodnych z aktualnym UI/API.
- Zbyt ogólne nagłówki utrudniają skanowanie treści i wyszukiwanie informacji.

## Bezpieczne granice
Nie publikuj w dokumentacji poufnych danych konfiguracyjnych (kluczy, adresów wewnętrznych serwerów, danych produkcyjnych klientów).

## Źródła
- [Google Developer Documentation Style Guide](https://developers.google.com/style)
- [Diátaxis Framework](https://diataxis.fr/)
