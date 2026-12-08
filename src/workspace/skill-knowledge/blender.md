---
id: blender
version: 1.0.0
---

# Blender — wiedza operacyjna

## Workflow zadania
Pracuj w Blenderze w modelu non-destructive: zamiast bezpośrednio edytować siatkę bazową, używaj Modifier Stack (kategorie: Generate — zmieniają topologię, np. Subdivision Surface, Mirror, Array; Deform — nie zmieniają topologii, np. Armature, Lattice; Simulate — fizyka/cząstki). Modyfikatory wykonują się w kolejności od góry do dołu stosu, więc kolejność ma bezpośredni wpływ na wynik — testuj zmianę kolejności, jeśli efekt wygląda niepoprawnie. Operacja „Apply” na modyfikatorze jest **nieodwracalna** dla geometrii bazowej poza bieżącą sesją undo — stosuj ją wyłącznie gdy użytkownik jednoznacznie potwierdził, że chce finalizować efekt.

Organizuj scenę przez Collections (kolekcje) — logiczne grupowanie obiektów (światła, propsy, meble) bez wpływu na hierarchię transformacji, w odróżnieniu od parentingu. Do automatycznej kontroli lokalizacji/rotacji/skali obiektu lub kości używaj Constraints (więzów), które tworzą własny stos oceniany odgórnie, z parametrem Influence możliwym do kluczowania w animacji.

Dla bardziej zaawansowanej proceduralnej generacji geometrii preferuj Geometry Nodes zamiast ręcznej edycji siatki — to także podejście non-destructive, pozwalające łatwo iterować parametry.

## Pułapki i wersje
Geometry Nodes i część API zmieniają się istotnie między wersjami Blendera (2.9x → 3.x → 4.x i nowsze) — skrypt lub plik pisany pod starszą wersję może nie działać identycznie. Zawsze sprawdzaj dokumentację dla wersji używanej przez użytkownika, nie zakładaj kompatybilności wstecznej węzłów.

## Bezpieczne granice
Nie nadpisuj ani nie usuwaj plików `.blend` bez utworzenia kopii zapasowej lub wyraźnego potwierdzenia. Nie stosuj (Apply) nieodwracalnych operacji na modyfikatorach bez zgody, gdy użytkownik może jeszcze chcieć edytować parametry. Nie usuwaj kolekcji ani obiektów hurtowo bez jawnej zgody użytkownika.

## Weryfikacja
- Po zmianie modyfikatorów otwórz viewport w trybie Rendered i potwierdź, że siatka wygląda zgodnie z oczekiwaniem bez artefaktów (np. zdublowanych ścianek po Mirror).
- Sprawdź w Outlinerze, że liczba obiektów/kolekcji po operacji zgadza się z planem (brak przypadkowo usuniętych elementów), a plik `.blend1` backup istnieje przed Apply.

## Źródła
- [Blender Manual — Modifiers Introduction](https://docs.blender.org/manual/en/latest/modeling/modifiers/introduction.html)
- [Blender Manual — Collections](https://docs.blender.org/manual/en/latest/scene_layout/collections/collections.html)
- [Blender Manual — Constraints Introduction](https://docs.blender.org/manual/en/latest/animation/constraints/introduction.html)
