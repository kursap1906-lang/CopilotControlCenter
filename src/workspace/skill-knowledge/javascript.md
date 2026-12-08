---
id: javascript
version: 1.0.0
---

# JavaScript — wiedza operacyjna

## Workflow zadania
Używaj `let`/`const` zamiast `var` — zasięg blokowy i temporal dead zone chronią przed przypadkowym użyciem zmiennej przed deklaracją, w odróżnieniu od funkcyjnego zasięgu i hoistingu `var`. Stosuj natywne moduły ESM (`import`/`export`) wspierane przez wszystkie nowoczesne przeglądarki bez transpilacji, ale nadal korzystaj z bundlerów (np. webpack) do optymalizacji i tree-shakingu w produkcji, zwłaszcza w większych aplikacjach z wieloma zależnościami.

Każda funkcja `async function` zwraca Promise; `await` zawiesza wykonanie do rozstrzygnięcia Promise, a błędy wewnątrz przejawiają się jako odrzucenie Promise — zawsze obsługuj je przez `try`/`catch`, nie polegaj na niejawnym propagowaniu błędów do zewnętrznego kodu. Stosuj optional chaining (`?.`) zamiast ręcznych sprawdzeń (`obj && obj.prop`), aby bezpiecznie dotykać zagnieżdżonych właściwości, pamiętając, że `?.` reaguje wyłącznie na `null`/`undefined`, a nie na inne wartości falsy (`0`, `""`, `false`) — w tych przypadkach użyj innego operatora, np. nullish coalescing (`??`).

## Pułapki i wersje
Zapis `async function(){}` rozbity na nową linię między `async` a `function` bywa źle interpretowany przez automatyczne wstawianie średników (ASI), traktujące `async` jako osobny identyfikator — pisz deklarację w jednej linii. Mieszanie CommonJS (`require`) i ESM (`import`) w tym samym projekcie wymaga poprawnej konfiguracji pola `"type"` w `package.json` — niespójność prowadzi do błędów składni lub `ERR_REQUIRE_ESM` trudnych do zdiagnozowania bez znajomości konfiguracji modułów.

## Bezpieczne granice
Nie wyłączaj reguł lintera/ESLint (np. `no-var`, `eqeqeq`) ani nie dodawaj globalnych komentarzy `// eslint-disable` bez potwierdzenia użytkownika. Nie wprowadzaj `eval()` ani `new Function()` z danymi niezaufanymi — to ryzyko wykonania dowolnego kodu. Nie publikuj kluczy API w kodzie klienckim (frontend) — sekrety trzymaj po stronie serwera lub w zmiennych środowiskowych poza repozytorium.

## Weryfikacja
- Uruchom linter (`eslint .`) i potwierdź brak nowych błędów/ostrzeżeń wprowadzonych zmianą.
- W konsoli przeglądarki/Node sprawdź, że `async`/`Promise` nie generują nieobsłużonych odrzuceń (`UnhandledPromiseRejection`).

## Źródła
- [MDN — JavaScript Modules](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules)
- [MDN — async function](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/async_function)
- [MDN — let](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let)
- [MDN — Optional Chaining (?.)](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining)
