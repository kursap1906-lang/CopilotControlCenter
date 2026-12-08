---
id: asset-pipeline
version: 1.0.0
---

# Asset Pipeline — przewodnik praktyczny

## Workflow zadania
1. Zdefiniuj jednoznaczną konwencję nazewnictwa i strukturę folderów dla assetów (surowe źródła vs. zaimportowane/przetworzone) przed rozpoczęciem produkcji.
2. W Unity korzystaj z Asset Database jako jedynego źródła prawdy o assetach — unikaj ręcznej manipulacji plikami meta poza edytorem.
3. Ustal ustawienia importu per typ assetu (modele: skala i jednostki; tekstury: kompresja i rozdzielczość max; audio: format i głośność) i zapisz je jako presety, by wymusić spójność.
4. Zautomatyzuj walidację assetów (np. skrypt sprawdzający limity poligonów, brakujące tekstury, złe jednostki) uruchamianą przed scaleniem zmian.
5. Wersjonuj assety binarne świadomie (Git LFS lub dedykowany system) — unikaj przechowywania dużych binariów bezpośrednio w standardowym repo Git bez LFS.
6. Potwierdź: docelowe platformy dystrybucji (wymagają różnych ustawień kompresji tekstur), czy pipeline wspiera automatyczny rebuild po zmianie źródła (np. re-eksport z DCC).

## Weryfikacja
- Import assetu daje identyczny wynik na różnych maszynach zespołu (te same ustawienia importu, brak rozjazdów w plikach .meta/ustawieniach presetów).
- Skrypt walidacyjny wykrywa świadomie wprowadzony błąd testowy (np. przekroczony budżet poligonów) przed scaleniem zmian.
- Duże pliki binarne są śledzone przez odpowiedni mechanizm (LFS/dedykowane repozytorium), nie rozdymając historii standardowego repo.

## Pułapki i wersje
- Ręczna, niespójna konfiguracja importu dla każdego assetu z osobna — prowadzi do rozjazdów jakości i rozmiaru między podobnymi assetami.
- Brak automatycznej walidacji ujawnia problemy (złe jednostki, brakujące mapy) dopiero na etapie integracji w silniku, co jest kosztowne.
- Commitowanie dużych binariów bez LFS znacząco spowalnia operacje repozytorium dla całego zespołu.

## Bezpieczne granice
Nie zmieniaj globalnych ustawień importu projektu bez konsultacji z zespołem — wpływa to retroaktywnie na wszystkie istniejące assety. Nie usuwaj plików źródłowych (surowych) po imporcie — pipeline musi pozwalać na re-import po zmianach.

## Źródła
- [Unity Manual — Introduction to Assets in Unity](https://docs.unity.com/en-us/engine/6000.6/manual/assets-and-media/asset-workflow)
- [Asset Management in Unreal Engine (Epic Games)](https://dev.epicgames.com/documentation/en-us/unreal-engine/asset-management-in-unreal-engine)
