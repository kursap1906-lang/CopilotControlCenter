---
id: uv-unwrapping
version: 1.0.0
---

# UV Unwrapping — przewodnik praktyczny

## Workflow zadania
1. Zaplanuj szwy (seams) wzdłuż naturalnych krawędzi modelu (ukryte spody, ostre narożniki) zanim uruchomisz Unwrap — złe szwy generują rozciągnięcia tekstury.
2. Oznacz szwy (Mark Seam) w Edit Mode, dzieląc siatkę na wyspy UV o możliwie niskim zniekształceniu (unikaj bardzo wydłużonych wysp).
3. Uruchom Unwrap (Angle Based lub Conformal) i sprawdź zniekształcenia w UV Editorze włączając nakładkę Stretch/Texel Density.
4. Rozmieść wyspy UV w przestrzeni 0–1 bez nakładania się, zostawiając margines (padding) na krawędziach, by uniknąć przeciekania tekstury przy mipmapowaniu.
5. Ujednolić texel density między wyspami, jeśli assety mają współdzielić atlas tekstur — różna gęstość ujawnia się jako niespójna ostrość.
6. Potwierdź: docelową rozdzielczość tekstury i wymagany padding w pikselach, czy model wymaga wielu UV mapy (np. osobna dla lightmapy).

## Weryfikacja
- Overlay Stretch w UV Editorze nie pokazuje czerwonych/mocno zniekształconych obszarów na widocznych partiach modelu.
- Wyspy UV nie nakładają się wzajemnie w przestrzeni 0–1 (sprawdzone Select Overlap).
- Texel density jest spójna (w granicach tolerancji projektu) między wyspami tego samego atlasu.

## Pułapki i wersje
- Szwy umieszczone na widocznych, eksponowanych krawędziach — widoczne artefakty przy teksturowaniu z filtrowaniem bilinearnym.
- Zbyt mały padding między wyspami powoduje przeciekanie kolorów sąsiednich wysp przy generowaniu mipmap.
- Niejednolita texel density prowadzi do „rozmytych” lub „przeszumionych” fragmentów tej samej powierzchni po nałożeniu tekstury.

## Bezpieczne granice
Nie twórz nadmiernej liczby małych wysp kosztem czytelności układu — utrudnia to późniejsze malowanie tekstur. Nie zmieniaj siatki bazowej (liczby wierzchołków) w trakcie unwrapowania bez ponownego sprawdzenia szwów.

## Źródła
- [Blender Manual — Seams](https://docs.blender.org/manual/en/latest/modeling/meshes/uv/unwrapping/seams.html)
- [Blender Manual — UV Editing](https://docs.blender.org/manual/en/latest/modeling/meshes/uv/unwrapping/index.html)
