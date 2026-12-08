# Audyt i plan rozbudowy zespołu AI

Stan bazowy: `ac13788`, staging `staging-roadmap-20261027-r1`.
Audyt wykonano przed zmianami nowego zakresu. Nowa gałąź robocza:
`feature/openai-team-orchestration`. Nowego zakresu nie publikujemy
automatycznie na działającym stagingu.

## Rzeczywista architektura

| Obszar | Implementacja | Brak względem nowego zakresu |
|---|---|---|
| Backend/baza | Fastify, Prisma, PostgreSQL, sesje/CSRF, szyfrowane materiały i konta | Rozszerzenia modeli, nie druga aplikacja |
| Role | Konfigurowalne BotDefinition i osobne instancje Bot/TeamBot | Domyślny zestaw Java/Designer/Frontend/Tester; lider OpenAI bez sesji Copilot |
| Lider | Trwały TeamExecution, dzierżawy, plan/review GitHub Agents, sekwencyjne zadania | Decyzje OpenAI przez istniejącą kolejkę AiAnalysis, równoległe zadania |
| Komunikacja | Plan `.ccc/team-plan.json`, handoffy w repo, dziennik JSON wykonania | Trwałe typowane raporty i wiadomości, deduplikacja, pełna historia lidera |
| Road Map | Team.roadmap JSONB, daty/pola, edycja, zmiana kolejności, historia | Graf zależności, pozycje węzłów, powiązanie planowanych ProjectTask z etapem |
| Nawigacja | Osobne chipy Zadania/Road Map; płaska lista tasków | Diagram wyłącznie w Zadaniach; taski dopiero po wyborze etapu |
| Dokumenty | OpenAI Responses, PDF/Office/tekst/obrazy, walidacja, rezerwacja kosztów | Uwzględnienie roadmapy i kalendarza; propozycja planu do zatwierdzenia/scalenia |
| GitHub/PR | Rzeczywisty Agent Tasks REST, statusy, PR/diff/CI/komentarze/merge gates | Zdalne raporty z plikami/testami, kontrolowana integracja równoległych branchy |
| Kalendarz | BotWorkSchedule, globalny WorkSchedule, IANA timezone/dni/godziny | Wyjątki/święta, automatyczne oczekiwanie i wznowienie lidera |
| OpenAI/koszty | Szyfrowanie serwerowe, Responses, usage, cache tokens, globalne 10 USD, rezerwacje UNKNOWN | Konfigurowalne limity/model, 80% alert, krótkie konteksty pamięci lidera |
| Kompilacja | GitHub Actions + dokładny SHA + deployment HTTPS | Wykrywanie technologii/konfiguracji, artefakty, osobny wynik testu uruchomienia, raport naprawczy |
| Powiadomienia | Model Notification i starsze endpointy istnieją | Powiadomienia koordynatora i podłączenie ich w panelu zespołów |

Źródła: [koordynator](../src/workspace/team-execution.ts),
[schemat](../prisma/schema.prisma),
[analiza](../src/ai/team-analysis.ts),
[worker](../src/ai/worker.ts),
[budżet](../src/ai/budget.ts),
[Copilot](../src/github/copilot-provider.ts),
[harmonogram](../src/planning/planning.ts),
[panel zespołów](../mobile/lib/src/features/workspace/workspace_teams_page.dart),
[diagram](../mobile/lib/src/features/workspace/workspace_roadmap.dart).

## Co nie jest potwierdzeniem działania

- `launchTasks=true` oznacza obsługę protokołu w kodzie, nie uprawnienia
  konkretnego konta GitHub. Nie uruchomiono płatnych botów użytkownika.
- API nie udostępnia pełnego wewnętrznego dialogu Copilota ani uniwersalnego
  automatycznego odpowiadania na pytania. Nie można deklarować tej funkcji.
- Metadane SDK nie są lokalnym wykonawcą zadań. Lokalny task runner jest
  wyłączony, a brak adaptera jest jawnym błędem.
- Diagram/hierarchia używają niektórych komponentów o nazwie `demo`, lecz
  panel API zapisuje rzeczywiste dane. Osobny `/demo` nie jest panelem API.
