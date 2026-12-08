---
id: rigging
version: 1.0.0
---

# Rigging — przewodnik praktyczny

## Workflow zadania
1. Zbuduj szkielet (Armature) odzwierciedlający rzeczywiste stawy modelu — liczba kości powinna wynikać z potrzeb animacji, nie z maksymalizacji detalu.
2. Ustal hierarchię kości (parent-child) zgodną z łańcuchem kinematycznym (np. ramię → przedramię → dłoń) i nazwij kości czytelnie i konsekwentnie (L/R prefixy).
3. Powiąż siatkę ze szkieletem przez Armature Deform Parenting, generując puste grupy wierzchołków dla każdej kości deformującej.
4. Pomaluj wagi (Weight Paint) ręcznie w strefach krytycznych (stawy, zgięcia), korygując automatyczne przypisanie wag (Automatic Weights jako punkt startowy, nie wynik końcowy).
5. Dodaj ograniczenia (Constraints: IK, Copy Rotation) tam, gdzie upraszcza to animację (np. IK na nogach/rękach), zachowując możliwość przełączenia FK/IK.
6. Potwierdź: docelowy silnik animacji (wymagania dot. liczby wpływów kości na wierzchołek, zwykle 4 w real-time), czy rig ma wspierać facial rigging/blend shapes.

## Weryfikacja
- Test zgięcia każdego stawu w pełnym zakresie ruchu nie powoduje przebić siatki ani „candy wrapper” na skręceniach.
- Liczba wpływów kości na wierzchołek nie przekracza limitu silnika docelowego (sprawdzone eksportem testowym).
- Hierarchia kości i ich nazwy są spójne z konwencją projektu (łatwe do retargetowania animacji).

## Pułapki i wersje
- Poleganie wyłącznie na Automatic Weights bez ręcznej korekty — typowe artefakty przy pachach, biodrach i nadgarstkach.
- Zbyt duża liczba kości kontrolnych bez realnej potrzeby animacyjnej komplikuje rig i zwiększa koszt eksportu.
- Brak ograniczenia wpływów wag (Limit Total) prowadzi do przekroczenia limitu silnika real-time.

## Bezpieczne granice
Nie zmieniaj topologii siatki po rozpoczęciu malowania wag bez ponownego przeniesienia wag. Nie eksportuj rigu bez testu deformacji w pełnym zakresie ruchu docelowej animacji.

## Źródła
- [Blender Manual — Armatures Introduction](https://docs.blender.org/manual/en/latest/animation/armatures/introduction.html)
- [Blender Manual — Armature Deform Parenting](https://docs.blender.org/manual/en/latest/animation/armatures/skinning/parenting.html)
