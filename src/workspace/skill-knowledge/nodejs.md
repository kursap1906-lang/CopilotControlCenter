---
id: nodejs
version: 1.0.0
---

# Node.js — wiedza operacyjna

## Workflow zadania
Dopasuj wybór wersji do cyklu wydań: wersje „Current” (6 miesięcy) i parzyste numery główne przechodzą w „Active LTS” (łącznie ok. 30 miesięcy wsparcia) — produkcyjny kod powinien korzystać wyłącznie z wersji „Active LTS”/„Maintenance LTS”. Określaj typ modułu świadomie przez pole `"type"` w `package.json` (`"module"` = ESM, domyślne/`"commonjs"` = CJS), a pole `"exports"` kontroluje publiczne wejścia pakietu i może mapować podścieżki do różnych plików.

Identyfikuj błędy po `error.code`, nigdy po `error.message` — treść komunikatu może się zmieniać między wersjami bez ostrzeżenia, podczas gdy kod błędu jest stabilnym kontraktem API. Wszystkie typy błędów Node.js (standardowe JS errors, `DOMException`, błędy systemowe, `AssertionError`) dziedziczą po `Error`, więc sprawdzaj `error instanceof` dopiero po weryfikacji kodu.

Przy pracy z modułami ESM pamiętaj, że import attributes (np. `import json with { type: "json" }`) nie są już eksperymentalne w nowszych wersjach LTS — sprawdzaj, która minimalna wersja jest wymagana przez zależności projektu, zanim użyjesz tej składni w kodzie produkcyjnym.

## Pułapki i wersje
Nieparzyste wersje główne (np. 23, 25) są eksperymentalne i krótkotrwałe — stają się End-of-Life po ok. 6 miesiącach i nie nadają się do produkcji. Niespójność między CJS a ESM (błędne pole `"type"` w `package.json`) powoduje `ERR_REQUIRE_ESM` lub błędy składni trudne do zdiagnozowania bez znajomości konfiguracji modułów projektu.

## Bezpieczne granice
Nie instaluj pakietów globalnie (`npm install -g`) ani nie podnoś uprawnień (`sudo npm`) bez wyraźnej zgody użytkownika. Nie commituj `.env`, `node_modules` ani kluczy/tokenów — zawsze sprawdzaj zawartość `.gitignore` przed operacjami na repozytorium. Nie uruchamiaj `npm publish` ani nie zmieniaj wersji w `package.json` (semver) bez potwierdzenia. Nie wyłączaj mechanizmów integralności (ignorowanie `npm audit`, flagi `--force`/`--legacy-peer-deps`) bez świadomej decyzji użytkownika.

## Weryfikacja
- Uruchom `node --check` lub testy (`npm test`) i potwierdź brak błędów `ERR_REQUIRE_ESM`/składniowych po zmianie modułów.
- Sprawdź `node -v` oraz wpis w `package.json`/`.nvmrc`, że używana wersja należy do aktywnego LTS.

## Źródła
- [Node.js — Releases and LTS Schedule](https://nodejs.org/en/about/previous-releases)
- [Node.js Docs — Packages](https://nodejs.org/api/packages.html)
- [Node.js Docs — Errors](https://nodejs.org/api/errors.html)
- [Node.js Docs — ECMAScript Modules](https://nodejs.org/api/esm.html)
