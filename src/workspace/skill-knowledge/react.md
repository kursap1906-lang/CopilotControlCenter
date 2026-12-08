---
id: react
version: 1.0.0
---

# React — wiedza operacyjna

## Workflow zadania
Przestrzegaj formalnych Rules of React: komponenty i hooki muszą być czyste (brak efektów ubocznych podczas renderu), a hooki wywołuj wyłącznie na najwyższym poziomie funkcji komponentu/hooka — nigdy w pętlach, warunkach ani zagnieżdżonych funkcjach. Egzekwuj to narzędziowo przez oficjalny plugin `eslint-plugin-react-hooks`.

`useEffect` służy wyłącznie do synchronizacji z systemami zewnętrznymi (serwer, API przeglądarki) — nie używaj go do obliczania danych pochodnych w renderze ani do obsługi zdarzeń użytkownika (do tego służą event handlery). Każdy efekt z subskrypcją lub połączeniem musi zwracać funkcję czyszczącą. W trybie deweloperskim (Strict Mode) efekty uruchamiają się dwukrotnie celowo — to pomaga wykryć brakujący cleanup, nie jest błędem do „naprawienia”.

Preferuj `useReducer` dla złożonej logiki stanu zamiast wielu powiązanych `useState`. Stosuj kompozycję komponentów zamiast głębokiego props-drillingu, a Context — dla danych współdzielonych przez wiele poziomów drzewa. W architekturze z React Server Components łącz je świadomie z Client Components: kod wymagający stanu lub event handlerów po stronie klienta wymaga dyrektywy `"use client"`.

## Pułapki i wersje
Niskopoziomowe API do budowy bundlera/frameworka obsługującego RSC nie stosują się do semver i mogą się zmieniać między wersjami minor — przy budowie własnej infrastruktury RSC przypinaj konkretną wersję React. Częste błędy: warunkowe wywołania hooków, traktowanie `useEffect` jako zamiennika event handlera, brak lub błędna tablica zależności efektu.

## Bezpieczne granice
Nie wyłączaj automatycznie Strict Mode, by „naprawić” podwójne wywołania efektów — to maskuje realne błędy w cleanupie. Nie ingeruj w konfigurację bundlera obsługującego RSC bez przypięcia konkretnej wersji React, zgodnie z ostrzeżeniem dokumentacji o niestabilności niskopoziomowego API.

## Weryfikacja
- Uruchom aplikację w trybie deweloperskim (Strict Mode) i sprawdź w konsoli brak ostrzeżeń o brakującym cleanupie efektu.
- Uruchom `eslint` z `eslint-plugin-react-hooks` i potwierdź brak naruszeń Rules of Hooks.

## Źródła
- [React Docs — React Reference Overview](https://react.dev/reference/react)
- [React Docs — Built-in Hooks](https://react.dev/reference/react/hooks)
- [React Docs — Synchronizing with Effects](https://react.dev/learn/synchronizing-with-effects)
- [React Docs — Server Components](https://react.dev/reference/rsc/server-components)
