---
id: prototyping
version: 1.0.0
---

# Prototyping — przewodnik praktyczny

## Workflow zadania
1. Zidentyfikuj jedną kluczową hipotezę mechaniki/UX do sprawdzenia — prototyp ma odpowiadać na jedno pytanie, nie demonstrować pełną grę.
2. Buduj z prymitywów i placeholderów (sześciany, kapsuły, domyślne materiały) zamiast finalnych assetów — czas do testu ważniejszy niż estetyka.
3. W Unity korzystaj z GameObjectów podstawowych i prostych skryptów testowych; w Unreal wykorzystaj Blueprinty do szybkiej iteracji logiki bez kompilacji C++.
4. Ogranicz zakres funkcji do minimum potrzebnego do przetestowania hipotezy (jeden poziom, jedna mechanika, brak menu/UI poza niezbędnym).
5. Zbieraj dane z testu (czas reakcji, liczba prób, feedback słowny) w ustrukturyzowanej formie, by decyzja „kontynuować/porzucić” była oparta na dowodach.
6. Potwierdź: kryterium sukcesu prototypu ustalone przed testem (co oznacza „mechanika działa”), czas/budżet przeznaczony na iterację.

## Weryfikacja
- Prototyp pozwala przetestować założoną hipotezę w czasie krótszym niż zbudowanie finalnego assetu (realny zysk czasowy udokumentowany).
- Zebrane dane z testu jednoznacznie wskazują kierunek decyzji (kontynuacja, pivot, porzucenie) zgodnie z ustalonym wcześniej kryterium.
- Kod/scena prototypu jest oznaczona jako tymczasowa (np. folder `Prototype/`) i nie jest mylona z produkcyjnym assetem.

## Pułapki i wersje
- Dopracowywanie wizualne prototypu kosztem czasu testowania hipotezy — typowa pułapka „ładnego, ale bezużytecznego” demo.
- Brak jasnego kryterium sukcesu ustalonego przed testem prowadzi do subiektywnej, niepowtarzalnej oceny wyników.
- Wbudowywanie kodu prototypowego bezpośrednio w architekturę produkcyjną bez przepisania utrudnia późniejsze utrzymanie.

## Bezpieczne granice
Nie integruj kodu/assetów prototypowych bezpośrednio do głównej gałęzi produkcyjnej bez refaktoryzacji i przeglądu. Nie przedłużaj fazy prototypu poza ustalony budżet czasu bez jawnej decyzji o przedłużeniu.

## Źródła
- [Unity Manual — Introduction to Assets in Unity](https://docs.unity.com/en-us/engine/6000.6/manual/assets-and-media/asset-workflow)
- [Gameplay Framework in Unreal Engine](https://dev.epicgames.com/documentation/en-us/unreal-engine/gameplay-framework-in-unreal-engine)
