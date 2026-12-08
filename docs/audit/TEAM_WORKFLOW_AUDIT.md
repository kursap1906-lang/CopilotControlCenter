# Audyt przepływu zespołu AI

Data: 2026-10-27

## Zakres i stan repozytorium

- Repozytorium: `feature/openai-team-orchestration`, ostatni commit
  `bc52007`.
- W chwili audytu istnieją niezacommitowane zmiany w
  `mobile/lib/src/features/workspace/workspace_teams_page.dart` i
  `mobile/test/live_workspace_teams_test.dart` oraz nieśledzone pliki
  migracyjne/operacyjne. Zmiany te są wcześniejsze i muszą pozostać zachowane.
- Testy bezpośrednio na hoście nie są dostępne: `node`, `npm`, `flutter` i
  `dart` nie znajdują się w domyślnym PATH. Narzędzia są dostępne pod
  `/home/ubuntu/.local`; testy uruchomione jako `ubuntu` działają poprawnie.
- Stan bazowy: backend 92/92, testy widoku zespołu Flutter 15/15, testy SDK
  workera 10/10; TypeScript, analiza Flutter i walidacja Prisma przechodzą.
- Test koordynacji i komunikacji przeszedł 5/5 na tymczasowej bazie z samym
  schematem stagingu. Test używa atrap GitHub/OpenAI; potwierdza dispatch,
  zapisy handoffów/raportów, wiadomości, review i powiadomienie, ale nie jest
  dowodem działania na żywym koncie Copilot.

## Co już działa w kodzie

1. **Projekt i materiały:** API zapisuje brief, projekty, pliki i wersje
   dokumentów. PDF jest przekazywany do OpenAI jako materiał wejściowy; analiza
   uwzględnia też opis projektu, role botów, zadania oraz ograniczony kontekst
   repozytorium przypięty do SHA.
2. **Planowanie:** analiza AI proponuje etapy Road Map, przypisane botom małe
   zadania, zależności i harmonogram. Wynik jest propozycją: dopiero osobna
   akceptacja zapisuje etapy i zadania. Ochrona wersji, fingerprint źródeł i
   aktualności SHA zapobiegają zatwierdzeniu nieaktualnego planu.
3. **Widok zespołu:** istniejące niezacommitowane zmiany ustawiają „Podgląd
   botów” jako widok domyślny i usuwają ręczne dodawanie tasków z kreatora
   zespołu. Road Map zawiera diagram; lista zadań i sterowanie etapem są
   renderowane po wybraniu punktu. W widoku zespołu nadal są też osobne
   przyciski konfiguracji botów/GitHub, współpracy i PDF.
4. **Koordynacja:** istnieją trwały stan wykonania, planowanie zależności,
   przydział botom, asynchroniczne sprawdzanie zadań, wiadomości/zdarzenia,
   analiza lidera, poprawki i limity ponowień. Lider prowadzi pracę poprzez
   osobne zadania GitHub Agent; nie jest to swobodny kanał bezpośrednich
   poleceń między botami.
5. **Weryfikacja:** etap używa gałęzi testowej; wymagane są przegląd lidera,
   zielone CI dla konkretnego SHA, uruchomienie izolowanego workflow podglądu i
   akceptacja użytkownika. Scalenie do `main` wymaga osobnego potwierdzenia.
   Zmiana main przed publikacją podglądu unieważnia dowód.
6. **Kopie i wdrożenie:** istnieje procedura kopii bazy i migracji. Metadane
   ostatniego wdrożenia wskazują `vps-20261027-223429`, bez nowych migracji;
   weryfikacja HTTPS i zgodności zasobów przeszła, ale test restartu hosta nie
   jest potwierdzony.

## Luki względem opisanego celu

- `Team.leaderProvider` oznacza wyłącznie model/źródło decyzji lidera (`GITHUB`
  albo `OPENAI`); nie wybiera wykonawcy dla poszczególnych botów.
- Pakiet `@github/copilot-sdk` jest obecny w workerze metadanych, ale worker
  obsługuje odczyt metadanych; osobny test SDK dopuszcza wyłącznie
  jednorazową, bezsieciową operację diagnostyczną w testowym repozytorium i
  nie jest wykonawcą zadań. Standardowe uruchomienie task run zwraca jawne
  `SDK_EXECUTION_UNAVAILABLE`.
- GitHub Actions jest używany do CI/podglądu; nie istnieje adapter Actions
  wykonujący taski botów ani bezpieczny, per-bot wybór adaptera.
- Model danych nie zapisuje trybu wykonawczego każdego członka zespołu.
  Dodanie samego selektora UI byłoby mylące; tryb może być dostępny dopiero po
  wdrożeniu i weryfikacji prawdziwego adaptera.
- Nie ma raportu/prezentacji całego projektu generowanej przez OpenAI do PDF.
  Obecnie użytkownik może dostarczyć dokument, a AI proponuje Road Map i taski.
- Podgląd aplikacji wykorzystuje izolowany GitHub Actions workflow, a nie
  GitHub Codespaces. Kontener edytora/code-server nie jest równoznaczny z
  przypisanym Codespace dla danego projektu.
- Wiadomości i statusy botów są trwałe, ale API GitHub Agents nie zapewnia
  lokalnego przejęcia sesji, pełnych logów, pauzy ani wznowienia pracy agenta.
- Użytkownik wybrał dwa tryby wykonawców i krótkotrwałe runner-y GitHub Actions.
  Instalacja workflow oraz konfiguracja sekretu SDK w każdym repozytorium są
  wymaganiami wdrożeniowymi, nie zostały jeszcze wykonane.

## Ryzyka i wymagane zabezpieczenia

- Nie uruchamiać kodu repozytorium ani materiałów PDF w kontenerze API/bazy.
- Nie przedstawiać wyboru SDK/Actions jako działającego, dopóki adapter nie
  przejdzie testów integracyjnych i nie ma jawnego błędu dla niedostępnego
  wykonawcy.
- Nie usuwać ręcznych bramek zatwierdzenia planu, testów, podglądu ani scalenia
  do `main`. Automatyczny kolejny etap może rozpocząć się dopiero po akceptacji
  bieżącego etapu przez właściciela.
- Przed migracją na staging wykonać świeżą kopię i sprawdzić możliwość
  odtworzenia; `Restart` nie jest dowodem wdrożenia najnowszego kodu.
- Nie nadpisywać istniejących zmian w drzewie roboczym ani nie włączać ich
  przypadkowo do wdrożenia bez osobnej weryfikacji.
- API i metadata worker działają bez Docker socketu. Nie wolno przyznawać im
  dostępu do socketu hosta jako skrótu do uruchamiania kodu botów; wymagany jest
  osobny, odseparowany wykonawca.
