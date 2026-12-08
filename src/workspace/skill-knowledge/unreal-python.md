---
id: unreal-python
version: 1.0.0
---

# Unreal Editor Python API — wiedza operacyjna

## Workflow zadania
Python w Unreal Editor wymaga ręcznego włączenia pluginu Python Editor Script Plugin per-projekt (Edit > Plugins > sekcja Scripting > zaznaczenie „Enabled” > restart edytora); dodatkowo włącz Editor Scripting Utilities, by uzyskać uproszczone API (`EditorAssetLibrary`, `EditorLevelLibrary`). Python działa **wyłącznie w Unreal Editor** — nie jest dostępny w uruchomionej grze (Play In Editor, Standalone, build spakowany), więc nie nadaje się jako język gameplay.

Dziel zadania świadomie: Blueprint działa też w runtime gry, Python — tylko w edytorze; Python jest właściwym wyborem do pipeline'u i automatyzacji masowej (np. generowanie LOD-ów, batch-operacje na assetach), Blueprint — do logiki gry. Klasa `unreal.EditorAssetLibrary` daje operacje na Content Browser: `find_asset_data`, `load_asset`, `save_loaded_asset`, `duplicate_asset`, `delete_asset`, `rename_asset`, `checkout_asset` (do source control), `consolidate_assets`. Dokumentacja wprost ostrzega, że wszystkie te operacje mogą być wolne, edytor nie powinien być w trybie Play In Editor, i nie działają na assetach typu level.

## Pułapki i wersje
Dokumentacja API jest wersjonowana parametrem URL `?application_version=X.Y` (4.27, 5.0–5.8+) — klasy i metody różnią się między Unreal 4 i 5, część starszych klas jest oznaczana jako deprecated. Zawsze sprawdzaj dokumentację dla konkretnej wersji silnika używanej w projekcie. Plugin Scripting trzeba włączać osobno dla każdego projektu — nie jest ustawieniem globalnym silnika.

## Bezpieczne granice
`delete_asset` i `consolidate_assets` (podmiana referencji i usunięcie assetów) to operacje destrukcyjne na Content Browser — nie wykonuj ich bez wyraźnego potwierdzenia, zwłaszcza że `consolidate_assets` tworzy redirectory, ale oryginalne assety znikają z projektu. Nie zapisuj/nadpisuj assetów (`save_loaded_asset`) bez potwierdzenia zmian lub bez pracy w gałęzi/kopii pod kontrolą wersji — obecność metod jak `checkout_asset` wskazuje, że pipeline Unreal zakłada integrację z VCS. Unikaj działania w trybie Play In Editor — dokumentacja wprost zaznacza, że część operacji wtedy nie powinna być uruchamiana.

## Weryfikacja
- Po operacji na `EditorAssetLibrary` sprawdź w Content Browser, że liczba/nazwy assetów odpowiadają oczekiwanej zmianie.
- Sprawdź Output Log pod kątem braku wyjątków Python oraz potwierdź, że edytor nie był w trybie Play In Editor.

## Źródła
- [Unreal Engine Docs — Scripting the Editor Using Python](https://dev.epicgames.com/documentation/en-us/unreal-engine/scripting-the-unreal-editor-using-python)
- [Unreal Engine Python API Reference (5.5)](https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api/?application_version=5.5)
- [Unreal Engine Python API — EditorAssetLibrary (5.4)](https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api/class/EditorAssetLibrary?application_version=5.4)
