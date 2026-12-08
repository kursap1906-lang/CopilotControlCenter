---
id: vfx-authoring
version: 1.0.0
---

# VFX Authoring (efekty specjalne real-time) — przewodnik praktyczny

## Workflow zadania
1. Zdefiniuj cel wizualny i czytelność gameplayową efektu (np. „gracz musi rozpoznać zasięg obszaru w <0.5s”) przed budową systemu cząsteczek.
2. W Unreal Engine (Niagara) buduj system z osobnych Emitterów, każdy odpowiedzialny za jeden element wizualny (iskry, dym, błysk) — łatwiej debugować i optymalizować pojedynczo.
3. W Unity (VFX Graph) korzystaj z grafu węzłów do zdefiniowania cyklu życia cząsteczek (Initialize → Update → Output), trzymając parametry sterujące jako Exposed Properties.
4. Ustal budżet wydajności (liczba cząsteczek, koszt GPU) odpowiedni do liczby jednoczesnych instancji efektu w scenie — testuj przy realistycznym obciążeniu, nie w izolacji.
5. Dodaj LOD/skalowanie efektu w zależności od odległości od kamery lub liczby jednoczesnych instancji, by uniknąć spadków FPS przy skalowaniu.
6. Potwierdź: docelową platformę (mobile vs. PC/konsola) determinującą limit cząsteczek i użycie GPU-simulation, czy efekt wymaga synchronizacji z animacją/dźwiękiem.

## Weryfikacja
- Efekt zachowuje czytelność gameplayową (zasięg/timing) przy maksymalnej liczbie jednoczesnych instancji przewidzianej w projekcie.
- Koszt wydajnościowy (czas GPU/liczba cząstek) mieści się w budżecie ustalonym dla docelowej platformy (zmierzony profilerem, nie szacowany).
- System nie generuje artefaktów przy pętli/zakończeniu (np. nagłe zniknięcie zamiast płynnego fade-out).

## Pułapki i wersje
- Budowa jednego monolitycznego systemu cząsteczek zamiast modularnych emitterów — utrudnia debugowanie i selektywną optymalizację.
- Brak testu przy wielu jednoczesnych instancjach — efekt wygląda dobrze pojedynczo, ale powoduje spadek FPS w realnej scenie.
- Ignorowanie LOD/skalowania odległościowego dla efektów tła, które rzadko są oglądane z bliska.

## Bezpieczne granice
Nie podnoś limitu cząsteczek/symulacji GPU bez zweryfikowania wpływu na wydajność na najsłabszej platformie docelowej. Nie integruj efektu z logiką gameplayową (np. obrażenia) bezpośrednio w systemie VFX — trzymaj to w warstwie gameplay.

## Źródła
- [Creating Visual Effects in Niagara for Unreal Engine](https://dev.epicgames.com/documentation/unreal-engine/creating-visual-effects-in-niagara-for-unreal-engine?lang=en-US)
- [Overview of Niagara Effects for Unreal Engine](https://dev.epicgames.com/documentation/unreal-engine/overview-of-niagara-effects-for-unreal-engine?lang=en-US)
- [Unity Visual Effect Graph Documentation](https://docs.unity3d.com/Packages/com.unity.visualeffectgraph@17.7/index.html)
