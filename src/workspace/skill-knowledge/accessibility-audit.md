---
id: accessibility-audit
version: 1.0.0
---
# Accessibility Audit — przewodnik praktyczny

## Workflow zadania
1. Ustal docelowy poziom zgodności (zwykle WCAG 2.2 AA) oraz zakres audytu (strony, komponenty, przepływy krytyczne).
2. Przejdź stronę wyłącznie klawiaturą (Tab/Shift+Tab/Enter/Spacja/Esc) — sprawdź widoczny fokus i logiczną kolejność.
3. Zweryfikuj strukturę semantyczną: hierarchię nagłówków, landmarks (`nav`, `main`, `header`), etykiety formularzy powiązane z `label`/`aria-label`.
4. Sprawdź kontrast tekstu (min. 4.5:1 dla zwykłego, 3:1 dla dużego) względem kryterium 1.4.3.
5. Przetestuj czytnikiem ekranu (NVDA/VoiceOver) kluczowe przepływy — czy błędy i zmiany dynamiczne są ogłaszane (`aria-live`).
6. Udokumentuj każde naruszenie z odniesieniem do konkretnego kryterium sukcesu WCAG i priorytetem naprawy.

## Weryfikacja
- Wszystkie interaktywne elementy mają widoczny wskaźnik fokusu i są osiągalne w logicznej kolejności tab, zweryfikowane manualnie.
- Czytnik ekranu poprawnie ogłasza etykiety pól formularza, komunikaty błędów i zmiany stanu dynamicznego.
- Automatyczny skan (np. axe) nie zgłasza krytycznych naruszeń, a wyniki uzupełnione są testem manualnym.

## Pułapki i wersje
- WCAG 2.2 dodało nowe kryteria (np. 2.4.11 Focus Not Obscured, 2.5.8 Target Size) nieobecne w 2.1 — ustal, której wersji wymaga projekt.
- Automatyczne skanery wykrywają tylko część problemów — zawsze uzupełniaj je testem manualnym i czytnikiem ekranu.
- Nadużycie atrybutów ARIA bez potrzeby może pogorszyć dostępność zamiast ją poprawić — semantyczny HTML ma pierwszeństwo.

## Bezpieczne granice
Raportuj wyłącznie luki dostępności i proponuj remediacje zgodne ze standardem — nie modyfikuj danych produkcyjnych podczas audytu.

## Źródła
- [W3C WAI — WCAG 2.2 Quick Reference](https://www.w3.org/WAI/WCAG22/quickref/)
- [W3C WAI — Understanding WCAG 2.2](https://www.w3.org/WAI/WCAG22/Understanding/)
- [W3C WAI-ARIA Authoring Practices Guide](https://www.w3.org/WAI/ARIA/apg/)
