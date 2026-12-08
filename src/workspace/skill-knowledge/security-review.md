---
id: security-review
version: 1.0.0
---
# Security Review — przewodnik praktyczny (wyłącznie obronny)

## Workflow zadania
1. Przeglądaj kod pod kątem kategorii OWASP Top 10 (m.in. Broken Access Control, Cryptographic Failures, Injection, Insecure Design) jako listy kontrolnej, nie instrukcji ataku.
2. Weryfikuj, czy każde wejście zewnętrzne jest walidowane po stronie serwera z użyciem list dozwolonych wartości (allowlist), nie tylko odrzucania znanych złych wzorców.
3. Sprawdź, czy zapytania do bazy danych używają parametryzacji/przygotowanych zapytań zamiast konkatenacji ciągów znaków.
4. Oceń uwierzytelnianie i sesje: haszowanie haseł silnym algorytmem (bcrypt/argon2), bezpieczne cookie (`HttpOnly`, `Secure`, `SameSite`), wygasanie sesji.
5. Zweryfikuj kontrolę dostępu na poziomie każdego żądania — autoryzację po stronie serwera dla każdego zasobu, nie tylko w UI.
6. Opisz znalezione ryzyko wg wpływu i prawdopodobieństwa, z konkretną remediacją (np. „dodaj parametryzację zapytania w X”).

## Weryfikacja
- Przegląd kodu potwierdza, że wszystkie zapytania SQL używają parametryzacji, a nie konkatenacji łańcuchów z danymi wejściowymi.
- Repozytorium i logi nie zawierają sekretów (kluczy API, haseł) — zweryfikowane wyszukaniem wzorców i przeglądem konfiguracji.
- Każdy wrażliwy endpoint wymusza autoryzację po stronie serwera, niezależną od stanu interfejsu klienta.

## Pułapki i wersje
- Poleganie wyłącznie na walidacji front-endowej bez powtórzenia jej po stronie serwera.
- Używanie przestarzałych funkcji kryptograficznych (MD5/SHA1 do haseł) zamiast dedykowanych funkcji haszujących z solą i kosztem obliczeniowym.
- Brak rotacji i unieważniania tokenów/sesji po zmianie hasła lub wykryciu incydentu.
- Traktowanie skanu automatycznego jako kompletnego przeglądu — automatyczne narzędzia nie wykrywają błędów logiki biznesowej/autoryzacji.

## Bezpieczne granice
Ten przegląd ma charakter wyłącznie defensywny: identyfikuje ryzyka i proponuje bezpieczne łatki/mitigacje. Nie twórz, nie opisuj kroków wykonania ani nie dostarczaj payloadów/eksploitów — ogranicz się do wskazania podatnego miejsca w kodzie i rekomendowanej poprawki.

## Źródła
- [OWASP Top 10:2021](https://owasp.org/Top10/)
- [OWASP Cheat Sheet Series — Input Validation](https://cheatsheetseries.owasp.org/cheatsheets/Input_Validation_Cheat_Sheet.html)
- [OWASP Cheat Sheet Series — Authentication](https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html)
