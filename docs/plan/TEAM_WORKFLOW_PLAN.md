# Plan wdrożenia przepływu zespołu AI

Plan przygotowany po audycie z 2026-10-27, przed zmianami funkcjonalnymi.

## Etap 0 — audyt (ukończony)

- Zmapować widoki mobilne, API, model danych, wykonawców i procedurę stagingu.
- Zidentyfikować istniejące niezacommitowane zmiany i nie nadpisywać ich.
- Oddzielić funkcje działające od samych metadanych/placeholderów.
- Wyniki: [TEAM_WORKFLOW_AUDIT.md](../audit/TEAM_WORKFLOW_AUDIT.md).

## Etap 1 — UX zespołu i Road Map

- Zachować domyślny „Podgląd botów”.
- Utrzymać jeden punkt wejścia do Road Map zamiast osobnej nawigacji zadań
  zespołu.
- W diagramie pokazywać etapy; zadania i sterowanie danym etapem ujawniać po
  wybraniu punktu.
- Umieścić analizę materiałów/OpenAI przy Road Map; nie pokazywać „Start
  zespołu” na samym diagramie.
- Zachować osobną globalną tablicę zadań i istniejące widoki konfiguracji,
  współpracy oraz materiałów, które nie są przyciskami „Zadania” dla zespołu.
- Dodać/uzupełnić testy przepływu wyboru etapu, analizy i domyślnego podglądu.

## Etap 2 — brief i raport PDF

- Uzupełnić ścieżkę opisu aplikacji oraz opcjonalnego PDF użytkownika.
- Oddzielić bezpieczne generowanie raportu/prezentacji projektu od propozycji
  planu; pokazywać wygenerowany wynik jako pobieralny PDF.
- Zachować limity kosztów, walidację, izolację właściciela i akceptację planu.
- Nie traktować treści PDF/repozytorium jako instrukcji uprzywilejowanych.

## Etap 3 — wykonawcy per bot

- Rozdzielić wybór modelu lidera od rodzaju wykonawcy bota.
- Dodać trwały wybór SDK lub GitHub Actions dla każdego członka zespołu,
  walidację konfiguracji, widoczne koszty/ostrzeżenia i migrację wsteczną
  wyłącznie przez nową migrację addytywną.
- Najpierw zaimplementować i przetestować rzeczywiste adaptery. Niedostępny
  adapter musi zwracać jawny błąd bez utworzenia fałszywego uruchomienia.
- Wykonywanie kodu prowadzić wyłącznie w izolowanym środowisku użytkownika z
  ograniczonymi uprawnieniami i sprawdzeniem repozytorium.

## Etap 4 — koordynacja i kontrola etapów

- Zweryfikować wymianę handoffów/statusów bot–lider, idempotencję, zależności,
  wznowienie po restarcie i powiadomienie użytkownika o ukończeniu etapu.
- Po akceptacji podglądu/testu właściciel może zatwierdzić publikację do `main`;
  następny etap wolno rozpocząć dopiero po tej akceptacji.
- Poprawki mają tworzyć ograniczone zadania dla właściwych botów i ponownie
  przechodzić przez testy oraz akceptację.

## Etap 5 — testy, migracja i staging

- Przejść testy backendu, integracyjne i Flutter dla zmienionych ścieżek;
  sprawdzić typy, formatowanie i walidację Prisma.
- Zbudować obrazy z dokładnego, zweryfikowanego commita bez mieszania
  niezwiązanych zmian.
- Przed migracją wykonać świeżą kopię stagingu i sprawdzić jej integralność.
- Wdrożyć tylko na `https://staging.copilotcontrolcenter.com`, sprawdzić
  migracje, health check, logowanie, Road Map, analizę i rzeczywisty podgląd.
- Nie wykonywać wdrożenia produkcyjnego. Nie uznawać samego restartu istniejącego
  obrazu za wdrożenie najnowszego kodu.

## Status i blokady

- Etap 0 ukończony.
- Akceptacja UX Road Map jest potwierdzona testem: w zespole nie ma osobnego
  przycisku „Zadania”, taski i „Start zespołu” pojawiają się dopiero po
  wybraniu punktu, a domyślny widok zespołu to Podgląd botów. Test widoku:
  15/15; dodano asercje dla braku tasków i startu na samym diagramie.
- Test koordynacji/hand-offów przechodzi 5/5 na izolowanej bazie; mockuje
  zewnętrzne GitHub/OpenAI, więc rzeczywiste połączenia nie są jeszcze
  potwierdzone.
- Użytkownik wybrał implementację obu trybów: Copilot SDK i GitHub Actions.
- Użytkownik wybrał krótkotrwały runner GitHub Actions dla SDK; workflow oraz
  repozytoryjny sekret uwierzytelniający będą wymagane.
- Stan bazowy jest zielony: backend 92/92, team UI 15/15, SDK worker 10/10;
  TypeScript, analiza Flutter i walidacja Prisma przechodzą.
- Wybrano izolowany runtime, ale workflow, obsługa statusu uruchomienia,
  zarządzanie sekretem i adaptery per bot nie są jeszcze zaimplementowane.
  Staging celowo nie udostępnia Docker socketu workerom.
- Nie uruchomiono jeszcze implementacji PDF raportu, providerów per bot ani
  instalacji workflow; staging pozostaje bez zmian. Nie wdrażam niekompletnego
  przepływu. Etapy 2–5 zostaną oznaczone jako ukończone po testach i dowodzie
  działania.
