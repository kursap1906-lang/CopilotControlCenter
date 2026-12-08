---
id: typescript
version: 1.0.0
---

# TypeScript — wiedza operacyjna

## Workflow zadania
Włączaj `"strict": true` w `tsconfig.json` — to zbiorcza flaga aktywująca m.in. `strictNullChecks`, `noImplicitAny`, `strictFunctionTypes`, dająca najpełniejszą ochronę typową dostępną w kompilatorze. Preferuj `unknown` zamiast `any` tam, gdzie typ jest nieznany: `unknown` wymusza zawężenie typu (`typeof`, `instanceof`, type guard) przed użyciem, podczas gdy `any` całkowicie wyłącza type-checking dla danej wartości i cicho propaguje się dalej przez cały kod.

Stosuj narrowing (np. `typeof padding === "number"`) zamiast rzutowań (`as`), by kompilator realnie weryfikował logikę zamiast ślepo ufać deklaracji programisty. Wykorzystuj wbudowane utility types zamiast ręcznego duplikowania typów: `Partial<T>`, `Required<T>`, `Pick<T,K>`, `Omit<T,K>`, `Record<K,V>`, `Awaited<T>`. Od TS 5.0 dekoratory oparte są na natywnym modelu (stage 3 ECMAScript) — mają inną składnię niż starsze eksperymentalne dekoratory włączane flagą `experimentalDecorators`, więc przy migracji sprawdź, który model obowiązuje w projekcie.

## Pułapki i wersje
Pierwsze włączenie `strict` w istniejącym, dużym projekcie zwykle ujawnia mnóstwo błędów — migruj stopniowo per-plik lub per-folder (osobny `tsconfig`, `// @ts-expect-error` w uzasadnionych miejscach), nie wyłączaj globalnie napotkanych reguł. TS 5.0 zmienił model dekoratorów na natywny — kod pisany pod `experimentalDecorators` może wymagać migracji przy aktualizacji. Nowe wersje TypeScript regularnie zaostrzają inferencję typów — bump wersji bywa breaking change dla dużych projektów, zawsze sprawdzaj release notes przed aktualizacją kompilatora.

## Bezpieczne granice
Nie wyłączaj `strict`/`noImplicitAny`/`strictNullChecks` globalnie w `tsconfig.json`, by „naprawić” błędy kompilacji — zamiast tego popraw typy lokalnie. Nie zastępuj błędów typów masowym `as any`/`@ts-ignore` bez wyraźnej zgody i uzasadnienia. Nie podnoś wersji TypeScript w `package.json` na major bez sprawdzenia release notes i uruchomienia pełnej kompilacji/testów.

## Weryfikacja
- Uruchom `tsc --noEmit` i potwierdź zero błędów kompilacji po zmianie, bez nowych `@ts-ignore`.
- Uruchom istniejące testy (`npm test`) i sprawdź, że przechodzą bez regresji.

## Źródła
- [TypeScript Docs — tsconfig strict](https://www.typescriptlang.org/tsconfig/#strict)
- [TypeScript Handbook — Narrowing](https://www.typescriptlang.org/docs/handbook/2/narrowing.html)
- [TypeScript Handbook — Utility Types](https://www.typescriptlang.org/docs/handbook/utility-types.html)
- [TypeScript — Release Notes 5.0](https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html)
