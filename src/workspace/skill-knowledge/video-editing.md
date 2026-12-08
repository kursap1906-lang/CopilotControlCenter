---
id: video-editing
version: 1.0.0
---

# Video Editing — przewodnik praktyczny

## Workflow zadania
1. Zaimportuj materiał źródłowy do osobnej puli mediów (Media Pool) i przejrzyj/oznacz najlepsze ujęcia przed montażem na osi czasu.
2. Twórz sekwencję z ustawieniami zgodnymi z materiałem źródłowym (rozdzielczość, fps) lub świadomie dopasowanymi do docelowej platformy dystrybucji.
3. Montuj w kolejności: zgrubny montaż (rough cut) ustalający strukturę i tempo, potem precyzyjne cięcia na poziomie klatki, na końcu korekcja kolorów i dźwięku.
4. Stosuj korekcję kolorów warstwowo (Primary wheels dla ekspozycji/balansu bieli, potem Secondary dla konkretnych obszarów) w module Color, nie w jednym kroku.
5. Zgraj ścieżki audio (dialog, muzyka, efekty) na osobnych torach z kontrolą poziomów (miernik LUFS) w module Fairlight/audio przed eksportem.
6. Potwierdź: docelowy format dostawy (kodek, rozdzielczość, fps, kontener), wymagania platformy (np. limit bitrate, format napisów).

## Weryfikacja
- Cięcia na osi czasu nie zostawiają luk ani nakładających się klipów audio/wideo (sprawdzone przeglądem całej sekwencji).
- Korekcja kolorów zachowuje spójny balans bieli i ekspozycję między ujęciami z różnych kamer/warunków (test porównawczy klatka po klatce).
- Poziom głośności finalnego miksu mieści się w standardzie docelowej platformy (zmierzony LUFS, nie tylko peak).

## Pułapki i wersje
- Montaż bez ujednolicenia fps źródeł i sekwencji — powoduje przeskoki klatek lub nienaturalne spowolnienia.
- Korekcja koloru wykonana przed finalnym cięciem — zmiana długości ujęcia wymusza powtórną pracę nad gradingiem.
- Eksport bez sprawdzenia wymagań kodeka docelowej platformy skutkuje odrzuceniem lub rekompresją obniżającą jakość.

## Bezpieczne granice
Nie nadpisuj oryginalnych plików źródłowych operacjami render/trim — pracuj na referencjach w Media Pool. Nie finalizuj eksportu bez przeglądu całej sekwencji w pełnej rozdzielczości i z dźwiękiem.

## Źródła
- [DaVinci Resolve Reference Manual (Blackmagic Design, PDF)](https://documents.blackmagicdesign.com/UserManuals/DaVinci_Resolve_19_Reference_Manual.pdf)
- [Export video in Premiere (Adobe)](https://helpx.adobe.com/premiere/desktop/render-and-export/export-files/export-video.html)
- [Export settings reference in Premiere (Adobe)](https://helpx.adobe.com/premiere/desktop/render-and-export/export-files/overview-of-export-settings.html)
