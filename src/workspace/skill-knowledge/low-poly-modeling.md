---
id: low-poly-modeling
version: 1.0.0
---

# Low-Poly Modeling — przewodnik praktyczny

## Workflow zadania
1. Ustal budżet trójkątów/wierzchołków dla danej kategorii assetu (prop, postać, środowisko) przed modelowaniem — docelowy silnik i platforma determinują limit.
2. Modeluj od bryły podstawowej (box/cylinder modeling), redukując liczbę cięć do minimum potrzebnego do zachowania sylwetki i czytelnych krawędzi.
3. Używaj modyfikatorów nieniszczących w Blenderze (Mirror, Decimate jako podgląd, nie finalny eksport) do iteracji nad kształtem bez trwałego zagęszczania siatki.
4. Kontroluj flow krawędzi tak, by cienie i odbicia (z normal mapą, jeśli używana) wyglądały poprawnie mimo niskiej rozdzielczości geometrii.
5. Sprawdź manifoldowość siatki (brak n-gonów powodujących artefakty, brak podwójnych wierzchołków) przed eksportem do glTF/FBX.
6. Potwierdź: docelowy format eksportu (glTF 2.0 preferowany dla real-time), limit trójkątów per LOD, czy siatka wymaga tangentów dla normal mappingu.

## Weryfikacja
- Liczba trójkątów mieści się w zadanym budżecie (sprawdzona w statystykach edytora, nie szacowana).
- Siatka nie ma zer-length edges, odwróconych normalnych ani niepołączonych wysp wierzchołków (sprawdzone Mesh Analysis/Select Non-Manifold).
- Sylwetka modelu pozostaje czytelna z typowego dystansu kamery w grze po redukcji geometrii.

## Pułapki i wersje
- Nadmierne poleganie na modyfikatorze Decimate zamiast świadomego retopologicznego modelowania — generuje nierówną gęstość i artefakty cieniowania.
- Brak zastosowania transformacji skali przed eksportem (Apply Scale) psuje jednostki w docelowym silniku.
- Zbyt duża liczba materiałów/slotów na jednym low-poly meshu zwiększa liczbę draw calls.

## Bezpieczne granice
Nie redukuj geometrii poniżej budżetu kosztem złamania topologii potrzebnej do animacji (patrz: retopology). Nie eksportuj bez sprawdzenia jednostek i orientacji osi (Z-up vs Y-up) zgodnie z wymaganiami silnika docelowego.

## Źródła
- [Blender Manual — Meshes](https://docs.blender.org/manual/en/latest/modeling/meshes/index.html)
- [glTF 2.0 Specification (KhronosGroup)](https://github.com/KhronosGroup/glTF/blob/main/specification/2.0/Specification.adoc)
