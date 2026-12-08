---
id: illustration
version: 1.0.0
---

# Illustration — przewodnik praktyczny

## Workflow zadania
1. Zbuduj kompozycję od szkicu konturowego (thumbnail) ustalającego układ kadru i hierarchię wizualną, zanim przejdziesz do finalnych ścieżek wektorowych.
2. Twórz formy jako ścieżki (paths) złożone z punktów kotwiczących — korzystaj z narzędzia Pen/Curvature do precyzyjnych krzywych Béziera zamiast odręcznego rysowania do finalnej pracy.
3. Organizuj ilustrację w warstwy/grupy logiczne (tło, postać, detale, efekty), by umożliwić niezależną edycję bez ryzyka przesunięcia innych elementów.
4. Stosuj spójną paletę kolorów i grubości konturu w całej ilustracji — zdefiniuj style (Graphic Styles) dla powtarzalnych elementów.
5. Sprawdź skalowalność: ścieżki wektorowe powinny pozostać czyste przy powiększeniu (brak rastrowych elementów wplecionych bez potrzeby).
6. Potwierdź: docelowy format eksportu (SVG dla web, PDF/EPS dla druku, PNG rastrowy dla konkretnej rozdzielczości), przestrzeń kolorów (RGB dla ekranu, CMYK dla druku).

## Weryfikacja
- Ścieżki nie mają zbędnych, nadmiarowych punktów kotwiczących (sprawdzone narzędziem uproszczenia ścieżki).
- Kompozycja zachowuje czytelność i proporcje po przeskalowaniu do najmniejszego i największego docelowego rozmiaru.
- Warstwy są nazwane i zorganizowane logicznie, umożliwiając edycję pojedynczego elementu bez naruszania innych.

## Pułapki i wersje
- Mieszanie elementów rastrowych i wektorowych bez wyraźnego oznaczenia — przy skalowaniu ujawniają się piksele.
- Niespójna przestrzeń kolorów przy eksporcie do druku (RGB zamiast CMYK) powoduje przekłamania barw.
- Zbyt duża liczba punktów kotwiczących na prostych kształtach zwiększa rozmiar pliku i utrudnia edycję.

## Bezpieczne granice
Nie spłaszczaj (flatten) warstw w pliku źródłowym — rób to wyłącznie w kopii eksportowej. Nie zmieniaj przestrzeni kolorów dokumentu bez potwierdzenia przeznaczenia (ekran vs. druk).

## Źródła
- [Adobe Illustrator — Paths and Shapes](https://helpx.adobe.com/illustrator/desktop/draw-shapes-and-paths/learn-drawing-basics/paths-and-shapes-in-illustrator.html)
- [Adobe Illustrator User Guide](https://helpx.adobe.com/illustrator/user-guide.html)
