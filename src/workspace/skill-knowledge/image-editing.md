---
id: image-editing
version: 1.0.0
---

# Image Editing — przewodnik praktyczny

## Workflow zadania
1. Pracuj nieniszcząco: duplikuj warstwę bazową przed jakąkolwiek destrukcyjną operacją (retusz, korekcja kolorów).
2. Używaj masek warstw zamiast kasowania pikseli — maluj czarnym, by ukryć, białym, by odsłonić, odcieniami szarości dla częściowej przezroczystości.
3. Stosuj warstwy korekcyjne (Curves, Hue/Saturation, Levels) powyżej warstwy obrazu zamiast bezpośredniej edycji pikseli, by zachować możliwość późniejszej zmiany.
4. Doprecyzuj krawędzie selekcji/maski narzędziem Select and Mask przy skomplikowanych konturach (włosy, futro, przezroczystość).
5. Grupuj powiązane warstwy (np. wszystkie elementy retuszu twarzy) w jeden folder z własną maską grupową dla spójnej kontroli.
6. Potwierdź: docelowy format wyjściowy (PNG z kanałem alfa, JPEG bez przezroczystości), rozdzielczość i DPI dla druku vs. ekranu, czy trzeba zachować warstwy w pliku źródłowym PSD.

## Weryfikacja
- Maska warstwy nie ma twardych, postrzępionych krawędzi tam, gdzie oczekiwane jest płynne przejście (sprawdzone przy powiększeniu 100%+).
- Plik źródłowy zachowuje nienaruszoną oryginalną warstwę bazową (nieedytowaną destrukcyjnie) dla możliwości cofnięcia zmian.
- Eksport finalny odpowiada założonemu formatowi i rozdzielczości (brak niezamierzonej kompresji/utraty przezroczystości).

## Pułapki i wersje
- Łączenie (flatten) warstw przed zakończeniem edycji — utrata możliwości poprawek bez cofania wielu kroków.
- Gumowanie (Eraser) zamiast maski — nieodwracalnie usuwa dane pikselowe.
- Eksport z kanałem alfa do formatu, który go nie obsługuje (np. JPEG), powoduje niezamierzone czarne/białe tło.

## Bezpieczne granice
Nie nadpisuj oryginalnego pliku źródłowego operacją eksportu — zapisuj wersję roboczą (PSD/XCF) osobno od eksportu finalnego. Nie stosuj destrukcyjnych filtrów na warstwie bazowej bez kopii zapasowej.

## Źródła
- [Adobe Photoshop — Add and Edit Layer Masks](https://helpx.adobe.com/photoshop/desktop/create-masks/layer-masks/add-layer-masks.html)
- [Adobe Photoshop User Guide](https://helpx.adobe.com/photoshop/user-guide.html)
