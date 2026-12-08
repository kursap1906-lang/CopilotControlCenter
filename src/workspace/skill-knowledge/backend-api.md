---
id: backend-api
version: 1.0.0
---
# Backend API — przewodnik praktyczny

## Workflow zadania
1. Projektuj zasoby rzeczownikowo (`/orders/{id}`), a operacje wyrażaj metodami HTTP zgodnie z semantyką RFC 9110 (GET/POST/PUT/PATCH/DELETE).
2. Zwracaj poprawne kody stanu: 2xx sukces, 400 błędne dane, 401 brak uwierzytelnienia, 403 brak uprawnień, 404 brak zasobu, 409 konflikt, 422 błąd walidacji, 5xx błąd serwera.
3. Opisz kontrakt API w OpenAPI (YAML/JSON) przed lub równolegle z implementacją — to źródło prawdy dla klientów i testów kontraktowych.
4. Waliduj i sanityzuj każde wejście na granicy API (typ, zakres, długość) zanim trafi do logiki biznesowej lub zapytań do bazy.
5. Wersjonuj API jawnie (np. `/v1/...`), aby zmiany łamiące kompatybilność nie psuły istniejących klientów.
6. Dodaj idempotentność (`Idempotency-Key`) dla operacji tworzących, gdy klienci mogą ponawiać żądania.

## Weryfikacja
- Każdy endpoint ma schemat żądania/odpowiedzi w OpenAPI zgodny z rzeczywistym kodem — sprawdzone przez test kontraktowy.
- Nieprawidłowe dane wejściowe zwracają 400/422 ze spójnym formatem błędu, nie 500 ani surowy wyjątek.
- Endpointy listujące duże zbiory obsługują paginację (`limit`/`cursor`) i nie zwracają całej tabeli naraz.

## Pułapki i wersje
- Używanie GET do operacji ze skutkami ubocznymi łamie cache'owalność i idempotentność.
- Brak limitu rozmiaru payloadu umożliwia ataki typu DoS przez duże żądania.
- RFC 7231 zostało zastąpione przez RFC 9110 (HTTP Semantics) — nowe projekty powinny odwoływać się do aktualnej serii RFC 9110/9111/9112.
- Niespójne nazewnictwo pól (camelCase vs snake_case) między wersjami API myli klientów integrujących się z usługą.

## Bezpieczne granice
Zawsze wymuszaj uwierzytelnienie i autoryzację po stronie serwera (nigdy nie ufaj walidacji wyłącznie po stronie klienta); nie zwracaj szczegółów implementacyjnych w komunikatach błędów produkcyjnych.

## Źródła
- [OpenAPI Specification (najnowsza wersja)](https://spec.openapis.org/oas/latest.html)
- [IETF RFC 9110 — HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110)
- [OWASP Cheat Sheet Series — Input Validation](https://cheatsheetseries.owasp.org/cheatsheets/Input_Validation_Cheat_Sheet.html)
