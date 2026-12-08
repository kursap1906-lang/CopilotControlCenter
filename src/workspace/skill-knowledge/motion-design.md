---
id: motion-design
version: 1.0.0
---

# Motion Design — przewodnik praktyczny

## Workflow zadania
1. Zaplanuj storyboard/animatic z kluczowymi momentami czasowymi przed otwarciem After Effects — ustal długość kompozycji i tempo cięć.
2. Twórz kompozycję (Composition) z właściwą rozdzielczością i klatkażem docelowym (np. 1920x1080@30fps) ustawioną od początku, nie zmienianą później.
3. Organizuj elementy jako osobne warstwy/prekompozycje (precompose) dla logicznych grup (tekst, tło, ikony), umożliwiając niezależną animację każdej grupy.
4. Animuj przez klatki kluczowe na właściwościach (Position, Scale, Opacity, Rotation) i koryguj tempo w Graph Editorze (easing) — unikaj liniowego ruchu dla efektów „ludzkich”.
5. Stosuj maski i tryby mieszania (blending modes) do kompozytowania warstw zamiast duplikowania i przycinania materiału ręcznie.
6. Potwierdź: docelowy format eksportu (kodek, rozdzielczość, czy wymagana przezroczystość/alfa), długość finalna zgodna z briefem.

## Weryfikacja
- Animacja zachowuje płynność (brak „szarpania”) po zastosowaniu easingu — widoczne w podglądzie odtwarzanym w czasie rzeczywistym.
- Prekompozycje nie mają niezamierzonych przesunięć czasowych względem kompozycji głównej (sprawdzone przy przewijaniu osi czasu).
- Eksport finalny odpowiada ustalonym parametrom (rozdzielczość, fps, kodek, obecność kanału alfa jeśli wymagany).

## Pułapki i wersje
- Zmiana rozdzielczości/fps kompozycji w trakcie pracy — wymusza przeliczenie wszystkich klatek kluczowych i proporcji.
- Domyślna liniowa interpolacja klatek kluczowych bez korekty w Graph Editorze — ruch wygląda mechanicznie, bez „ease in/out”.
- Nadmierna liczba niezgrupowanych warstw utrudnia zarządzanie i zwiększa ryzyko przypadkowej edycji złej warstwy.

## Bezpieczne granice
Nie renderuj finalnego eksportu bez wcześniejszego podglądu w pełnej rozdzielczości (RAM Preview) — unika się kosztownych ponownych renderów. Nie nadpisuj oryginalnego pliku projektu (.aep) wersją roboczą przeznaczoną do testów.

## Źródła
- [Adobe After Effects — Composition Basics](https://helpx.adobe.com/after-effects/using/compositions.html)
- [Adobe After Effects Help and Tutorials](https://helpx.adobe.com/after-effects.html)
