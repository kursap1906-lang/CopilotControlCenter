---
id: cpp
version: 1.0.0
---

# C++ — wiedza operacyjna

## Workflow zadania
Stosuj RAII (Resource Acquisition Is Initialization) jako podstawową zasadę zarządzania zasobami: wiąż cykl życia zasobu (pamięć, uchwyt pliku, mutex, połączenie sieciowe) z czasem życia obiektu. Konstruktor zdobywa zasób lub ustanawia niezmienniki klasy albo rzuca wyjątek; destruktor zwalnia zasób i **nigdy** nie rzuca wyjątków — rzucenie wyjątku podczas stack unwinding wywołuje `std::terminate`. To gwarantuje brak wycieków i bezpieczeństwo wyjątków.

Preferuj `std::unique_ptr` (od C++11) nad surowym `new`/`delete` jako domyślny sposób zarządzania własnością zasobu — jest ruchomy (move-only), nie kopiowalny, co wymusza jednoznaczną własność. Unikaj mieszania surowych wskaźników ze smart pointerami w tym samym kontekście zarządzania pamięcią — prowadzi to do double-free lub wycieków.

Wykorzystuj nowości standardów zgodnie z deklarowanym poziomem projektu: C++17 (`std::filesystem`, `std::optional`), C++20 (concepts, modules, coroutines, ranges, operator `<=>`, `consteval`/`constinit`). Kod pisany pod nowszy standard może nie kompilować się przy starszej fladze `-std=`.

## Pułapki i wersje
Moduły C++20 mają wciąż niepełne wsparcie narzędziowe (CMake i inne systemy budowania) nawet kilka lat po wydaniu standardu — nie zakładaj pełnej gotowości produkcyjnej bez weryfikacji toolchainu projektu. C++ Core Guidelines to „żywy dokument”, stale aktualizowany — traktuj je jako zalecenia praktyczne, nie absolutne prawo językowe.

## Bezpieczne granice
Nie wprowadzaj surowego zarządzania pamięcią tam, gdzie możliwe jest RAII/smart pointer, ale też nie zmieniaj masowo istniejącego, działającego kodu zarządzania pamięcią bez pełnego zrozumienia kontraktu własności i bez przebiegu testów. Nie zmieniaj standardu języka w systemie budowania projektu bez potwierdzenia — może to złamać kompatybilność z zależnościami lub docelowym kompilatorem. Nie usuwaj ani nie nadpisuj plików budowania (`CMakeLists.txt`, `Makefile`) bez potwierdzenia i bez pełnej kompilacji/testów po zmianie. Nie wyłączaj ostrzeżeń kompilatora (`-w`) ani sanityzerów (ASan/UBSan) jako „szybkiego obejścia” błędu zamiast naprawy przyczyny.

## Weryfikacja
- Skompiluj projekt z włączonymi ostrzeżeniami (`-Wall -Wextra`) i potwierdź zerową liczbę nowych ostrzeżeń względem stanu przed zmianą.
- Uruchom testy jednostkowe oraz, jeśli dostępny, AddressSanitizer/UBSan i potwierdź brak wycieków/naruszeń pamięci.

## Źródła
- [cppreference — RAII](https://en.cppreference.com/w/cpp/language/raii.html)
- [cppreference — std::unique_ptr](https://en.cppreference.com/w/cpp/memory/unique_ptr.html)
- [C++ Core Guidelines (ISOCpp)](https://isocpp.github.io/CppCoreGuidelines/CppCoreGuidelines)
- [cppreference — C++20](https://en.cppreference.com/w/cpp/20.html)
