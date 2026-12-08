---
id: gameplay-programming
version: 1.0.0
---

# Gameplay Programming — przewodnik praktyczny

## Workflow zadania
1. Zdefiniuj pętlę rozgrywki (input → stan → reakcja → feedback) jako listę zdarzeń, zanim zaczniesz pisać kod.
2. W Unreal Engine rozdziel logikę zgodnie z Gameplay Framework: `GameMode` (reguły sesji), `PlayerController` (wejście), `Pawn/Character` (reprezentacja), `PlayerState/GameState` (dane replikowane) — nie mieszaj reguł gry z logiką postaci.
3. W Unity stosuj podejście komponentowe: osobne `MonoBehaviour`/`ScriptableObject` na system (ruch, zdrowie, inwentarz), komunikacja przez eventy/interfejsy zamiast twardych referencji.
4. Wydziel dane konfiguracyjne (prędkość, obrażenia, cooldowny) z kodu do assetów danych, by można je było tunować bez rekompilacji.
5. Dodaj debug-wizualizacje (logi, draw-debug, on-screen stats) dla kluczowych wartości stanu już w pierwszej implementacji.
6. Potwierdź: czy logika ma być deterministyczna/sieciowa (replikacja, autorytet serwera), tickowanie per-frame vs. zdarzeniowe, jednostki liczbowe (m/s vs cm/s w UE), kolejność wykonania skryptów przy zależnościach między systemami.

## Weryfikacja
- Mechanika daje identyczny wynik przy powtórzeniu tej samej sekwencji wejść (brak niedeterministycznych skoków stanu).
- Brak błędów/ostrzeżeń w konsoli podczas pełnego cyklu: start → akcja → koniec.
- Parametry liczbowe są wystawione w edytorze/assetach, nie zahardkodowane w kodzie.
- Subskrypcje eventów są odpinane w `OnDestroy`/`EndPlay` (brak wycieków referencji po zniszczeniu obiektu).

## Pułapki i wersje
- Logika rozgrywki wpisana wprost w kontroler wejścia zamiast w warstwę stanu gry.
- Ciężkie obliczenia w `Tick`/`Update` zamiast w zdarzeniach lub z throttlingiem — spadek FPS przy skalowaniu liczby obiektów.
- Brak obsługi stanów brzegowych (pauza, utrata fokusu, respawn, reconnection w sieci).
- Unity: kolejność `Update` zależy od Script Execution Order — nieustawiona wprost bywa niedeterministyczna między wersjami silnika.

## Bezpieczne granice
Nie modyfikuj kodu silnika ani plików projektu poza przydzielonym zakresem zadania. Nie wprowadzaj replikacji sieciowej bez wyraźnej potrzeby — zwiększa złożoność i ryzyko błędów trudnych do debugowania.

## Źródła
- [Gameplay Framework in Unreal Engine](https://dev.epicgames.com/documentation/en-us/unreal-engine/gameplay-framework-in-unreal-engine)
- [Unity Manual — Script Execution Order](https://docs.unity3d.com/Manual/ExecutionOrder.html)
