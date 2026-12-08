---
id: pbr-texturing
version: 1.0.0
---

# PBR Texturing — przewodnik praktyczny

## Workflow zadania
1. Pracuj w modelu metallic-roughness (zgodnym z glTF 2.0) lub specular-glossiness, w zależności od wymagań silnika docelowego — nie mieszaj konwencji w jednym projekcie.
2. Twórz komplet map: Base Color (albedo, bez zapieczonego oświetlenia), Metallic, Roughness, Normal, opcjonalnie Ambient Occlusion i Emissive.
3. Ustal poprawne przestrzenie kolorów: Base Color i Emissive w sRGB, Metallic/Roughness/Normal/AO w przestrzeni liniowej (non-color data).
4. Dla metali ustaw Metallic≈1 i Base Color jako kolor odbicia metalu (nie czarny); dla dielektryków Metallic≈0 i Base Color jako rzeczywisty kolor materiału.
5. Zweryfikuj wygląd materiału w co najmniej dwóch warunkach oświetleniowych (HDRI neutralne + kierunkowe), by uniknąć przekłamań przy jednym ustawieniu świateł.
6. Potwierdź: docelowy format eksportu tekstur (pakowanie kanałów, np. R=AO/G=Roughness/B=Metallic w silnikach gamingowych), rozdzielczość per typ mapy.

## Weryfikacja
- Wartości Roughness/Metallic mieszczą się w logicznym zakresie 0–1 bez „płaskich” wartości skrajnych tam, gdzie materiał ma mieć zróżnicowanie.
- Normal mapa nie powoduje widocznych szwów na granicach wysp UV (test w widoku renderowanym pod różnym kątem światła).
- Materiał zachowuje spójny wygląd po przeniesieniu między silnikiem podglądu a docelowym (brak przesunięcia kolorów z powodu złej przestrzeni barw).

## Pułapki i wersje
- Zapiekanie cieni/AO bezpośrednio w Base Color — psuje reakcję materiału na dynamiczne oświetlenie.
- Ustawienie tekstur danych (Roughness/Metallic/Normal) jako sRGB zamiast liniowych — systematycznie zniekształca wartości.
- Niespójne pakowanie kanałów względem oczekiwań silnika (np. inny układ R/G/B/A niż wymagany) powoduje błędny render bez komunikatu o błędzie.

## Bezpieczne granice
Nie zgaduj wartości fizycznych materiałów bez odniesienia do wzorców (np. tabel referencyjnych albedo dla metali/dielektryków). Nie eksportuj materiału bez podania używanego modelu PBR w dokumentacji assetu.

## Źródła
- [glTF 2.0 Specification — Material Metallic-Roughness (KhronosGroup)](https://github.com/KhronosGroup/glTF/blob/main/specification/2.0/Specification.adoc)
- [glTF Tutorials — Physically Based Rendering](https://github.com/KhronosGroup/glTF-Tutorials/blob/main/PBR/README.md)
