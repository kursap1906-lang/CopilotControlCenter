---
id: ui-implementation
version: 1.0.0
---
# UI Implementation — przewodnik praktyczny

## Workflow zadania
1. Przeanalizuj makietę i zidentyfikuj wszystkie stany komponentu (hover, focus, disabled, loading, error, empty) przed napisaniem kodu.
2. Buduj od semantycznego HTML (landmarks, poprawna hierarchia nagłówków, `button` zamiast `div onclick`) — to upraszcza stylowanie i dostępność jednocześnie.
3. Stosuj Flexbox/Grid do layoutu zamiast pozycjonowania absolutnego; projektuj mobile-first z jasno zdefiniowanymi breakpointami.
4. Trzymaj stan lokalnie w komponencie; podnoś go (lifting state up) tylko gdy jest współdzielony przez rodzeństwo.
5. Dodaj widoczny `:focus-visible`, kontrast tekstu min. 4.5:1 oraz obsługę `prefers-reduced-motion` dla animacji.
6. Zoptymalizuj rerendery (memoizacja, stabilne klucze list) i sprawdź wynik w Lighthouse/axe DevTools przed oddaniem.

## Weryfikacja
- Komponent renderuje się poprawnie przy min. dwóch szerokościach viewportu (np. 360px i 1280px) bez przycinania treści.
- Wszystkie elementy interaktywne są osiągalne wyłącznie klawiaturą (Tab/Shift+Tab/Enter) w logicznej kolejności, a fokus jest zawsze widoczny.
- Brak layout shift po załadowaniu obrazów/fontów — sprawdzone przez rezerwację miejsca (`aspect-ratio`/`width`/`height`).

## Pułapki i wersje
- Nadużywanie `!important` i głębokiego zagnieżdżania selektorów CSS utrudnia utrzymanie i debugowanie.
- Flexbox `gap` oraz nowsze funkcje CSS (`:has()`, container queries) mają różne wsparcie w przeglądarkach — zweryfikuj zgodność z docelową bazą użytkowników.
- Niewłaściwe użycie `z-index` bez zrozumienia kontekstu stackingu prowadzi do nieprzewidywalnych nakładek warstw.
- Pomijanie stanów „loading”/„empty”/„error” skutkuje pustym lub migającym interfejsem.

## Bezpieczne granice
Nie wstrzykuj nieoczyszczonego HTML (`innerHTML`/`dangerouslySetInnerHTML`) pochodzącego od użytkownika — stosuj sanityzację lub renderowanie czysto tekstowe.

## Źródła
- [MDN Web Docs — CSS Flexible Box Layout](https://developer.mozilla.org/en-US/docs/Web/CSS/CSS_flexible_box_layout)
- [MDN Web Docs — Accessibility](https://developer.mozilla.org/en-US/docs/Web/Accessibility)
- [W3C WAI-ARIA Authoring Practices Guide](https://www.w3.org/WAI/ARIA/apg/)
