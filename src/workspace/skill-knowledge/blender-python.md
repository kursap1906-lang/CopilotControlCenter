---
id: blender-python
version: 1.0.0
---

# Blender Python API (bpy) — wiedza operacyjna

## Workflow zadania
Masz dwa sposoby modyfikacji danych w Blenderze: (a) bezpośrednią manipulację `bpy.data` (np. `bpy.data.objects["Cube"].data.vertices[0].co.x += 1.0`), która działa niezależnie od kontekstu UI i jest bezpieczniejsza dla automatyzacji; (b) wywoływanie operatorów `bpy.ops.*`, odpowiadających akcjom z interfejsu, wymagających poprawnego kontekstu (np. aktywny obiekt, tryb edycji) — preferuj (a) dla skryptów automatyzujących, chyba że operator wykonuje złożoną logikę trudną do odtworzenia ręcznie.

Operatory zwracają zbiór statusów (`{'FINISHED'}`, `{'CANCELLED'}`), nie wyjątki — przed wywołaniem sprawdzaj `bpy.ops.<nazwa>.poll()`, by uniknąć `RuntimeError` przy niespełnionych warunkach kontekstu. Do nadpisania kontekstu operatora używaj `context.temp_override(**kwargs)` — to aktualny wzorzec zastępujący starsze `context.copy()` z ręcznym słownikiem.

Uruchamiaj skrypty przez Text Editor („Run Script”), Python Console (najlepsza do eksploracji API z autouzupełnianiem) lub `blender --python script.py` z linii poleceń. Gdy skrypt rejestruje klasy (Operator, Panel, Menu), importuj go jako moduł zamiast uruchamiać bezpośrednio — ułatwia to późniejsze `unregister()`.

## Pułapki i wersje
API bywa niestabilne między wersjami Blendera (2.8x → 3.x → 4.x i nowsze) — nazwy operatorów się zmieniają, a `context.copy()` został zastąpiony przez `temp_override`. Dokumentacja jest wersjonowana per release — zawsze sprawdzaj „Change Log” zgodny z wersją Blendera używaną w projekcie przed uruchomieniem skryptu pisanego pod inną wersję.

## Bezpieczne granice
Nie nadpisuj oryginalnego pliku `.blend` operacją `bpy.ops.wm.save_mainfile()` bez wcześniejszego zapisania kopii (`save_as_mainfile` z inną nazwą) — Blender nie ma wbudowanego cofania po zapisie poza automatycznymi plikami `.blend1`. Operacje takie jak `bpy.data.objects.remove()` są nieodwracalne poza bieżącą sesją undo — nie usuwaj danych bez jawnej zgody użytkownika.

## Weryfikacja
- Uruchom skrypt w Python Console i sprawdź brak `RuntimeError` z `bpy.ops` (np. przez wcześniejsze `poll()`).
- Po wykonaniu operacji zweryfikuj w Outlinerze/`bpy.data`, że liczba obiektów/danych zgadza się z oczekiwaną zmianą.

## Źródła
- [Blender Python API — Quickstart](https://docs.blender.org/api/current/info_quickstart.html)
- [Blender Python API — Overview](https://docs.blender.org/api/current/info_overview.html)
- [Blender Python API — bpy.ops](https://docs.blender.org/api/current/bpy.ops.html)
