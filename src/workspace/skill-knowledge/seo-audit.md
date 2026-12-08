---
id: seo-audit
version: 1.0.0
---
# SEO Audit — przewodnik praktyczny

## Workflow zadania
1. Zweryfikuj indeksowalność: sprawdź `robots.txt`, meta `robots`, i czy strony zwracają poprawne kody stanu HTTP (nie 404/5xx dla ważnych treści).
2. Sprawdź strukturę nagłówków (jeden `H1` na stronę, logiczna hierarchia `H2`/`H3`) i unikalność znaczników `title`/`meta description` dla każdej podstrony.
3. Zbadaj linkowanie wewnętrzne: czy kluczowe strony są osiągalne w kilku kliknięciach od strony głównej, czy nie ma „osieroconych” podstron.
4. Oceń dane strukturalne (JSON-LD) pod kątem zgodności z wytycznymi Google — niepoprawny markup może dyskwalifikować z wyników rozszerzonych.
5. Przeanalizuj Core Web Vitals (LCP, INP, CLS), ponieważ wpływają na ranking w wynikach wyszukiwania Google.
6. Sprawdź wersję mobilną (mobile-first indexing) — Google indeksuje głównie na podstawie treści widocznej dla crawlera mobilnego.

## Weryfikacja
- Test Rich Results (lub walidator danych strukturalnych) nie zgłasza błędów krytycznych dla markupu JSON-LD strony.
- `robots.txt` nie blokuje zasobów CSS/JS potrzebnych do renderowania strony — zweryfikowane narzędziem testu crawlera.
- Każda kluczowa podstrona ma unikalny `title` i `meta description` oraz poprawny `rel="canonical"`.

## Pułapki i wersje
- Blokowanie w `robots.txt` plików JS/CSS uniemożliwia Google poprawne wyrenderowanie i ocenę strony.
- Duplikacja treści bez `canonical` rozprasza sygnał rankingowy między wieloma adresami URL.
- Stosowanie przestarzałych technik (ukryty tekst, keyword stuffing) jest karane przez wytyczne jakości Google.
- Dane strukturalne niezgodne z rzeczywistą treścią strony mogą skutkować ręczną karą lub utratą rich results.

## Bezpieczne granice
Audyt SEO ogranicza się do analizy publicznie dostępnej struktury i treści strony — nie obejmuje prób manipulacji wynikami wyszukiwania technikami niezgodnymi z wytycznymi (black-hat SEO).

## Źródła
- [Google Search Central — SEO Starter Guide](https://developers.google.com/search/docs/fundamentals/seo-starter-guide)
- [Google Search Central — Understanding Core Web Vitals](https://developers.google.com/search/docs/appearance/core-web-vitals)
- [Google Search Central — General Structured Data Guidelines](https://developers.google.com/search/docs/appearance/structured-data/sd-policies)
