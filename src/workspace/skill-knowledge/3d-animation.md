---
id: 3d-animation
version: 1.0.0
---

# 3D Animation — przewodnik praktyczny

## Workflow zadania
1. Zaplanuj pozy kluczowe (key poses: contact, passing, extreme) przed dodaniem klatek pośrednich — blokowanie (blocking) najpierw, finezja później.
2. Ustawiaj klatki kluczowe w Dope Sheet/Action Editor, trzymając osobne akcje (Actions) dla osobnych cykli ruchu (idle, walk, attack).
3. Koryguj krzywe interpolacji w Graph Editorze (F-Curves) — unikaj domyślnej liniowej interpolacji dla ruchu organicznego, stosuj ease in/out tam, gdzie fizycznie uzasadnione.
4. Zastosuj zasady animacji (timing, ciężar, follow-through/overlapping action) poprzez przesunięcie klatek kluczowych elementów podrzędnych (np. włosy/ubranie) względem korpusu.
5. Złóż sekwencje w NLA Editorze (Non-Linear Animation), jeśli animacja ma się składać z wielu powtarzalnych akcji (np. loopowany chód + jednorazowy atak).
6. Potwierdź: docelową liczbę klatek na sekundę silnika, czy animacja ma być loopowalna (pierwsza i ostatnia klatka identyczne w pozie i prędkości), format eksportu (FBX/glTF z akcjami).

## Weryfikacja
- Cykl animacji loopuje się bez widocznego „zacięcia” na połączeniu ostatniej i pierwszej klatki (test odtworzenia w pętli).
- Krzywe F-Curve nie mają niezamierzonych skoków/przeregulowań (sprawdzone w Graph Editorze, tryb Normalized).
- Timing kluczowych pozycji odpowiada założonemu tempu akcji (np. szybki atak = mniej klatek pośrednich niż powolny chód).

## Pułapki i wersje
- Animowanie wyłącznie w interpolacji liniowej — ruch wygląda mechanicznie, brakuje ciężaru i naturalnego przyspieszenia/hamowania.
- Brak testu loopa przed finalizacją — ujawnia się dopiero w silniku gry jako widoczne „szarpnięcie”.
- Zbyt duża liczba nakładających się Akcji w NLA bez wyciszenia (mute) nieużywanych ścieżek powoduje konflikty animacji.

## Bezpieczne granice
Nie nadpisuj referencyjnych Akcji używanych przez inne obiekty bez duplikacji (Action Users). Nie eksportuj animacji bez wcześniejszego sprawdzenia loopa i liczby klatek zgodnej z wymaganiami silnika.

## Źródła
- [Blender Manual — Editing Keyframes](https://docs.blender.org/manual/en/latest/animation/keyframes/editing.html)
- [Blender Manual — Graph Editor](https://docs.blender.org/manual/en/latest/editors/graph_editor/index.html)
- [Blender Manual — Non-Linear Animation (NLA)](https://docs.blender.org/manual/en/latest/editors/nla/index.html)