- Udany build nie jest testem funkcjonalnym, udany deployment nie jest
  dowodem sprawności backendu. Raport musi rozróżniać te wyniki.

## Kolejność implementacji

1. Rozszerzyć istniejącą roadmapę o zależności i pozycje; powiązać taski
   z etapami. Zachować stare dane i nie przepisywać zatwierdzeń.
   Przenieść diagram do Zadania; nie dodawać nowej nawigacji.
2. Rozszerzyć istniejącą analizę OpenAI o etapy, taski, kryteria, estymaty
   i kontekst kalendarza. Zapisać propozycję bez mutacji planu.
   Zatwierdzanie/scalanie musi być atomowe, wersjonowane i idempotentne.
3. Rozszerzyć TeamExecution o lidera OpenAI i trwałe raporty/wiadomości.
   Zachować rozliczenia AiAnalysis i nie ponawiać niepewnych płatnych zapisów.
4. Uruchamiać zależnościowo gotowe zadania różnych botów równolegle na
   ograniczonej liczbie branchy. Integracja seryjna, review i CI dokładnego
   SHA; konflikty nie są automatycznie nadpisywane.
5. Dodać wyjątki kalendarza, automatyczne oczekiwanie/wznowienie,
   politykę modeli/tokenów/budżetu oraz powiadomienia. Model wywoływać
   po zdarzeniu, nie przy każdym odświeżeniu.
6. Rozszerzyć istniejący build o technologię, artefakty i raport naprawczy.
   Zweryfikować API, PostgreSQL, Flutter i przeglądarkę w izolowanym
   środowisku. Przed publikacją pokazać wyniki i pozostałe ograniczenia.

## Weryfikacja poprzedniego zadania

78 testów backendu, 5 scenariuszy PostgreSQL, 33 testy Fluttera przeszły.
TypeScript przechodzi; Flutter analyze ma 6 wcześniejszych informacji.
Publiczny Chromium potwierdził rzeczywiste logowanie, dashboard, ustawienia,
PR/koszty i zapis etapu z datą/własnymi polami; 0 błędów runtime.
Jednorazowe konto smoke usunięto z kontrolą tożsamości i zakresu danych.
Commit lokalny i zdalny `ac13788f3be3fd360df6ed0e919f0a70e80c89ed`
są zgodne; pomocnik poświadczeń został usunięty.

## Zweryfikowany przyrost: diagram i zatwierdzany plan AI

Zmiany poniżej są na gałęzi roboczej; nie zostały wdrożone na staging.

### Zakres

- Jedno wejście **Zadania**: diagram i narzędzia; lista tasków dopiero
  po wybraniu etapu. Zachowano pozostałe widoki zespołu.
- Graf bez cykli i wiszących zależności, zapisywane pozycje, daty i własne
  pola, ręczne porządkowanie, edycja i usuwanie z kontrolą przypisanych zadań.
- Taski mają trwałe powiązanie z etapem, estymatę i kryteria ukończenia;
  dane te można edytować ręcznie. Zadania nie mogą przeczyć zależnościom
  etapów. Zmiana układu jest dozwolona także podczas pracy i po zatwierdzeniu.
- Analiza korzysta z istniejącej kolejki, rozliczeń i materiałów projektu.
  Propozycja uwzględnia roadmapę, role i zapisane kalendarze. Nie mutuje
  planu podczas płatnego generowania.
- Osobna akceptacja/scalenie z blokadami rekordów, kontrolą właściciela,
  CSRF, pełnym fingerprintem źródła i wersją. Zastąpienie nie usuwa
  istniejących tasków ani zatwierdzeń; replay nie duplikuje planu.
- Zadania zatwierdzonych etapów chronione także w starszych endpointach
  statusu/zależności, ręcznym starcie GitHub i wyłączonym runnerze SDK.
- Migracja jest addytywna i przetestowana na danych historycznych,
  w tym zadaniu występującym w kilku wykonaniach i usuniętym dawnym etapie.
- Naprawiono kumulację ruchu przy przeciąganiu i semantykę punktów:
  wybór etapu jest przyciskiem, a pasek postępu osobnym elementem dostępności.

