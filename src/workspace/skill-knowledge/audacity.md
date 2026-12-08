---
id: audacity
version: 1.0.0
---

# Audacity — wiedza operacyjna

## Workflow zadania
Scripting przez mod-script-pipe nie jest włączony domyślnie — włącz go ręcznie: Preferences > Modules > zmień „mod-script-pipe” z „New” na „Enabled” > zrestartuj Audacity > zweryfikuj status „Enabled”. Wymagany jest Python ≥3.6 po stronie klienta; komendy wysyłasz przez `do_command("NazwaKomendy: parametry")`. Komendy scriptingu to te same komendy co w Makrach i menu — scripting dodatkowo pozwala na logikę warunkową i obliczenia (np. decyzje na podstawie liczby lub typu ścieżek), czego same Makra nie potrafią.

Do prostego batch processingu bez logiki warunkowej używaj Makr (Tools Menu > Macros) — sekwencji predefiniowanych kroków (efekty wbudowane, LADSPA, LV2, VST, Audio Unit, Nyquist) stosowanej do plików lub zaznaczenia. Dokumentacja zaleca nieprzetwarzanie więcej niż ok. 500 plików jednocześnie w jednej makrze. Eksport z Makr trafia domyślnie do folderu `macro-output` (lokalizacja zależna od systemu), chyba że ustawisz inny folder w Directories Preferences. Do pisania własnych efektów użyj Nyquist — wbudowanego języka LISP-podobnego (wspiera też składnię SAL), testowalnego bezpośrednio w Nyquist Prompt na zaznaczeniu.

## Pułapki i wersje
Oficjalna dokumentacja wprost ostrzega: włączenie mod-script-pipe **osłabia bezpieczeństwo komputera** — dowolny proces mogący pisać do pipe'a może sterować Audacity i przez niego czytać/zapisywać pliki oraz wykonywać kod na maszynie. Dokumentacja jednoznacznie zakazuje: „Scripting is NOT SUITABLE for providing a service on a web server” — Audacity nie waliduje ani nie sanityzuje poleceń przychodzących przez pipe. mod-script-pipe jest oznaczony jako moduł eksperymentalny, a dostępność komend może się zmieniać między wersjami Audacity.

## Bezpieczne granice
Nigdy nie uruchamiaj mod-script-pipe na maszynie dostępnej z sieci publicznej ani jako usługi serwerowej — jest to wprost zabronione w dokumentacji. Nie nadpisuj oryginalnych plików audio źródłowych komendą eksportu — zawsze eksportuj pod nową nazwą lub do osobnego katalogu, zachowując plik wejściowy nietknięty. Przy batch-processingu makrem nie przekraczaj zalecanego limitu ok. 500 plików na raz i zawsze testuj makro najpierw na kopii lub pojedynczym pliku, zanim uruchomisz je na całym zbiorze danych.

## Weryfikacja
- Po uruchomieniu makra/skryptu sprawdź w folderze `macro-output`, że powstały nowe pliki, a oryginały źródłowe pozostały niezmienione.
- Odsłuchaj fragment wyeksportowanego pliku i porównaj długość/parametry (częstotliwość próbkowania) z oczekiwanymi.

## Źródła
- [Audacity Manual — Scripting](https://manual.audacityteam.org/man/scripting.html)
- [Audacity Manual — Macros](https://manual.audacityteam.org/man/macros.html)
- [Audacity Manual — Scripting Reference](https://manual.audacityteam.org/man/scripting_reference.html)
- [Audacity Manual — Modules Preferences](https://manual.audacityteam.org/man/modules_preferences.html)
