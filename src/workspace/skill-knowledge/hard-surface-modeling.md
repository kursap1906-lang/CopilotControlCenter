---
id: hard-surface-modeling
version: 1.0.0
---

# Hard-Surface Modeling — przewodnik praktyczny

## Workflow zadania
1. Buduj formę z prostych brył bazowych (box, cylinder) i precyzyjnych operacji logicznych zamiast rzeźbienia organicznego.
2. Używaj modyfikatora Boolean (Union/Difference/Intersect) do wycinania otworów i łączenia brył — trzymaj źródłowe obiekty nieniszczące (osobne, ukryte po operacji).
3. Dodaj modyfikator Bevel na kluczowych krawędziach, by uniknąć idealnie ostrych kantów psujących odbicia światła i cieniowanie w silniku real-time.
4. Kontroluj Limit Method Bevela (Angle/Weight) tak, by fazowały się tylko zamierzone krawędzie, nie cała siatka.
5. Stosuj Mirror modifier dla elementów symetrycznych, by iterować tylko na połowie geometrii.
6. Po Boolean sprawdź i napraw geometrię (przelicz normalne, usuń zdegenerowane trójkąty) przed dodaniem Bevela — boolean zostawia często nieczystą topologię.
7. Potwierdź: kolejność modyfikatorów w stosie (Boolean przed Bevelem w większości przypadków), czy finalna siatka wymaga triangulacji przed eksportem.

## Weryfikacja
- Krawędzie przeznaczone do fazowania mają widoczny, równy bevel bez artefaktów (cieni/przebić) w widoku renderowanym.
- Po operacji Boolean siatka nie zawiera podwójnych wierzchołków ani odwróconych normalnych (sprawdzone Recalculate Normals + Merge by Distance).
- Model zachowuje symetrię w miejscach, gdzie była zamierzona (test przez Mirror lub pomiar odległości od osi).

## Pułapki i wersje
- Aplikowanie Bevela przed Boolean — fazowane krawędzie są „zjadane” przez operację logiczną i trzeba je nakładać ponownie.
- Boolean na niemanifoldowej lub nie-wypukłej geometrii źródłowej generuje artefakty trudne do naprawienia ręcznie.
- Nadmierna liczba segmentów Bevela na małych assetach niepotrzebnie zwiększa liczbę trójkątów.

## Bezpieczne granice
Nie stosuj (Apply) modyfikatorów nieodwracalnie bez zachowania kopii sceny — utrudnia to dalszą iterację. Nie mieszaj jednostek skali między obiektami źródłowymi Boolean (różne Apply Scale prowadzi do nieprzewidywalnych wyników).

## Źródła
- [Blender Manual — Bevel Modifier](https://docs.blender.org/manual/en/latest/modeling/modifiers/generate/bevel.html)
- [Blender Manual — Boolean Modifier](https://docs.blender.org/manual/en/latest/modeling/modifiers/generate/boolean.html)
- [Blender Manual — Object Modifiers](https://docs.blender.org/manual/en/latest/modeling/modifiers/index.html)