### Testy i ograniczenia

| Sprawdzenie | Wynik |
|---|---|
| TypeScript `tsc --noEmit` | Bez błędów |
| Testy jednostkowe backendu | 79/79 |
| PostgreSQL `test:workspace` | 6/6; migracja danych, API, koordynator, budżet i zatwierdzanie propozycji |
| Flutter — 5 powiązanych plików testowych | 40/40; po ostatniej zmianie semantyki ponownie 14/14 testów panelu zespołów |
| Flutter analyze | 6 wcześniejszych informacji; bez nowych problemów |
| Flutter Web release | Build poprawny; wcześniejsze ostrzeżenie o opcjonalnym foncie Cupertino |
| Chromium na izolowanej aplikacji | Logowanie, diagram bez płaskiej listy, wybór etapu, zapis estymat/kryteriów/dat/pól, viewport mobilny; 0 błędów runtime |
| Płatne boty/analizy użytkownika | Nie uruchamiano |
| Publiczny staging | Zdrowy PostgreSQL/API, niezmieniony Web SHA-256 `f90e3f6529769f895472e20d85d87c405dce1158b4a2694bd9fa40dcebf3f5fb` |

Testy integracyjne używają wyłącznie `workspace-db/workspace_integration`.
Test migracji stosuje dokładny SQL migracji do tymczasowych tabel
odtwarzających wcześniejsze kolumny. Browser smoke używa syntetycznych
danych, nie jest dowodem dostępu konta użytkownika do Copilot/OpenAI.

Powyższy przyrost zapisano w `58f9cad`. Dalszy zakres opisany poniżej
rozszerza tę samą aplikację, bez równoległego systemu.

## Zweryfikowany przyrost: wykonawczy lider OpenAI

- Opt-in `OPENAI` w istniejącym `TeamExecution`, zachowany tryb GitHub.
  Wybór dostawcy zapisywany przy starcie. Nowy szablon pięciu ról:
  lider OpenAI, Java, Designer, Frontend i Tester; istniejące zespoły
  oraz definicje nie są nadpisywane.
- Zaakceptowane taski etapu są konsumowane bez tworzenia drugiego planu.
  Start sprawdza aktualny snapshot pod blokadą. Lider nie jest zdalnym
  wykonawcą i nie otrzymuje tasków implementacji z analizy.
- Dwa różne boty rzeczywiście uruchomione przed ukończeniem któregokolwiek
  w teście protokołu, do czterech przy rozłącznych jawnych zakresach plików.
  Brak zakresu oznacza wyłączność. Gałęzie wykonawców są ponownie używane.
  Review obejmuje dokładny SHA, rzeczywiste pliki/diff/CI i aktualną bazę;
  merge do etapu jest seryjny, test/main nadal wymagają właściciela.
- Trwałe raporty `.ccc/reports/`, wiadomości `BotMessage`, deduplikowane
  zdarzenia i powiadomienia ukończenia etapu. Historia ma kontrolę
  właściciela, stronicowanie i podgląd pełnego payloadu.
- Lider korzysta z istniejącej kolejki i rozliczeń OpenAI. Stabilny,
  kanoniczny fingerprint przechodzi zapis JSONB i restart. Rezerwacja
  zdarzenia jest odzyskiwana po przerwaniu zapisu identyfikatora analizy.
- Kalendarz indywidualny i globalny: strefy IANA, tygodniowe okna, wyjątki,
  dni wolne i DST. Interfejs botów obsługuje kilka okien w dniu wyjątku.
  Zamknięcie okna podczas preflight wraca do tej samej kolejki bez
  rozpoczęcia generowania; zakończony płatny wynik nie ginie po godzinach.
- Polityka budżetu per użytkownik, wersjonowane ustawienia w kosztach,
  limity zleceń/tokenów, przypięte i wycenione modele, świadoma zgoda na
  model złożony. Globalny bezpiecznik 10 USD pozostaje aktywny. Ostrzeżenie
  80% deduplikowane miesięcznie, blokady sprawdzane także przed generowaniem
  i przy zmianie miesiąca. UNKNOWN nie zwalnia niepewnej rezerwacji.
