---
id: cpp-implementation
version: 1.0.0
---
# C++ Implementation — przewodnik praktyczny

## Workflow zadania
1. Zanim użyjesz surowego wskaźnika, ustal czy potrzebujesz własności zasobu — jeśli tak, zastosuj `std::unique_ptr` lub `std::shared_ptr` zamiast `new`/`delete`.
2. Stosuj RAII: zasoby (pliki, mutexy, pamięć) zwalniaj w destruktorze, nigdy ręcznie w wielu miejscach kodu.
3. Preferuj kontenery standardowe (`std::vector`, `std::array`, `std::string`) zamiast tablic C i surowych buforów.
4. Zawsze inicjalizuj zmienne w miejscu deklaracji; unikaj niezainicjalizowanych danych wejściowych do logiki.
5. Włącz ostrzeżenia kompilatora (`-Wall -Wextra -Wpedantic`) oraz sanitizery (ASan/UBSan) w buildach testowych.
6. Przed scaleniem zmian uruchom analizę statyczną (clang-tidy) zgodną z regułami C++ Core Guidelines.

## Weryfikacja
- Kod kompiluje się bez ostrzeżeń przy włączonych flagach `-Wall -Wextra -Wpedantic`.
- Build testowy z sanitizerami (ASan/UBSan) przechodzi bez zgłoszeń naruszeń pamięci.
- Brak nagich `new`/`delete` poza uzasadnionym kodem niskiego poziomu (alokatory, kontenery własne) — potwierdzone przeglądem kodu.

## Pułapki i wersje
- Mieszanie `malloc`/`free` z `new`/`delete` prowadzi do niezdefiniowanego zachowania.
- Przechowywanie wskaźnika/referencji do elementu kontenera, który może zostać zrealokowany (np. `push_back` unieważnia iteratory `std::vector`).
- Zwracanie wskaźnika/referencji do zmiennej lokalnej poza jej zakres (dangling pointer) powoduje trudne do wykrycia błędy.
- C++20/23 wprowadza moduły i koncepty — starszy kod może wymagać jawnej flagi standardu (`-std=c++20`) i weryfikacji kompatybilności.

## Bezpieczne granice
Nie wyłączaj sanitizerów/asercji w kodzie produkcyjnym obsługującym dane niezaufane; waliduj rozmiary buforów przed operacjami kopiowania pamięci.

## Źródła
- [C++ Core Guidelines (isocpp)](https://isocpp.github.io/CppCoreGuidelines/CppCoreGuidelines)
- [C++ Core Guidelines — repozytorium źródłowe](https://github.com/isocpp/CppCoreGuidelines)
- [cppreference.com — Memory management library](https://en.cppreference.com/w/cpp/memory)
