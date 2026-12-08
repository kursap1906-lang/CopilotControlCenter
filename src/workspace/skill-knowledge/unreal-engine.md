---
id: unreal-engine
version: 1.0.0
---

# Unreal Engine — wiedza operacyjna

## Workflow zadania
Dziel logikę pomiędzy C++ i Blueprint świadomie: C++ (z markupem `UCLASS`/`UPROPERTY`/`UFUNCTION`) buduj dla rdzenia systemów i wydajności, a Blueprint Visual Scripting (node-based, bez pisania kodu, z typowanymi pinami: liczby, boole, tablice, struktury) wykorzystuj do iteracji projektowej i rozszerzania klas bazowych przez projektantów gameplayu. Nie projektuj całych systemów wyłącznie w Blueprintach, jeśli wymagają wysokiej wydajności lub są rdzeniem rozgrywki.

Nanite (wirtualizowany system geometrii dla Static Mesh) pozwala renderować ogromną liczbę trójkątów z automatycznym LOD na poziomie piksela, ale ma praktyczne limity — nie włączaj go bezrefleksyjnie na każdej siatce, zwłaszcza przy złożonych materiałach lub dużej liczbie instancji. Lumen (w pełni dynamiczne globalne oświetlenie i odbicia) jest domyślnie włączony w nowych projektach UE5 wraz z generacją Mesh Distance Fields, ale **projekty migrowane z UE4 do UE5 nie włączają Lumena automatycznie** — trzeba to zrobić ręcznie w Project Settings > Rendering > Dynamic Global Illumination/Reflection Method, a zmiana wymaga restartu silnika.

## Pułapki i wersje
Zmiana globalnych ustawień renderowania (Nanite/Lumen) wpływa na cały pipeline wizualny i wydajność projektu — testuj na scenie referencyjnej przed szerokim wdrożeniem. Traktuj różnice API/ustawień między UE4 a UE5 jako istotne przy migracji projektów.

## Bezpieczne granice
Nie usuwaj ani nie nadpisuj assetów Blueprint, plików `.uasset`/`.umap` bez potwierdzenia — po zapisaniu i zamknięciu edytora brak jest prostego cofnięcia. Nie commituj dużych binarnych assetów (tekstury, mesh, mapy) bez Git LFS lub Perforce. Nie zmieniaj globalnych ustawień renderowania całego projektu bez zgody użytkownika. Nie modyfikuj plików `.uproject` ani plików silnika bez zrozumienia wpływu na kompatybilność wersji.

## Weryfikacja
- Po włączeniu/zmianie Lumen lub Nanite zbuduj podgląd (Build Lighting/Geometry) i sprawdź w Output Log brak błędów kompilacji shaderów.
- Otwórz zmieniony Blueprint w edytorze i potwierdź brak czerwonych węzłów błędów kompilacji (Compile button bez ostrzeżeń krytycznych).

## Źródła
- [Unreal Engine Docs — Blueprints Visual Scripting Overview](https://dev.epicgames.com/documentation/unreal-engine/overview-of-blueprints-visual-scripting-in-unreal-engine)
- [Unreal Engine Docs — Nanite Virtualized Geometry](https://dev.epicgames.com/documentation/unreal-engine/nanite-virtualized-geometry-in-unreal-engine)
- [Unreal Engine Docs — Lumen Global Illumination and Reflections](https://dev.epicgames.com/documentation/unreal-engine/lumen-global-illumination-and-reflections-in-unreal-engine)