- Build rozpoznaje technologie/manifesty i weryfikuje ograniczony kontrakt
  YAML: GitHub-hosted runners, timeouty, minimalne uprawnienia, osobne
  `ccc-build`, `ccc-tests`, `ccc-runtime`. Logi, artefakty i SHA są widoczne
  w panelu. Brak dowodu testu nie jest sukcesem. Naprawa builda i poprawki
  właściciela atomowo zapisują task oraz stan wykonania.

### Weryfikacja nowego przyrostu

| Sprawdzenie | Wynik |
|---|---|
| TypeScript | `tsc --noEmit` bez błędów |
| Backend | 88/88 testów jednostkowych |
| PostgreSQL | 8/8 scenariuszy, wszystkie migracje na świeżej izolowanej bazie |
| Flutter | 47/47 testów w 6 powiązanych plikach; po poprawie dostępności ponownie 7/7 testów kosztów |
| Flutter analyze | Tylko 6 wcześniejszych informacji |
| Flutter Web release | Build poprawny; wcześniejsze ostrzeżenie opcjonalnego fontu Cupertino |
| Chromium | Rzeczywiste logowanie, diagram/taski, estymaty/kryteria/zakresy, daty/pola roadmapy, zapis budżetu i dnia wolnego, viewport mobilny; 0 błędów runtime |
| Płatne integracje użytkownika | Nie uruchamiano |

Testy PostgreSQL potwierdzają zamknięcie kalendarza pomiędzy liczeniem
tokenów a generowaniem, równoległy start wykonawców, brak sesji Copilot
lidera, idempotencję zdarzeń i napraw, osobne wyniki testów/builda,
odrzucenie self-hosted workflow i zachowanie bramek test/main.
Odpowiedź rozpoczętego już płatnego wywołania jest zapisywana także po
zamknięciu kalendarza; nadal wymaga aktualnego zdarzenia i nie uruchamia
przez to nowych płatnych wywołań poza oknem pracy.

Pierwsze równoległe uruchomienie ciężkich testów Flutter i bazy przeciążyło
współdzielony host i przekroczyło timeout transakcji. Powtórzenie bazowe
bez konkurencyjnego kompilatora przeszło. Wykryty osobno błąd rejestracji
nowych tras wewnątrz handlera naprawiono i dodano regresję sprawdzającą
ich obecność przed pierwszym żądaniem. Chromium wykrył także łączenie
semantyki paska kosztów z edytorem; kontrolki są teraz osobno dostępne.

### Granice i pozostałe działania

- Nowy kod nadal wymaga publikacji gałęzi i wdrożenia. Standardowy push
  nie ma dostępnych poświadczeń; wcześniejsza jednorazowa zgoda na użycie
  tokenu aplikacji została już wykorzystana i nie jest ponawiana.
- Nie uruchomiono płatnych botów użytkownika. Testy integracyjne używają
  prawdziwej bazy i syntetycznych odpowiedzi dostawców, a nie fikcyjnych
  statusów w produkcyjnym API. Dostęp konta do Agent Tasks musi być
  rzeczywiście dostępny u GitHuba.
- Analiza dokumentu lidera OpenAI wykorzystuje teraz także bieżący wycinek
  GitHub przypięty do SHA: do 12 plików, 16 KB/pliku i 64 KB łącznie.
  Panel pokazuje gałąź, SHA, odczytane ścieżki i pominięcia. To nadal nie
  pełny audyt repozytorium. Zmiana SHA przed/po generowaniu lub przed
  zatwierdzeniem blokuje plan, bez ukrywania znanego kosztu odpowiedzi.
  Kontrola przed zatwierdzeniem nie blokuje późniejszych commitów GitHub;
  zachowujemy źródłowy SHA także po zatwierdzeniu.
  Review runtime pobiera faktyczne pliki/diff/CI konkretnego PR.
