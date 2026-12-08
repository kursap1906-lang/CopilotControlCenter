---
id: unity
version: 1.0.0
---

# Unity — wiedza operacyjna

## Workflow zadania
Używaj prefabów jako reużywalnych szablonów GameObject wraz z komponentami i wartościami — edycja prefaba w Prefab Mode propaguje zmiany do WSZYSTKICH instancji w projekcie, więc traktuj to jako operację o szerokim zasięgu, nie lokalną zmianę. Twórz Prefab Variants, gdy potrzebujesz odmiany bazowego prefaba bez duplikowania całej struktury.

Dla danych niezależnych od GameObject (konfiguracje, dane referencyjne, ustawienia) używaj ScriptableObject — serializowalnego typu przechowywanego jako asset w projekcie, redukującego zużycie pamięci (jedna kopia danych dla wielu instancji) w porównaniu do trzymania tych samych wartości w komponentach każdej instancji.

Przestrzegaj ściśle zdefiniowanej kolejności event functions w Player Loop: `Awake` → `OnEnable` → `Start` → `FixedUpdate` → `Update` → `LateUpdate`. Logikę fizyki (ruch ciał sztywnych, raycasty fizyczne) umieszczaj w `FixedUpdate`, nie w `Update` — to częsty błąd początkujących prowadzący do niestabilnej symulacji zależnej od FPS.

## Pułapki i wersje
Oficjalna domena dokumentacji (`docs.unity3d.com`) przekierowuje obecnie na strukturę wersjonowaną per release/LTS (`docs.unity.com/en-us/engine/<wersja>/manual/...`) — treść i ścieżki różnią się między wersjami LTS, sprawdzaj dokumentację zgodną z wersją projektu. Modyfikacja prefaba w Prefab Mode to nieoczekiwanie szeroka zmiana — zawsze sprawdź, ile instancji w projekcie zostanie dotkniętych, zanim zatwierdzisz edycję.

## Bezpieczne granice
Nie modyfikuj ani nie nadpisuj współdzielonych prefabów bez potwierdzenia — zmiana wpływa globalnie na wszystkie instancje w scenach. Nie usuwaj plików `.meta` (zawierają referencje GUID) — ich utrata zrywa powiązania assetów w projekcie. Nie commituj dużych binarnych assetów (tekstury, modele, audio) bez Git LFS. Nie zmieniaj globalnych ustawień Project Settings (fizyka, execution order, render pipeline) bez wyraźnej zgody.

## Weryfikacja
- Po edycji prefaba wejdź w Prefab Mode i sprawdź w zakładce Overrides liczbę instancji w scenach, na które zmiana wpłynie.
- Uruchom scenę w Play Mode i potwierdź w konsoli brak `NullReferenceException`/ostrzeżeń dotyczących kolejności Awake/Start.

## Źródła
- [Unity Manual — Prefabs](https://docs.unity3d.com/Manual/Prefabs.html)
- [Unity Manual — ScriptableObject](https://docs.unity3d.com/Manual/class-ScriptableObject.html)
- [Unity Manual — Order of Execution for Event Functions](https://docs.unity3d.com/Manual/ExecutionOrder.html)
