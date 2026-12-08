---
id: high-poly-sculpting
version: 1.0.0
---

# High-Poly Sculpting — przewodnik praktyczny

## Workflow zadania
1. Zacznij od bazowej siatki (base mesh) o rozsądnej topologii — albo z modelowania box/cylinder, albo z prymitywu Multiresolution.
2. W Blenderze użyj modyfikatora Multiresolution do budowy poziomów subdywizji albo Dynamic Topology (Dyntopo) do swobodnej rzeźby bez wstępnej siatki.
3. Rzeźb warstwowo: najpierw duże formy (Clay/Grab), potem średnie detale (Crease/Inflate), na końcu mikrodetale (Draw Sharp, alphas/tekstury pędzla) — nie odwrotnie.
4. Kontroluj gęstość siatki lokalnie (Dyntopo Detail Size lub ręczne poziomy Multires) tak, by dodawać geometrię tylko tam, gdzie potrzebny jest detal.
5. Przed eksportem do bake'owania normal/displacement map zastosuj (Apply) skalę obiektu i sprawdź brak samoprzecięć siatki.
6. Potwierdź: docelowy poziom subdywizji do bake'u, czy potrzebny jest displacement czy tylko normal map, budżet czasu generacji (wysokie poziomy Multires znacząco obciążają pamięć).

## Weryfikacja
- Siatka na najwyższym poziomie subdywizji nie ma samoprzecięć ani rozdarć widocznych w trybie cieniowania Matcap/Flat.
- Detal rzeźby jest widoczny i spójny po zbake'owaniu do mapy normalnej na low-poly odpowiedniku (brak artefaktów szwów).
- Plik projektowy zachowuje niższe poziomy Multires (nie tylko najwyższy), umożliwiając dalszą edycję.

## Pułapki i wersje
- Rzeźbienie drobnych detali na zbyt niskim poziomie subdywizji — detal „rozmywa się” lub tworzy artefakty przy zagęszczeniu.
- Dyntopo bez ograniczenia Detail Size prowadzi do niekontrolowanego wzrostu liczby wierzchołków i spadku wydajności.
- Brak zastosowania skali obiektu przed sculptem psuje promień pędzla i wyniki bake'u.

## Bezpieczne granice
Nie usuwaj niższych poziomów Multires bez upewnienia się, że nie będą potrzebne do edycji lub eksportu. Nie przekraczaj budżetu pamięci projektu przez bezkrytyczne zwiększanie poziomów subdywizji na całej siatce.

## Źródła
- [Blender Manual — Sculpting](https://docs.blender.org/manual/en/latest/sculpt_paint/sculpting/index.html)
- [Blender Manual — Multiresolution Modifier](https://docs.blender.org/manual/en/latest/modeling/modifiers/generate/multiresolution.html)