- Zgłoszenie poprawek etapu liderowi OpenAI zapisuje trwałe zdarzenie.
  Lider dzieli uwagi na do 20 małych tasków specjalistów z zależnościami,
  estymatami, kryteriami i zakresami plików; limit etapu wynosi 100 zadań.
  Niebezpieczny zakres lub przekroczenie limitu blokuje pracę do decyzji
  właściciela. Plan/taski/wiadomość są zapisywane atomowo i nie powielają
  się po restarcie. Stary lider GitHub zachowuje dotychczasowy przepływ.
- Pełny wewnętrzny dialog Copilot, automatyczne odpowiadanie na dowolne
  pytania sesji, bezpieczne ponawianie niepotwierdzonego płatnego wywołania
  ani sam fakt poprawnego działania aplikacji po buildzie nie są deklarowane.
- Zmiana bazy między ostatnią kontrolą a merge jest dodatkowo ograniczana
  ochroną gałęzi GitHub (strict required checks); nie nadpisujemy cudzych
  zmian ani ustawień repozytorium. Workflow wymagający innego hostingu
  lub sekretów pozostaje jawną blokadą.

### Zmienione pliki

- Baza: [schemat](../prisma/schema.prisma),
  [migracja](../prisma/migrations/20261027093000_roadmap_graph_tasks/migration.sql).
- API/koordynator: [stan i walidacja](../src/workspace/team-execution-state.ts),
  [roadmapa i start](../src/workspace/team-execution.ts),
  [edycja tasków](../src/workspace/routes.ts),
  [szablon](../src/workspace/construction-template.ts),
  [runner](../src/workspace/runs.ts), [starsze endpointy](../src/app.ts).
- AI: [planowanie](../src/ai/team-analysis.ts),
  [worker](../src/ai/worker.ts), [zatwierdzanie](../src/ai/routes.ts).
- Flutter: [nawigacja](../mobile/lib/src/features/workspace/workspace_teams_page.dart),
  [diagram](../mobile/lib/src/features/workspace/workspace_roadmap.dart),
  [analiza](../mobile/lib/src/features/workspace/workspace_analysis.dart),
  [dane](../mobile/lib/src/features/workspace/workspace_data.dart),
  [taski](../mobile/lib/src/features/workspace/workspace_tasks.dart),
  [sterowanie](../mobile/lib/src/features/workspace/workspace_team_control.dart),
  [aktywność](../mobile/lib/src/features/workspace/workspace_team_activity.dart).
- Testy: [plany](../src/ai/team-analysis.test.ts),
  [graf](../src/workspace/team-execution.test.ts),
  [API](../src/workspace/workspace.integration.test.ts),
  [budżet/propozycje](../src/ai/budget.integration.test.ts),
  [migracja historyczna](../src/workspace/roadmap-migration.integration.test.ts),
  [Flutter zespoły](../mobile/test/live_workspace_teams_test.dart),
  [Flutter analiza](../mobile/test/workspace_analysis_test.dart),
  [komenda PostgreSQL](../package.json).
- Dokumentacja: ten raport i [README](../README.md).

### Dodatkowe zmienione pliki nowego przyrostu

- [Migracja runtime/polityk](../prisma/migrations/20261027100000_openai_runtime_messages/migration.sql),
  [decyzje lidera](../src/ai/coordination.ts), [rezerwacje](../src/ai/budget.ts),
  [protokół i wycena](../src/ai/openai.ts), [ustawienia kosztów](../src/workspace/costs.ts).
- [Kalendarz backendu](../src/planning/work-calendar.ts),
  [kalendarz UI](../mobile/lib/src/features/schedule/demo_schedule_page.dart),
  [zapis harmonogramu](../mobile/lib/src/features/workspace/live_workspace_home.dart),
  [koszty UI](../mobile/lib/src/features/workspace/workspace_costs_page.dart).
- [Weryfikacja builda](../src/workspace/build-verification.ts),
  [wspólne rozpoznawanie technologii](../src/projects/project-scanner.ts).
- [Test runtime/polityk/builda](../src/workspace/openai-runtime.integration.test.ts),
  [testy kontraktu workflow](../src/workspace/build-verification.test.ts),
  [testy wyjątków/DST](../src/planning/work-calendar.test.ts),
  [testy OpenAI](../src/ai/openai.test.ts),
  [testy kosztów UI](../mobile/test/workspace_costs_test.dart),
  [testy kalendarza UI](../mobile/test/workspace_schedule_test.dart).
