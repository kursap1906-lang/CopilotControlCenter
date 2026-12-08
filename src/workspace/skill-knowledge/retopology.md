---
id: retopology
version: 1.0.0
---

# Retopology — przewodnik praktyczny

## Workflow zadania
1. Zaimportuj/odnieś się do wysokopolowej siatki (sculpt lub skan) jako referencję, nie jako finalny model do edycji.
2. Twórz nową, czystą siatkę ręcznie w Edit Mode, korzystając z narzędzia Poly Build oraz snapowania (Snap to Face/Surface) do powierzchni referencyjnej.
3. Prowadź edge flow zgodnie z liniami deformacji (stawy, mięśnie, zagięcia mechaniczne) — pętle krawędzi powinny podążać za kierunkiem ruchu, nie za przypadkową siatką źródłową.
4. Zastosuj modyfikator Shrinkwrap na nowej siatce, by trzymała się powierzchni wysokopolowej podczas edycji, a nie odrywała się od niej.
5. Utrzymuj przewagę quadów nad trójkątami/n-gonami w obszarach podlegających deformacji (postacie, mechanizmy z ruchomymi częściami).
6. Potwierdź: docelowy budżet poligonów nowej siatki, czy model będzie riggowany (wymaga lepszego edge flow) czy tylko statyczny (możliwe luźniejsze podejście).

## Weryfikacja
- Nowa siatka nie zawiera luk ani nakładających się wierzchołków (sprawdzone Merge by Distance i Select Non-Manifold).
- Edge flow w strefach zgięć (łokcie, kolana, zawiasy) tworzy pętle krawędzi równoległe do osi ruchu — widoczne przy teście deformacji testowym bone'em.
- Liczba poligonów mieści się w budżecie docelowym, zachowując sylwetkę zbliżoną do siatki źródłowej.

## Pułapki i wersje
- Automatyczny remesh (Voxel Remesh/Quadriflow) bez ręcznej korekty daje topologię złą do animacji mimo ładnego wyglądu statycznego.
- Shrinkwrap bez wcześniejszego wygładzenia siatki źródłowej może powodować drgania/artefakty powierzchni (shading errors).
- Zbyt gęsta siatka w obszarach płaskich — niepotrzebnie zwiększa koszt bez poprawy jakości.

## Bezpieczne granice
Nie nadpisuj oryginalnej siatki wysokopolowej — retopologia działa zawsze na nowym obiekcie. Nie finalizuj topologii bez testu deformacji, jeśli model trafi do riggingu.

## Źródła
- [Blender Manual — Retopology](https://docs.blender.org/manual/en/latest/modeling/meshes/editing/retopology.html)
- [Blender Manual — Shrinkwrap Modifier](https://docs.blender.org/manual/en/latest/modeling/modifiers/deform/shrinkwrap.html)
