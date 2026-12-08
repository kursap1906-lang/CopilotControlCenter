---
id: web-platform
version: 1.0.0
---

# Web Platform (HTML/CSS/Web APIs) — wiedza operacyjna

## Workflow zadania
Używaj właściwego elementu HTML do danego celu (np. `<button>` zamiast `<div>` z obsługą kliknięcia w JS) — daje to darmową stylistykę i dostępność klawiaturową (Tab/Enter/Space) bez dodatkowego kodu obsługującego fokus. Zachowuj poprawną hierarchię nagłówków: jeden `<h1>` na stronę, bez pomijania poziomów (h1→h2→h3) — nagłówki służą strukturze dokumentu i nawigacji czytników ekranu, nie rozmiarowi tekstu, który kontroluje się CSS `font-size`.

Dodawaj atrybuty ARIA (role, stany, właściwości) tylko wtedy, gdy natywny element HTML nie wystarcza — ARIA modyfikuje wyłącznie accessibility tree, nigdy DOM, i nie powinna sprzeczać z natywną semantyką elementu. Do responsywności stosuj media queries (`@media`) z cechami takimi jak `width`, `orientation`, `hover`, `prefers-color-scheme`, pamiętając, że typ medium jest opcjonalny i domyślnie przyjmuje wartość `all`.

Przy pracy z Fetch API pamiętaj, że domyślna metoda to `GET`; dla `POST`/`PUT` ustaw `method` i `body` (string, `FormData`, `Blob`, `ReadableStream`). Kluczowe zachowanie: `fetch()` sam w sobie nie odrzuca Promise dla błędów HTTP (4xx/5xx) — zawsze sprawdzaj ręcznie `response.ok` przed przetwarzaniem odpowiedzi jako sukces, w przeciwnym razie błąd serwera zostanie po cichu zignorowany.

## Pułapki i wersje
Tryb `mode: "no-cors"` w Fetch ogranicza dozwolone metody do `GET/POST/HEAD` i blokuje odczyt treści odpowiedzi. Wielokrotne `<h1>` na stronie jest dozwolone przez specyfikację, ale niezalecane jako best practice dostępności i SEO.

## Bezpieczne granice
Nie zastępuj semantycznych elementów (`<button>`, `<nav>`, `<header>`) generycznymi `<div>` dla „uproszczenia” bez zachowania dostępności (role ARIA, focus, obsługa klawiatury). Nie dodawaj atrybutów ARIA sprzecznych z natywną semantyką elementu. Nie wysyłaj żądań `fetch` do zewnętrznych lub produkcyjnych API (zwłaszcza operacji zapisu/kasujących) bez wyraźnej zgody użytkownika.

## Weryfikacja
- Uruchom audyt dostępności (np. Lighthouse/axe) i potwierdź brak nowych błędów ARIA/kontrastu.
- Sprawdź w DevTools Network, że `response.ok` jest weryfikowane przed przetworzeniem odpowiedzi `fetch`.

## Źródła
- [MDN — HTML: A Good Basis for Accessibility](https://developer.mozilla.org/en-US/docs/Learn_web_development/Core/Accessibility/HTML)
- [MDN — ARIA Techniques](https://developer.mozilla.org/en-US/docs/Web/Accessibility/ARIA/Guides/Techniques)
- [MDN — Using Media Queries](https://developer.mozilla.org/en-US/docs/Web/CSS/Guides/Media_queries/Using)
- [MDN — Using the Fetch API](https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API/Using_Fetch)