- [Manifest i komendy testowe](../package.json), lockfile zależności.
  Dodano parser YAML zamiast walidacji izolacji workflow wyrażeniem regularnym.

### Uzupełnienie: aktualny kod w analizie dokumentu

- [Odczyt repozytorium](../src/ai/repository-context.ts) pobiera wyłącznie
  wersjonowane pliki przez istniejący uwierzytelniony klient GitHub.
  Niepełne drzewo i niepoprawne dane zatrzymują analizę. Rozpoznawane
  poświadczenia są blokowane; nie jest to kompletny skaner sekretów.
- [Worker](../src/ai/worker.ts) sprawdza aktualność przed płatnym wywołaniem
  i po odpowiedzi. [Zatwierdzanie](../src/ai/routes.ts) ponownie sprawdza
  SHA poza transakcją, następnie chroni wersję propozycji i kontekstu
  projektu w transakcji. Zachowuje źródłowe dowody w zaakceptowanym planie.
- [Panel analizy](../mobile/lib/src/features/workspace/workspace_analysis.dart)
  pokazuje dowody i ograniczenia; starsze analizy zachowują kompatybilny odczyt.
- Walidacja przyrostu: TypeScript bez błędów; 91/91 testów jednostkowych backendu;
  9 scenariuszy PostgreSQL
  na świeżej bazie (w tym zmiana kodu w trakcie generowania, odrzucenie
  nieaktualnego zatwierdzenia, idempotencja i koszty); 47/47 powiązanych
  testów Flutter, w tym 6/6 analizy; build Web release poprawny.
  Flutter analyze nadal zgłasza wyłącznie 6 wcześniejszych informacji.
  Dodatkowe testy kodu obejmują limity plików/bajtów, wykluczenia,
  niepełne drzewo, rozmiary, UTF-8, binaria i wykrywane klucze.

### Uzupełnienie: specjalistyczny podział uwag właściciela

- [Koordynator](../src/workspace/team-execution.ts) zapisuje zgłoszenie
  poprawek jako trwały zamiar, bez przypisywania całego zakresu ostatniemu
  wykonawcy. [Lider](../src/ai/coordination.ts) planuje małe taski dopiero
  w oknie pracy, korzystając z ról i skróconych raportów poprzedników.
- [Walidacja planu](../src/workspace/team-execution-state.ts) odrzuca
  zadania lidera/obcego bota, cykle, przyszłe i powielone zależności,
  nadmierny zakres oraz niepoprawne ścieżki. Niezależne taski mogą działać
  równolegle; QA/integracja czekają na wymagane implementacje.
- Taski, zależności, wynik planowania i wiadomość są stosowane w jednej
  transakcji. Restart i kolejne tyknięcia nie powielają planu. Poprzedni
  podgląd jest unieważniany, gałęzie wykonawców ponownie używane, bramki
  etapu/test/main pozostają. Każdy ukończony przyrost poprawek ponownie
  powiadamia właściciela.
- Niebezpieczny lub zbyt szeroki plan zatrzymuje koordynację. Panel
  pozwala zmienić zablokowane uwagi; ponowienie identycznych uwag nie
  uruchamia kolejnego modelu ani nie jest zgodą na niebezpieczną operację.
- Walidacja: 92/92 jednostkowe backendu, 10/10 scenariuszy PostgreSQL na
  świeżej bazie, 48/48 celowanych testów Flutter, analiza zmienionego panelu
  i testu bez uwag. Scenariusz bazy obejmuje restart, kalendarz, podział
  Java/Frontend/QA, zależności, brak duplikacji, powiadomienie kolejnego
  cyklu i bezpieczną zmianę odrzuconych uwag. Nie uruchomiono płatnych
  dostawców ani kodu repozytorium użytkownika lokalnie.
  Build Flutter Web release zakończył się poprawnie; zachowuje wcześniejsze
  ostrzeżenie o opcjonalnym foncie Cupertino. Zasoby testowej bazy usunięto.
