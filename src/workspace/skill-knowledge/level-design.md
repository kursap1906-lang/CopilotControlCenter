---
id: level-design
version: 1.0.0
---

# Level Design — przewodnik praktyczny

## Workflow zadania
1. Zacznij od blockoutu (graybox/whitebox): proste bryły (BSP w UE, prymitywy/ProBuilder w Unity) odwzorowujące skalę, trasy i linie wzroku — bez finalnych assetów.
2. Zweryfikuj skalę względem postaci gracza (wysokość przeszkód, szerokość korytarzy, zasięg skoku) poprzez realny playtest w blockoucie, nie na rysunku.
3. Zaprojektuj krzywą tempa: naprzemienność stref napięcia (walka/zagrożenie) i odpoczynku (eksploracja/nagroda); oznacz to na diagramie przepływu poziomu.
4. Rozmieść landmarki (sylwetka, światło, kolor) prowadzące oko gracza do celu — czytelność sylwetki ma priorytet nad detalem.
5. Wygeneruj nav mesh/kolizje i przetestuj ścieżki AI oraz zachowania brzegowe (speedrun, skróty, utknięcia) przed dekorowaniem sceny.
6. Dopiero po zatwierdzeniu blockoutu podmieniaj prymitywy na docelowe meshe, zachowując gabaryty kolizji.
7. Potwierdź: docelową platformę i jej limity (draw calls, zasięg streamingu), konwencję jednostek silnika (UE: 1 unit = 1 cm; Unity: 1 unit = 1 m), symetrię dla trybu multiplayer, budżet czasu przejścia.

## Weryfikacja
- Blockout przechodzi test trzech ścieżek (główna trasa, skrót, eksploracja opcjonalna) bez softlocków i bez wypadania poza mapę.
- Czas przejścia blockoutu mieści się w założonym budżecie tempa (±20%).
- Landmarki są widoczne z głównych punktów decyzyjnych testowanych z kamery gracza, nie z widoku z góry.

## Pułapki i wersje
- Projektowanie od razu w finalnej grafice — kosztowne poprawki po pierwszych testach.
- Korytarze/skoki niedopasowane do parametrów ruchu postaci, bo nie przetestowano ich w silniku z realnym kontrolerem.
- Ignorowanie nav meshu dla AI, co ujawnia problemy dopiero przy integracji przeciwników.

## Bezpieczne granice
Nie usuwaj istniejącej geometrii produkcyjnej bez wersjonowania — pracuj na osobnej warstwie/poziomie testowym. Nie zatwierdzaj finalnych assetów bez przejścia etapu blockoutu i testu ścieżek.

## Źródła
- [World Building in Unreal Engine](https://dev.epicgames.com/documentation/en-us/unreal-engine/world-building-in-unreal-engine)
- [Unity Manual — Unity Overview](https://docs.unity3d.com/Manual/UnityOverview.html)
