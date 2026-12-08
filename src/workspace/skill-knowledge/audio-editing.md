---
id: audio-editing
version: 1.0.0
---

# Audio Editing — przewodnik praktyczny

## Workflow zadania
1. Importuj materiał źródłowy jako osobne ścieżki audio, zachowując oryginalne pliki nienaruszone (pracuj na kopii projektu).
2. Oczyść nagranie: usuń szumy tła i trzaski narzędziami Noise Reduction/Click Removal przed dalszą obróbką efektową.
3. Wyrównaj poziomy głośności między ścieżkami (Normalize/Amplify) do spójnego punktu odniesienia przed miksowaniem.
4. Przytnij i rozmieść klipy na osi czasu, stosując precyzyjne cięcia w punktach zerowego przejścia fali (zero-crossing), by uniknąć trzasków na cięciach.
5. Zastosuj efekty (EQ, kompresję, reverb) w kolejności logicznej dla celu (np. redukcja szumu → EQ → kompresja → finalny limiter) i porównuj wynik z oryginałem (A/B).
6. Potwierdź: docelowy format eksportu (WAV bezstratny do dalszej produkcji, MP3/OGG skompresowany do dystrybucji), częstotliwość próbkowania i głębia bitowa zgodna z projektem docelowym.

## Weryfikacja
- Brak słyszalnych trzasków/kliknięć na punktach cięcia klipów (test odsłuchu na granicach edycji).
- Poziom głośności finalnego miksu mieści się w docelowym zakresie (sprawdzony miernikiem RMS/LUFS, nie tylko peak).
- Eksport zachowuje założoną częstotliwość próbkowania i format bez niezamierzonej konwersji obniżającej jakość.

## Pułapki i wersje
- Nadmierna redukcja szumu powoduje artefakty metaliczne/wodniste w głosie — stosuj umiarkowane ustawienia i porównuj z oryginałem.
- Cięcie klipów w dowolnym miejscu fali zamiast w zero-crossing generuje słyszalne trzaski na złączeniach.
- Normalizacja każdej ścieżki osobno bez odniesienia do całego miksu prowadzi do niespójnej głośności między elementami.

## Bezpieczne granice
Nie nadpisuj oryginalnych plików źródłowych operacjami destrukcyjnymi — eksportuj wynik do nowego pliku. Nie stosuj kompresji stratnej na materiale przeznaczonym do dalszej edycji/miksowania.

## Źródła
- [Audacity Reference Manual](https://manual.audacityteam.org/)
- [Audacity — Index of Effects, Generators and Analyzers](https://manual.audacityteam.org/man/index_of_effects_generators_and_analyzers.html)
