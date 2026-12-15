# Copilot Control Center

Konfiguracja AI: [OpenRouter - instrukcja wdrozenia](docs/openrouter-konfiguracja.md).
Lider, chat, dokumenty i planowanie korzystaja z OpenRouter; wykonawcy kodu
korzystaja z Copilot SDK w trybie BYOK, z centralnym kluczem OpenRouter.

Aplikacja Flutter do zarządzania kontami GitHub, botami, repozytoriami i etapami
projektu z jawną akceptacją. API Fastify przechowuje dane w PostgreSQL.
Powiadomienia Slack, Discord, Telegram, SMTP i webhooki oraz siedem
zewnętrznych adapterów tylko do odczytu można konfigurować i przypisywać botom.
Lokalny wykonawca zadań SDK wymaga osobnego, izolowanego hosta:
[docs/sdk-task-runner.md](docs/sdk-task-runner.md). Szczegóły kanałów powiadomień:
[docs/notification-adapters.md](docs/notification-adapters.md).

### System kontroli i utrzymanie aplikacji

Przypisanie zespołu do projektu automatycznie dodaje wymagane etapy Road Mapy.
Każdy zespół przypisany do projektu otrzymuje
obowiązkowe etapy „Audyt repozytorium” i „Dodanie systemu kontroli aplikacji”
z pilnym priorytetem oraz przypisanymi, pilnymi zadaniami zależnymi od audytu.
Etapów nie można usunąć ani zmienić ich wymagań, także podczas analizy Road Mapy
przez AI; ich taski można przeglądać, edytować i przypisywać innym botom.
Koordynator kopiuje wersjonowany pakiet
z serwera do `.ccc/application-control/` na gałęzi takiego etapu. Nie nadpisuje
istniejących adapterów. Integracja obejmuje rzeczywiste punkty startowe, błędy
HTTP i zadań w tle, warningi, odrzucone Promise, logowanie oraz reguły anomalii
właściwe dla projektu. Samo skopiowanie plików nie spełnia kryteriów odbioru:
wymagane są kontrolowane błędy i testy każdego kanału.
Pakiet Node.js/browser oraz schemat JSON są również dostępne przez
`GET /api/application-control/bundle`; inne stosy wymagają adaptera zgodnego ze schematem.

W projekcie panel **System kontroli i utrzymanie aplikacji** pozwala wybrać zespół,
włączyć utrzymanie, ustawić przegląd (domyślnie 1440 minut, zakres 5–10080),
zgłaszać nowe funkcje i pobierać raporty JSON. Włączenie zatwierdza automatyczne
zużywanie tokenów według istniejących limitów; nie omija portfela, uprawnień,
testów ani zgody na publikację. Nowe funkcje trafiają do kolejki natychmiast.
Krytyczne incydenty omijają dzienny przegląd i okna pracy; worker podejmuje je
w kolejnym cyklu (co 15 sekund). Nie przerywa aktywnego wykonania ani zapisów danych.
Wyłączenie zatrzymuje nową pracę, ale nie anuluje zadań już wysłanych do wykonawców.

Szczegóły projektu są podzielone na zakładki **Przegląd**, **Roadmapa i zadania**,
**Zespoły**, **Utrzymanie** i **Materiały**. Zgłoszenie funkcji może zawierać cel,
oczekiwane zachowanie, kryteria akceptacji, ograniczenia i maksymalnie 8 plików
(10 MB na plik, 30 MB łącznie). Załączniki muszą należeć do projektu; koordynator
weryfikuje ich integralność i kopiuje je do `.ccc/maintenance/<incidentId>/attachments/`,
a raport JSON wskazuje ich ścieżki dla botów. Panel pokazuje priorytet, liczbę
wystąpień, informację o kolejce i postęp lidera/botów oraz wyniki weryfikacji.

Konfiguracja backendu utrzymywanej aplikacji:

```js
import { installApplicationControl } from './.ccc/application-control/node.mjs';
const control = installApplicationControl({
  directory: process.env.CONTROL_DATA_DIRECTORY, // trwały, prywatny wolumen instancji
  endpoint: process.env.CONTROL_ENDPOINT,         // https://panel/api/application-control/PROJECT_ID/events
  token: process.env.CONTROL_TOKEN,               // sekret wygenerowany w panelu
  environment: 'production',
  release: process.env.RELEASE_SHA,
});
```

Token jest pokazywany raz; panel przechowuje tylko hash. Rotacja unieważnia stary
token. Nigdy nie umieszczaj tokenu w repo ani przeglądarce. Adapter przeglądarkowy
przesyła zdarzenia do **własnego backendu aplikacji** (`/application-control/events`).
Bot musi zaimplementować ten relay z uwierzytelnieniem, walidacją, limitami,
kontrolą same-origin/CSRF właściwą dla aplikacji i trwałym zapisem przed odpowiedzią.
SDK browser używa prywatnej kolejki localStorage z retry; nie instaluje relay automatycznie.
W aplikacji z innym mechanizmem CSRF należy odpowiednio uzupełnić transport.
Nie podłączaj monitora do endpointu relay, aby uniknąć pętli raportowania.

Node automatycznie monitoruje fatalne wyjątki (bez tłumienia zakończenia procesu),
ostrzeżenia procesu i `console.warn/error`. Pozostałe kanały podłącz przez
`control.report({kind, severity, title, source, reproduction: {steps, expected, actual, context}})`.
Stosuj `control.runWithContext('POST /documents/:id', callback)` i `breadcrumb()`
do rozdzielenia kontekstu równoległych operacji. Podawaj szablony tras, nie dane
użytkowników. Backend panelu automatycznie raportuje nieobsłużone błędy API 5xx do
listy incydentów projektu Source, zapisując metodę i szablon trasy bez treści żądania.
Powtarzające się raporty są grupowane; oczekiwane odpowiedzi 4xx oraz błędy limitów
tokenów/środków dostawcy nie są dodawane. Błędy obsłużone przez framework, błędy
klienta i anomalie biznesowe wymagają jawnej instrumentacji; brak zgłoszenia nie
dowodzi braku błędu. `SIGKILL`, awaria
hosta i utrata dysku wymagają niezależnych health checków/monitoringu infrastruktury.

W grafie Source menu dodawania węzła otwiera kliknięcie prawym przyciskiem myszy
na pustym obszarze Canvasu albo pięciosekundowe przytrzymanie go bez przesuwania
na ekranie dotykowym. Menu umożliwia dodanie taska lub etapu oraz umieszczenie
Startu utworzonego etapu. Etapy mają unikalne numery; ustawienie zajętego numeru
zamienia kolejność dwóch etapów. Każdy task musi być połączony z jednym Startem.
Pusty etap oczekuje na zadania, a akceptacja wymaga ukończenia wszystkich jego
tasków. Nagłówki węzłów umożliwiają zaznaczenie wielu tasków i utworzenie
komentarza; komentarze i Starty można edytować i kolorować. Przeciąganie
nagłówka komentarza przesuwa również całkowicie objęte nim węzły. Przed
dodaniem lub edycją etapu lub taska niezapisane zmiany grafu zapisują się
automatycznie; błąd zapisu zatrzymuje operację bez utraty zmian.
Source zawsze zachowuje co najmniej jeden etap ze Startem. Pozostałe etapy
można usunąć razem ze Startem i niewykonanymi węzłami po potwierdzeniu.
Historia wykonań, etapy napraw błędów i zależności innych zadań są chronione.
Etap bez umieszczonego Startu można usunąć z menu Canvasu.
Identyfikatory nowych etapów i tasków nadaje serwer; powtarzalne nazwy są dozwolone.
Odczyt starszego
lub pustego grafu trwale odtwarza `Start Etap 1`; edycja nazwy etapu zmienia
również nazwę Startu. Zakładka Dokumenty jest ukryta tylko w Source —
zwykłe projekty zachowują do niej dostęp.

W panelu administratora Source → Statystyki botów widać zadania, wykonawców
i zapisane użycie modeli. TaskRun używa centralnego OpenRouter przez BYOK;
potwierdzony koszt generacji jest zapisywany oddzielnie od mnożnika SDK.
Brakujące koszty pozostają niepełne, a nie zerowe. Limity Copilot z metadanych
GitHub są informacyjne i nie blokują wykonania zadań.
Opcjonalny `OPENROUTER_MANAGEMENT_KEY` umożliwia administratorowi odczyt
salda całego konta OpenRouter (nie tylko Source). Jest to uprzywilejowany klucz:
skonfiguruj go wyłącznie w chronionym środowisku serwera, nigdy w kodzie,
przeglądarce ani repozytorium. Bez niego saldo jest oznaczone jako niedostępne.
Dashboard udostępnia 16 wykresów: trendy tokenów, cache i kosztów, zestawienia
botów, modeli, agentów i tasków, statusy, błędy, czasy wykonań i limity GitHub.
Wskaźniki zestawień są okrągłe, z dokładną wartością i podpisem; limity mają
skalę 0–100%, pozostałe zestawienia skalę względem największej znanej wartości.
Zakres to 7, 30 lub 90 dni albo cała historia; agregacje obejmują cały zakres,
nie tylko bieżącą stronę. Daty wykresów są w UTC, brakujące pomiary pozostają
niedostępne, a dokładne wartości trendów można rozwinąć w tabelach.
Pełne listy uruchomień SDK i wywołań lidera mają niezależną paginację po
25 wpisów, z agentami, modelami, kontami, zużyciem, datami, czasami,
testami, błędami i danymi publikacji, o ile zostały zapisane.
Licznik ponowień oznacza kolejne uruchomienia taska, nie wewnętrzne retry API.
Statusy tasków pokazują bieżący stan całej roadmapy niezależnie od zakresu.

### Wydania staging i main

Repozytorium wydań to `kursap1906-lang/CopilotControlCenter`; nazwy gałęzi to
`staging` i `main` (małe litery). Po udanych testach boty integrują cały etap
Source na `staging`. Administrator zatwierdza dokładnie wdrożony, czysty commit.
Akceptacja zapisuje trwałe zdarzenie `SOURCE_RELEASE_APPROVED`; synchronizator
publikuje ten sam commit na `main` wyłącznie fast-forward. Nowszy staging,
rozbieżna historia albo lokalne zmiany zatrzymują synchronizację zamiast
nadpisywać pracę. Nie ma automatycznego commita dowolnych plików z serwera.
Akceptacje są odczytywane z obu baz (panel staging i panel oficjalny).
Nieaktualna akceptacja blokuje jej publikację, ale nie pobieranie nowszego
stagingu; nowe zatwierdzenie aktualnego etapu pozwala wznowić promocję.

Usługa `ccc-repository-sync.timer` sprawdza gałęzie co minutę po zakończeniu
poprzedniego przebiegu, pobiera zmiany i wykonuje wdrożenie odpowiedniego
środowiska z backupem i testami. `staging` działa w
`/srv/copilotcontrolcenter/app`, a `main` w `/srv/copilotcontrolcenter/production`.
Kod wydań musi odpowiadać `deployment.json` (`commit`, `includesLocalChanges:
false`); sekrety, bazy i konfiguracje środowisk pozostają osobne. Zmiany
wypchnięte bezpośrednio przez uprawnionego użytkownika na `main` też uruchamiają
wdrożenie produkcji, dlatego dostęp do tej gałęzi należy ograniczyć.

Zaufane kopie skryptów wdrożenia są instalowane przez operatora w
`/srv/copilotcontrolcenter/tools`, a nie wykonywane automatycznie z nowego
commita. Nowe migracje wymagają przeglądu i checksumu w allowliście zaufanego
kontrolera. Błędy są dostępne przez
`journalctl -u ccc-repository-sync.service`; po naprawie przyczyny timer ponawia
próbę. Przy awarii publikacji lub wdrożenia repozytorium może tymczasowo
wyprzedzać środowisko — błąd nie jest raportowany jako udane wdrożenie.

Każde zdarzenie ma UUID, czas, wersję, środowisko, źródło, stack, ślad operacji
i opis odtworzenia. Adapter zapisuje pliki JSON w `pending/`, wysyła je z retry
i po potwierdzeniu przenosi do `sent/`. Serwer atomowo zapisuje każdy raport w JSONB,
deduplikuje retransmisje UUID i grupuje wystąpienia w incydenty. Eksport
`GET /api/workspace/projects/:projectId/maintenance/reports.json` jest stronicowany
(`limit`, `after`, `nextCursor`); przycisk w panelu pobiera wszystkie strony.
Nie usuwamy automatycznie historii. Zaplanuj backup, ograniczenia dostępu, pojemność
i retencję wolumenu/bazy. Redakcja znanych sekretów i e-maili jest dodatkową ochroną,
nie zastępuje allowlisty danych: nie raportuj ciał żądań, haseł ani danych osobowych.
Repozytorium zawierające zanonimizowane snapshoty diagnostyczne musi mieć odpowiednie uprawnienia.

Lider dostaje pełny JSON, analizuje problem i dopisuje małe, zależne zadania
specjalistom w istniejącej roadmapie. Naprawy zachowują dane i kompatybilność,
przewidują addytywne migracje, sprawdzony backup/restore, rollback oraz minimalną
przerwę. Destrukcyjne operacje, brak infrastruktury lub sekretów są jawną blokadą.
Worker automatycznie uruchamia istniejący izolowany pipeline podglądu.

Naprawa wymaga rzeczywistego nieudanego runa GitHub Actions **przed** poprawką
i udanego joba `ccc-reproduction-INCIDENT_ID` na końcowym SHA. Plik
`.ccc/maintenance/INCIDENT_ID.verification.json` zawiera `incidentId`, `occurrences`,
`baselineRunId`, `testPath`, `scenario`, `expected`. Baseline musi być przodkiem
sprawdzanego SHA; pliki testu i workflow muszą mieć identyczne blob SHA przed i po.
Pominięty test, sam zielony build albo brak następnego raportu nie oznacza naprawy.
Nieudana weryfikacja wraca do lidera, maksymalnie trzy rundy, następnie wymaga właściciela.
Status `AWAITING_RELEASE` oznacza sprawdzoną poprawkę, nie wdrożenie produkcyjne.
Publikację/main nadal zatwierdza właściciel; `RESOLVED` następuje dopiero po
sprawdzeniu publikowanego SHA i scaleniu. Nowe wystąpienie otwiera incydent ponownie.
Wdrożenie na hosting pozostaje odpowiedzialnością pipeline projektu.

Zmiana wymaga migracji `20261109150000_application_control` przed startem nowego API.
Testy: `npm run test:maintenance`, `npm run test:maintenance:integration`
(wyłącznie odizolowana lokalna baza `ccc_maintenance_test`, zmienna
`APPLICATION_CONTROL_TEST_DATABASE_URL`) oraz
`cd mobile && flutter test test/workspace_maintenance_test.dart`.

### Test wiedzy bota

Administrator uruchamia test przyciskiem **Wykonaj test wiedzy**. Okno pokazuje
postęp, logi, wynik oraz punkty **Co można poprawić** i **Co dostarczyć botowi**,
pisane prostym językiem. Wersja `KNOWLEDGE_EXERCISE_V2` wymaga konkretnego
rozwiązania zadania opartego na dokumentacji i pokazanych kontroli wyniku,
także dla danych błędnych lub granicznych. Nie udaje uruchamiania narzędzi.
Starszy test karał za brak rzeczywistego wykonania mimo symulowanego zadania;
jego wyniki nie są bezpośrednio porównywalne z nową wersją.

Wzór oceny pozostaje surowy: średnia czterech ocen (0–5) razy najsłabsza
ocena podzielona przez 5, przeliczona na 100. Przykładowo 4/4/5/1 daje 14/100.
Sam plan weryfikacji bez pokazanych sprawdzeń nie wystarcza do wysokiej oceny.
Status oficjalnego bota nie podwyższa wyniku ani nie gwarantuje 90/100.

Oficjalne szablony otrzymują pakiet ćwiczeń: procedury, kryteria odbioru,
źródła dla wybranych skilli oraz rozwiązane przykłady. Automatyczna notatka
z testu pozostaje osobnym, oznaczonym załącznikiem; model może się pomylić.
Ocena dotyczy konfiguracji sprzed zapisania tej notatki.

Narzędzie administracyjne
`node scripts/improve-official-bot-knowledge.ts` domyślnie wykonuje tylko
przegląd. Uruchomione w środowisku aplikacji z `--apply --max-api-calls=10
--report=/bezpieczna/sciezka/nowy-raport.jsonl` zapisuje kopie szablonów,
wersje i audyt, uzupełnia materiały oraz testuje najpierw najniżej ocenione
dostępne boty. Limit obejmuje liczenie tokenów i generowanie odpowiedzi,
czyli zwykle dwa wywołania na bota. Istniejącego raportu nie nadpisuje.
Raport zawiera kopie dokumentacji botów i musi pozostać prywatny.
Nie podwyższa ocen bez testu; boty bez roli/skilli zgłasza jako zablokowane.
Tryb `--supplement-only --max-api-calls=0` dopisuje osobny pakiet kontraktów API
i konfiguracji CI wyłącznie pasującym profilom, bez ponownego testu i bez
zmieniania ostatniej oceny. Nie zastępuje zwykłego pakietu ćwiczeń.

### Role kont i usuwanie

Nowe konta otrzymują rolę **Użytkownik**. Administratorów nadaje wyłącznie
serwerowa lista adresów `ADMIN_EMAILS` (adresy oddzielone przecinkami); pasujące
istniejące konta są promowane przy starcie API. Po dodaniu adresu uruchom ponownie
API. Nie ma publicznej funkcji samodzielnego nadawania roli administratora.
Administrator zarządza oficjalnymi botami i może usuwać boty społeczności.
Użytkownik może usuwać własne boty.

Administratorzy mają w nawigacji **Centrum administratora**: mogą przeglądać
profile, połączone konta GitHub, boty, definicje, projekty, zespoły, portfele
tokenów i zarejestrowane koszty, a także edytować dane profilu, rolę, plan
tokenowy i saldo oraz blokować/odblokowywać konta. Edycja botów, definicji,
projektów i zespołów jest dostępna z ich listy w widoku konta. Blokada
unieważnia aktywne sesje; roli ani blokady nie można zmienić tak, by pozostał
zerowy aktywny administrator. Zmiany administratorów są zapisywane w audycie.
Przycisk centrum jest przypięty na dole bocznego menu wyłącznie dla administratorów.
Lista kont umożliwia wyszukiwanie po e-mailu, nazwie/nicku i loginie GitHub
(także połączonych kont), z filtrami stanu blokady, roli i planu. Wybranie
konta otwiera pełny widok profilu, zasobów, tokenów, historii audytu oraz
wykresu aktywności; podstawowe dane profilu i plan można edytować bezpośrednio
w tym widoku. Z widoku konta
administrator może otworzyć zwykły workspace tego użytkownika i używać jego
funkcji, w tym zmieniać harmonogram oraz sterować koordynacją zespołów.
Operacje wykonane w tym trybie zapisują konto administratora, obsługiwane konto
i endpoint w audycie; tryb można zakończyć przyciskiem u góry workspace.
W widoku **Boty i role** administrator może globalnie włączać lub wyłączać
poszczególne role, skille i definicje botów. Blokada definicji obejmuje wszystkie
konta oraz wcześniej zaimportowane kopie; zmiana dostępności kopii dotyczy
wspólnego źródła. API zwraca aktualny stan blokady w bibliotekach i workspace,
niezależnie od wcześniej wczytanego katalogu klienta. Domyślna blokada dotyczy elementów
powiązanych z 3D, Unreal lub Unity; sama etykieta kategorii nie blokuje
niepowiązanych ról, takich jak Backend Developer.

Subskrypcje tokenowe działają obecnie w trybie testowym. Aplikacja nie ma
operatora płatności ani źródła potwierdzonych statusów transakcji; wpisy kosztów
nie oznaczają, że płatność została opłacona.

Usuwanie botów, zespołów i projektów jest miękkie: ukrywa je w katalogach
i widokach, nie kasując historii zadań ani wykonania. Skopiowane/importowane
boty pozostają używalne po usunięciu źródła; katalog oznacza, że oryginał
nie jest już dostępny. Usunięcie projektu ukrywa również jego zespoły i usuwa
je z harmonogramu.

### Community: reguły publikacji i skanowanie

Część **Dzienniki użytkownika** w centrum administratora pozwala przeglądać
wiadomości prywatne (obie strony rozmów danego konta), wpisy globalnego czatu,
zapisane rozmowy asystenta CCC, czat planowania oraz wiadomości botów. Odczyt
każdej strony wymaga roli administratora i jest zapisywany w audycie; odpowiedzi
nie są cache'owane. Historia asystenta CCC jest zapisywana od wprowadzenia tej
funkcji, nie odtwarza wcześniejszych rozmów. Wpisy wiadomości są przechowywane
zgodnie z zasadami ich źródeł; nowy dziennik asystenta nie ma automatycznej
retencji. Przed wdrożeniem ustal podstawę prawną, dostęp i retencję dla rozmów
oraz poinformuj użytkowników i zadbaj o ochronę kopii zapasowych.

Nowy dziennik aktywności zapisuje metodę, szablon trasy, kod odpowiedzi,
identyfikator konta i administratora działającego w jego imieniu, wyłącznie dla
uwierzytelnionych żądań zmieniających dane. Nie zapisuje treści formularzy,
parametrów URL ani sekretów; nie obejmuje wszystkich ruchów, logowania ani
nawigacji. Logowania i inne istniejące zdarzenia są dostępne w historii audytu.
Nowe wpisy aktywności są usuwane po 30 dniach przy starcie i następnie co godzinę;
opóźnienie może wystąpić, gdy API nie działa. Błędy zapisu i czyszczenia są
logowane przez serwer i wymagają monitorowania. Wdrożenie wymaga migracji
`20261109192000_admin_activity_logs`; migracja nie usuwa starych zdarzeń audytu
ani wiadomości.

Czat globalny przechowuje wiadomości w bazie i odświeża ostatnie 100 co 10 s.
Administrator może usuwać wiadomości, zakładać czasowe lub bezterminowe blokady
pisania oraz zdejmować je także z listy blokad; operacje są audytowane.
Profil Community na pełnej stronie pozwala zapisać publiczne umiejętności,
zainteresowania, portfolio, dostępność i preferencje kontaktu oraz pokazuje
projekty, odznaczenia i statystyki. Odnośniki w czacie i profilu wymagają
ukończonego skanowania. Wdrożenie wymaga osobnego przeglądu i zastosowania
migracji `20261109130000_community_chat_profiles`; sam Reload jej nie wykona.

Wspólna macierz `mobile/assets/community_publication_rules.json` określa kafelki
typu ogłoszenia oraz dozwolone i obowiązkowe sekcje. Flutter i API korzystają
z tego samego pliku; backend odrzuca niedozwolone kombinacje i ukryte dane.
Zmiana typu usuwa niepasujące sekcje z wysyłanych danych.

| Rodzaj / typ | Sekcje obowiązkowe |
|---|---|
| Ogłoszenie: reklama lub prezentacja | Brak |
| Ogłoszenie: inwestor lub wydawca | Dokumenty i kontakt |
| Ogłoszenie: poszukiwanie zespołu | Kontakt |
| Ogłoszenie: beta-testerzy | Demo i kontakt |
| Open source: prezentacja, zespół lub beta-testerzy | Jak wyżej oraz repozytorium |

Pozostałe sekcje dobierane są do celu: reklama nie ujawnia historii botów ani
zespołu, rekrutacja udostępnia zespół i technologię, beta-testy demo i changelog,
a prezentacja może pokazać pełną historię pracy.

Przełącznik **Wymuszaj skanowanie** w centrum administratora jest zapisywany w
bazie i audytowany. Domyślnie jest włączony: brak odpowiedzi lokalnego ClamAV
blokuje operację. Przed zapisem skanowane są media Community, załączniki
workspace, obrazy referencyjne, przesyłane PDF-y i materiały botów; media
Community i załączniki workspace/PDF-y są także sprawdzane przed pobraniem, co
obejmuje pliki zapisane podczas wyłączenia ochrony. ClamAV działa w osobnym
kontenerze z automatycznym aktualizowaniem sygnatur, bez publicznego portu;
pliki nie są przekazywane do VirusTotal. Uruchomienie wymaga migracji
`20261109183000_antivirus_settings`, kontenera `clamav` i dostępu do aktualizacji
sygnatur. Wyłączenie ochrony wymaga potwierdzenia; publikacje są wtedy oznaczane
jako niezweryfikowane. Ponowne włączenie nie usuwa istniejących plików: są one
sprawdzane przy kolejnej obsługiwanej próbie pobrania.
Aktualność sygnatur wymaga monitorowania operacyjnego: aplikacja nie sprawdza
jeszcze ich wieku. Nie wszystkie artefakty generowane przez worker AI są skanowane
przed zapisem; nie należy traktować tego mechanizmu jako pełnej ochrony wszystkich
ścieżek danych ani gwarancji wykrycia każdego zagrożenia.

Skanowanie linków wymaga `VIRUSTOTAL_API_KEY` w rzeczywiście używanym pliku środowiska
(`.env.staging` dla stagingu), nie tylko w `.env`. `./Reload` odświeża klucz
oraz `VIRUSTOTAL_REQUESTS_PER_MINUTE` z konfiguracji stagingu bez zmiany
pozostałych parametrów działającego API. Samą konfigurację skanera można też
odświeżyć przez `sudo python3 scripts/vps-control.py refresh-scanner-config`:
operacja przełącza na nowy kontener z tym samym obrazem, bez budowania źródeł
i migracji; pozostałe zmienne działającego API pozostają bez zmian. Brak klucza, błąd, limit lub
niedokończona analiza blokują publikacje, ogłoszenia i komentarze zawierające
linki; wyniki podejrzane również blokują zapis. Dotychczasowe linki nie są
automatycznie ponownie skanowane.

Darmowy klucz jest przeznaczony **wyłącznie do niekomercyjnych testów**:
4 zapytania/minutę i 500/dzień. Produkcja komercyjna wymaga odpowiedniej
licencji/usługi: [warunki VirusTotal](https://docs.virustotal.com/reference/public-vs-premium-api).
Przy wielu zasobach ponów publikację po odnowieniu limitu; gotowe wyniki
są pamiętane przez 30 minut, a rozpoczęte analizy wznawiane. Pamięć podręczna
jest lokalna dla procesu API. Adresy URL przekazywane do VirusTotal mogą ujawniać
prywatne dane w adresie; nie umieszczaj w nich sekretów.
Analiza linku sprawdza jego reputację, a nie każdy plik z zewnętrznego hostingu;
pozytywny wynik nie gwarantuje całkowitego bezpieczeństwa.

### Przygotowana wcześniej wiedza skillów botów

Katalog zawiera wersjonowane, źródłowo poparte przewodniki dla wszystkich
53 skilli w `src/workspace/skill-knowledge/`. Katalog API udostępnia też
odsyłacze do źródeł. Kreator zapisuje rolę i po 1–3 skille HEAD oraz HAND;
nie uruchamia researchu sieciowego. Przewodnik roli
jest składany z zatwierdzonych wymagań i ograniczeń roli, a przewodniki skillów
czytane są lokalnie przy uruchomieniu zadania. Zdalne boty zespołów i lokalny
SDK worker otrzymują te same materiały z wersją i SHA-256; treści repozytorium
pozostają niezaufanym kontekstem. Zwiększaj `botKnowledgeBaseVersion` przy
zmianie przewodników lub zasad pakietów ról.

Szablon bota oraz własne role i skille mogą mieć po 5 załączników (PDF, TXT,
Markdown, CSV, JSON, HTML lub XML; 2 MB na plik i 10 MB łącznie). Serwer
wyodrębnia z nich tekst, zapisuje go w szablonie i dołącza do wiedzy bota lub
wybranego elementu; załączniki są traktowane jako niezaufane materiały
referencyjne. Dokumentacja katalogowa oficjalnych ról i skilli pozostaje częścią
kontekstu bota.

Biblioteka ma sekcje **Boty Oficjalne** i **Boty Społeczności**, bez osobnego
katalogu ról/skilli. Od Pro można tworzyć własne elementy w podoknach kreatora:
10 ról, 10 skilli głowy, 10 skilli ręki i 5 własnych botów na konto. Utworzenie
bota kosztuje 1250 tokenów, z próbkowanym testem wiedzy bez dawnego progu 1000 tokenów API
w cenie. Publiczne szablony można importować; autor otrzymuje od platformy
50 tokenów za każde odrębne, ukończone cudze zadanie. Limity materiałów,
zasady publikacji i metodę oceny opisuje
[docs/bot-quality-metrics.md](docs/bot-quality-metrics.md).

## Aktualne wydanie staging

`staging-roadmap-20261027-r1` działa pod
`https://staging.copilotcontrolcenter.com/`. Root otwiera rzeczywisty panel
API; demonstracja jest dostępna wyłącznie pod `/demo`. Szczegółowy bieżący
status oraz jawne braki są na początku `PROJECT_STATUS.md`.

### Rozbudowa autonomiczna — gałąź robocza, nie wydanie staging

Gałąź `feature/openai-team-orchestration` rozwija istniejący system.
[Audyt, plan i raport zmian](docs/autonomous-team-audit.md) rozróżniają funkcje
wdrożone publicznie od sprawdzonych wyłącznie w izolowanym środowisku.

- **Zespoły AI** są szablonami składu botów: tworzenie zapisuje nazwę,
  opis i wybrane definicje botów, bez repozytorium, dokumentacji, zadań
  ani Road Mapy. **Projekty** łączą szablon zespołu z repozytorium oraz
  rodzajem pracy: tworzeniem albo utrzymaniem aplikacji. W kreatorze można
  wybrać dowolny własny zespół, także przypisany już do innego projektu;
  skład jest kopiowany do nowej instancji bez zmiany zespołu źródłowego.
- Kreator pozwala ręcznie dodawać i edytować etapy Road Mapy na diagramie,
  wpisać główny prompt dokumentacji oraz dodać załączniki projektu przed
  publikacją. Generatory AI pozostają dostępne w tych krokach.
- Dokumentacja, materiały, Road Map, zadania, aktywność botów i ich
  uruchamianie są dostępne w szczegółach projektu. Road Map otwiera diagram;
  lista tasków pojawia się po wybraniu punktu.
  Pozycje punktów i zależności są zapisywane, a postęp pochodzi ze statusów
  rzeczywistych zadań. Przesuwanie zatwierdzonych punktów nie zmienia ich zakresu.
- **Analizuj dokument przez AI** jest dostępne w Road Map projektu. Analiza
  zapisuje konfigurację zespołu bez uruchamiania botów; zakończenie kreatora
  projektu nie tworzy drugiego zespołu.
  OpenAI czyta zapisane materiały i w jednym wywołaniu generuje etapy razem
  ze szczegółowymi taskami, estymatami, kryteriami i zależnościami. Po analizie
  cały plan zapisuje się automatycznie i atomowo, bez drugiego wywołania.
  Planowanie zespołu obsługuje odpowiedzi do 32768 tokenów modelu,
  generowanie dokumentacji projektu do 32768 (tryby 4/12/24 systemów),
  a decyzje lidera do 4096.
  Akcje AI korzystają ze wspólnego portfela tokenów konta.
  Kontekst każdego etapu zawiera podsumowanie jego obecnych tasków,
  wykonawców, kryteriów i zakresów plików. Planista uzupełnia tylko braki,
  nie powiela kompletu backend/web/mobile, a projekt UI/UX oddziela od kodowania.
  Istniejące punkty bez oczekujących ani nowych tasków pozostają w planie
  jako historia; ich powtórzenie przez model nie rozszerza ich ani nie
  wymusza sztucznego dopisywania trzech zadań do historycznego punktu.
  Pierwszy etap to analiza/research, ostatni to testy końcowe zależne od reszty
  planu. Research zleca utworzenie w repo `docs/project/research.md`,
  `architecture.md`, `repository-map.md` i `handoff.md`: źródła, sprawdzone
  ścieżki, technologie, decyzje, pomysły, ryzyka i instrukcje dla następnych botów.
  Sama analiza planująca nie tworzy tych plików i nie uruchamia wykonawców.
  Każdy etap funkcjonalny ma minimum trzy konkretne taski:
  np. projekt UI, backend, frontend/mobile. Istniejące taski wliczają się do pokrycia.
  Model zwraca taski bezpośrednio wewnątrz etapów; `existingTaskId` pozwala
  dopracować istniejący TODO bez tworzenia kopii. Rozpoczęte zadania i historia
  GitHub pozostają chronione. Nie wykonujemy automatycznej płatnej poprawki:
  jedna analiza oznacza jedno wywołanie generujące.
- **Chat z AI** otwiera dymek w lewym dolnym rogu, dostępny na wszystkich
  zakładkach panelu. Bezpłatna wiadomość powitalna wyjaśnia możliwości.
  Jawnie wybrany zespół określa zakres rozmowy; wiadomości i pliki pozwalają
  poprawiać Road Map oraz szczegółowe zadania botów, np. „dodaj Rejestrację
  przed Logowaniem”. Nowe punkty powstają od razu z taskami dla specjalistów.
  Pytania i powitania otrzymują odpowiedź bez modyfikacji projektu (`plan=null`).
  Każda wysłana wiadomość korzysta z jednego płatnego wywołania w istniejącym
  limicie; nie ma automatycznych ponowień. Historia jest zapisana po stronie
  serwera, a minimalizacja zachowuje szkic, załączniki i oczekujące żądanie.
  Ponowienie niepotwierdzonego żądania zachowuje klucz idempotencji i przesłane
  pliki. Przycisk **Edytuj taski AI** usunięto; analiza dokumentów pozostaje
  oddzielnym narzędziem.
- Brak odpowiedniej specjalizacji nie oznacza przypadkowego przydziału:
  task ma `botId: null`, wymaganą rolę i jawne ostrzeżenie o niekompletnym
  zespole. **Poproś lidera o przydział** uruchamia osobną, jawnie opłacaną
  decyzję planisty OpenAI dla wybranego punktu; nie uruchamia botów.
  Decyzja zmienia wyłącznie wykonawcę i informację o przydziale, zachowując
  zakres oraz zależności. Jeśli dostępny wykonawca zastępuje brakującego
  specjalistę, ostrzeżenie o luce kompetencji pozostaje widoczne.
- Planowanie obejmuje cały zakres dokumentów oraz aktualne etapy, taski,
  statusy i zależności. Road Map opisuje funkcjonalne przyrosty (np. Logowanie,
  Panel klienta), a nie pojedynczy zbiorczy etap „Istniejące zadania”.
  Propozycja może rozszerzyć istniejący planowany etap przez `existingMilestoneId`
  i przenieść wskazane w `taskIds` oczekujące taski bez historii wykonania.
  ID i bot pozostają zachowane. Zbyt szeroki oczekujący task można zawęzić
  do jednej funkcji przez `taskRefinements`; poprzednia treść trafia do audytu.
  Pozostały zakres otrzymuje osobne etapy i małe taski w tym samym wywołaniu.
  Starsze analizy dwufazowe pozostają obsługiwane: ich druga faza odsyła
  tylko nowe taski (`milestones=[]` w odpowiedzi modelu);
  zatwierdzony plan pozostaje po stronie serwera. Nie marnuje to limitu
  odpowiedzi na ponowne generowanie opisów etapów i propozycji zawężeń.
  W starszej odpowiedzi etapowej `taskAssignments` ma jeden klucz na każde dozwolone ID
  oczekującego taska. Schemat nie dopuszcza ID rozpoczętych zadań, a jeden task
  nie może zostać przypisany do kilku etapów. Serwer wyprowadza z tej mapy
  `taskIds` i `taskRefinements` zapisanej propozycji.
  Łączone planowanie odtwarza tytuł/opis/termin istniejącego etapu z danych
  serwera zamiast wymagać ich ponownego generowania. Pełne ID i jednoznaczne
  oryginalne klucze z wygenerowanych ID etapów są normalizowane do kluczy
  bieżącego planu. Nieznane i niejednoznaczne odwołania nadal są błędami.
  Pusty techniczny etap jest usuwany, chyba
  że ma historię, zadania lub zależne etapy. Zapisy i przeniesienia są atomowe.
  Zadania ukończone/rozpoczęte oraz zatwierdzone etapy nie są przepisywane.
- Nowe etapy mogą zależeć od istniejących (`existing:<id>`); nowe taski
  wskazują istniejące warunki wejścia w `existingTaskIds`. Etapy i listy
  tasków są uporządkowane według zależności, nie tylko dat dodania.
  Przenoszenie tasków automatycznie przenosi również ich wymagane zależności
  między etapami; serwer uzupełnia pominięte przez model krawędzie i sortuje
  propozycję topologicznie. W planie łączonym również zależności nowych tasków
  wyznaczają brakujące krawędzie między etapami; model nie musi powtarzać tej
  samej relacji bezbłędnie w dwóch miejscach. Cykle są jawnym błędem.
  Nowe taski są również sortowane topologicznie przed zapisem. Rozpoznane ID
  istniejącego taska trafia do `existingTaskIds`, nawet jeśli model umieścił
  je w `dependsOn`; nieznane odwołania i cykle nadal odrzucają cały zapis.
  Odwołanie do klucza zatwierdzonego etapu jest rozwijane na jego istniejące
  i nowe taski, zamiast traktowania nazwy etapu jak ID taska. Dla własnego
  etapu oznacza tylko istniejące taski bazowe, nigdy nowy task zależny od siebie.
  Brak luk daje jawny wynik bez zmian zamiast wymuszania duplikatów.
  Starsze propozycje bez autozapisu nadal wymagają zatwierdzenia.
- Panel „Plan projektu z AI” pokazuje trzy kroki i tylko najnowszą propozycję
  jako aktualny wynik. Starsze analizy są zwiniętą historią bez akcji zapisu;
  API również odrzuca zatwierdzanie i poprawianie zastąpionych propozycji.
  Po autozapisie diagram odświeża się od razu. Punkty diagramu to etapy funkcjonalne;
  przypięte pod nimi mniejsze karty pokazują należące do nich taski i połączenia.
  Przełącznik „Taski pod etapami” pozwala wrócić do samych punktów.
- Pole „Poprawki do planu” tworzy nową propozycję przez płatne wywołanie,
  z poprzednim wynikiem i tekstem uwag. POST analizy przyjmuje opcjonalne
  `instructions` (do 4000 znaków) i `revisionOf` najnowszej zakończonej analizy.
  Nowe poprawki również zapisują pełny wynik automatycznie, w jednej transakcji.
  Zbiorczy etap z oczekującymi taskami nie może dać pozornie udanego wyniku
  bez rozdzielenia ich na etapy funkcjonalne.
- Diagram otwiera się w czytelnej skali, bez pustych marginesów zapisanych
  współrzędnych. Widok z taskami układa etapy pionowo także na desktopie;
  strzałki biegną poza kartami, a redundantne zależności przechodnie nie są
  rysowane drugi raz (pozostają zapisane w danych). Przesuwanie palcem
  nie zmienia ich zapisanych pozycji. Gest szczypania i przyciski regulują
  powiększenie. „Pokaż cały plan” świadomie oddala diagram do pełnego podglądu,
  a „Widok czytelny” przywraca czytelną skalę wybranego etapu.
  Jasne linie łączą kolejne
  punkty, wyróżnione strzałki pokazują zależności. Dostępne są dopasowanie,
  uporządkowanie, wybór etapu z listy, łączenie i dzielenie etapów, zmiana
  kolejności/zależności, edycja opisów/terminów/pól oraz usuwanie z potwierdzeniem.
  Przenoszenie tasków przy łączeniu/dzieleniu jest atomowe z zapisem planu.
- `POST /api/workspace/analyses/:id/approve` wymaga
  `{ "mode": "append", "version": "<sourceVersion>", "confirmed": true }`,
  sesji i CSRF. `replace` zachowuje zatwierdzone etapy i odmawia usunięcia
  etapów mających zadania. Zmiana kontekstu wymaga nowej analizy; powtórzenie
  zatwierdzenia w tym samym trybie nie tworzy duplikatów.
- Task zespołu wskazuje `milestoneId`; ręczny edytor obsługuje
  `estimatedMinutes` (1–10080 lub null) i `acceptanceCriteria`
  (do 10 kryteriów, po 700 znaków). Pierwszy task w pustym planie tworzy
  etap początkowy. Przy istniejącej roadmapie trzeba jawnie wybrać etap.
  Zatwierdzonych zadań nie można edytować, usuwać, resetować ani omijać
  ich blokad przez zmianę zależności.
  Status taska zespołu ustala bot; panel i API nie pozwalają użytkownikowi
  zmienić go ręcznie. Zadania projektowe bez zespołu zachowują dotychczasową obsługę.
  Task bez historii wykonania można przenieść do innego planowanego etapu.
- Addytywna migracja `20261027093000_roadmap_graph_tasks` zachowuje stare
  zadania, wiąże historię z najnowszym istniejącym etapem i umieszcza
  nieprzypisane zadania w etapie „Istniejące zadania”.

### Lider OpenAI, kalendarz i komunikacja — nowy tryb gałęzi roboczej

- Każdy nowy zespół ma automatycznie zaznaczonego, obowiązkowego
  **Lidera Zespołu** korzystającego z OpenAI API. Nie można go odznaczyć, odłączyć, podporządkować
  innemu botowi ani przełączyć na Copilota. Można dobrać do 19 wykonawców.
  Repozytorium i dostęp GitHub są ustawieniem projektu. Botom ani liderowi
  nie przypisuje się osobnych kont; obliczenia AI lidera korzystają z OpenAI API.
  Istniejące zespoły zachowują konfigurację; dla starszych zespołów
  **Podgląd botów → Wykonawczy lider zespołu** nadal pozwala wybrać dostawcę.
  Zespoły tworzy `POST /api/workspace/teams` z `projectId`; członkowie
  wskazują wyłącznie `definitionId`, bez `githubAccountId`.
  Dawny `POST /api/teams` odmawia tworzenia zespołów bez lidera
  błędem `TEAM_PROJECT_REQUIRED`.
  Nowy szablon BuildApp tworzy lidera OpenAI i czterech wykonawców:
  Java Developer, Designer, Frontend Developer i Tester. Nie przepisuje
  istniejących definicji, instancji ani ich promptów.
- Backend wymaga `OPENAI_ANALYSIS_ENABLED=true`, `OPENAI_API_KEY`,
  działającego workera SDK oraz integracji projektu z dostępem
  do repozytorium. Worker używa zaszyfrowanego konta GitHub wybranego
  dla projektu do operacji repozytoryjnych i sesji SDK.
  Integracja projektu zapewnia dostęp do repozytorium,
  ale lider OpenAI nie uruchamia własnej sesji Copilot. Klucze pozostają
  po stronie backendu. Odmowa dostawcy nie jest symulowana jako sukces.
- Start OpenAI konsumuje zaakceptowane taski wybranego etapu, bez
  powielania planu. Etap musi zawierać 1–100 oczekujących zadań wykonawców.
  Zmiana tasków/dependencji podczas startu jest wykrywana pod blokadą bazy.
- Jednocześnie mogą pracować maksymalnie cztery różne boty, pod warunkiem
  spełnienia zależności i jawnych, rozłącznych `fileScopes`.
  Zakresy są względnymi plikami/katalogami bez globów i `..`.
  Pusty zakres oznacza pracę wyłączną. Każdy wykonawca ponownie używa
  `ccc/worker-<teamId>-<botId>`, a integracja odbywa się kolejno do
  `ccc/roadmap-<teamId>-<milestoneId>`, nigdy automatycznie do test/main.
  Rename jest sprawdzany także względem poprzedniej nazwy pliku.
- `.ccc/reports/<taskKey>.json` zawiera wykonane prace, pliki, testy,
  handoff i następne kroki. Panel zapisuje trwałe, deduplikowane wiadomości
  z rzeczywistym PR/SHA oraz weryfikuje pliki, diff i CI niezależnie od
  deklaracji raportu. Lider uruchamia decyzję po zdarzeniu, nie przy każdym
  odświeżeniu. Maksymalnie trzy rundy automatycznych poprawek zadania.
  Utrata wyniku płatnego wywołania zachowuje rezerwację, nie ponawia kosztu.
- **Pełna historia komunikacji** stronicuje wszystkie zapisane wiadomości
  zespołu. `GET /api/workspace/teams/:id/messages?limit=50&before=<id>`
  kontroluje właściciela i kursor. To historia raportów i decyzji aplikacji,
  nie niedostępny wewnętrzny dialog GitHub Copilot.
- **Wprowadź poprawki etapu** zapisuje uwagi właściciela, a lider OpenAI
  w następnym oknie pracy planuje do 20 małych zadań specjalistów (łącznie
  maksymalnie 100 zadań etapu). Zachowuje priorytety, estymaty, kryteria,
  zakresy plików i zależności; prace niezależne mogą ruszyć równolegle.
  Plan i taski zapisują się atomowo, bez duplikatów po restarcie.
  Poprawki używają tych samych gałęzi wykonawców i etapu, unieważniają
  wcześniejszy podgląd, nie zatwierdzają test/main. Brak uprawnień, operacje
  niebezpieczne lub zakres niepasujący do limitu wymagają właściciela.
  Stary lider GitHub zachowuje dotychczasowe zlecenie poprawek.
- **Kalendarz** obsługuje datowane wyjątki i dni wolne w strefie IANA.
  Wyjątek ma `{date:"YYYY-MM-DD", windows:[{start:"09:00",end:"12:00"}]}`;
  puste `windows` oznacza dzień wolny. Koordynator i kolejka zachowują
  stan poza oknem pracy; zamknięcie okna po liczeniu tokenów nie rozpoczyna
  generowania. Już wysłane zadania GitHub nie są anulowane.
- **Panel konta → Tokeny konta i subskrypcja** zastępuje limity USD.
  1 token aplikacji odpowiada 0,001 USD kosztu API (bez marży); nie jest tokenem
  modelu. Koszt każdej akcji AI i saldo prezentujemy w pełnych tokenach,
  zaokrąglając koszt pojedynczej akcji w górę. Saldo i księgę przechowujemy
  w mikro-USD, aby rozliczenie dostawcy zachowało dokładność.
  Nowe i istniejące konta zaczynają z saldem 0. Pakiety testowe:
  Starter 1000, Pro 10000, Business 50000 tokenów na miesiąc UTC.
  Doładowania: 1000 / 5000 / 20000 tokenów. Niewykorzystane saldo nie wygasa.
  Przydział miesiąca jest najwyższym dotąd przydziałem: zmiana pakietu dodaje
  tylko różnicę, a ponowne kliknięcie, anulowanie i powrót nie mnożą tokenów.
  Odnowienie następuje przy pierwszym odczycie/użyciu konta w miesiącu;
  pominięte miesiące nie dają wstecznych przydziałów. Anulowanie zachowuje saldo.
  W panelu konta można od razu przyznać testowe doładowanie lub wybrać testową
  subskrypcję. **To nie checkout ani rzeczywista płatność**; UI i księga
  oznaczają te operacje jako testowe. Przed prawdziwymi płatnościami trzeba wdrożyć operatora
  i przyznawać środki dopiero po zweryfikowanym webhooku.
  `GET /api/workspace/tokens` zwraca saldo, rezerwacje, pakiet i 30 ostatnich
  operacji. POST `/api/workspace/tokens/subscription` przyjmuje `{plan}`
  (`starter`, `pro`, `business` lub `null`), a POST
  `/api/workspace/tokens/topups` — `{tokens, requestKey}` (UUID).

  Zapisy wymagają sesji/CSRF. Doładowania są idempotentne per konto/UUID.
  Stare POST `/api/workspace/costs/openai-policy` zwraca 410; zapisane limity
  kategorii i kontekstu nie sterują już nowymi akcjami.
  Wdrożenie wymaga migracji `20261029070000_account_tokens`, ponownego
  wygenerowania Prisma i wspólnego wdrożenia API oraz Fluttera.
  Analizy zatwierdzone przed migracją zachowują poprzednie rezerwacje kosztów;
  nie obciążają portfela wstecz.
- Dobór modelu (`src/ai/model-router.ts`, katalog i ceny w `src/ai/models.ts`):
  każde zadanie AI ma rodzaj (`triage`, `specification`, `chapter`, `review`,
  `repair`, `visuals`, `leader`, `team_tasks`, `repository_context`,
  `assistant`, `diagnostic`) i złożoność 1–5, a router wybiera najtańszy model
  z poziomu, który ją obsłuży: ekonomiczny `gpt-6-luna`, standardowy
  `gpt-5.4-mini-2026-03-17` (domyślny), zaawansowany `gpt-6.1-terra` i premium
  `gpt-6.1-sol`. Model `gpt-5.4-2026-03-05` nie ma poziomu: służy jako sufit
  rezerwacji i do rozliczania starszych zadań. Model odrzucony przez dostawcę
  przed wykonaniem zadania (403/404) jest pomijany przez 15 minut, a zlecenie
  przejmuje następny kandydat bez opłaty. Każda odpowiedź jest wyceniana
  stawkami modelu, który ją zrealizował, więc zadanie wielomodelowe sumuje
  koszty poszczególnych etapów.
  - Dokumentacja projektu: po analizie ankiety najtańszy model ocenia
    złożoność każdego rozdziału i wskazuje motyw graficzny (etap `triage`,
    jedno wywołanie); rozdziały, recenzje, poprawki i wizualia dostają model
    odpowiedni do złożoności, a zbyt słaba odpowiedź tańszego modelu jest
    jednorazowo powtarzana na wyższym poziomie. Log generatora podaje model i
    złożoność każdego etapu.
  - Lider i zadania zespołu: złożoność liczona lokalnie, bez wywołania AI, z
    rozmiaru kontekstu i liczby botów; operacje lidera mają minimum (przydział
    — 1, przegląd — 2, korekta po uwagach właściciela — 3). Większe zespoły
    dostają więc mocniejszy model i wyższą rezerwację tokenów. Asystent i
    diagnostyka używają modelu standardowego.
  Decyzje lidera mają dodatkowy limit 64 tys. tokenów wejścia i 4096 wyjścia.
  Katalog modeli i standardowe stawki sprawdzono 10.11.2026 w
  [katalogu dostawcy](https://developers.openai.com/api/docs/models)
  i [cenniku](https://developers.openai.com/api/docs/pricing); snapshoty GPT-5.4 w
  [dokumentacji modeli](https://developers.openai.com/api/docs/models/gpt-5.4)
  i [GPT-5.4 mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini).
  Obecność w katalogu nie oznacza dostępności dla danego klucza API;
  weryfikacja bez płatnych wywołań nie potwierdza jakości odpowiedzi modelu.

### Rozmowa z asystentem i historia kosztów

`POST /api/workspace/assistant/chat` najpierw przeszukuje lokalne FAQ. Dopiero
przy braku odpowiedzi wycenia faktyczny kontekst wiadomości i historii.
FAQ pozostaje bezpłatne, ale odpowiedź modelu wymaga potwierdzenia podpisanej
wyceny i pobiera z portfela koszt rzeczywistego zużycia (z uwzględnieniem cache).
Usunięto dawne dzienne/godzinowe limity kosztów i liczby pytań; ochronny
rate limit HTTP pozostaje. Asystent bez narzędzi obsługuje do 32768 tokenów
wejścia i 2048 wyjścia. Nieznany koszt zachowuje rezerwację; ten sam podpis
nie uruchamia drugiego płatnego wywołania.

Płatna zmiana Road Mapy lub zadań rozpoczyna się dopiero po wybraniu akcji i pokazaniu
w czacie wyceny oraz przycisków potwierdzenia/odrzucenia. Usunięto limit
0,05 USD i osobne, małe okno kontekstu chatu planującego; obowiązuje
zatwierdzona rezerwacja, saldo oraz techniczne okno modelu.
Pozostałe zmiany botów, ról i skilli nadal wykonuje się w ich sekcjach aplikacji.

Panel konta → **Historia kosztów tokenów** pokazuje koszt każdej operacji,
opłaty katalogowe botów, tokeny modelu wejścia/wyjścia/cache, rezerwacje i status.
`GET /api/workspace/tokens/usage` udostępnia stronicowanie po `before` i
`beforeId` (kursor `next`), z izolacją kont. Historyczne koszty sprzed portfela
są oznaczone osobno i nie powodują ponownego obciążenia.

### Kompilacja w nowym trybie

**Kompiluj / Sprawdź aplikację** uruchamia wyłącznie istniejący workflow
GitHub Actions. Panel rozpoznaje technologie i manifesty z dokładnego SHA,
nie wykonuje kodu repozytorium na swoim VPS. Dla trybu OpenAI workflow
`.github/workflows/ccc-preview.yml` musi:

1. Reagować na push do `ccc/roadmap-**` i gałęzi testowej projektu,
   także na zapis `.ccc/preview-request.json`.
2. Jawnie ograniczać `permissions`; `write` jest dopuszczony tylko dla
   `pages`, `id-token` i `deployments`. Token nie służy do push/merge main.
3. Mieć najwyżej 10 zadań, każde z `timeout-minutes: 1–30` i statycznym
   GitHub-hosted runnerem (`ubuntu-latest`, `ubuntu-24.04`, `ubuntu-22.04`,
   `windows-latest` lub `macos-latest`). Self-hosted, dynamiczne i reusable
   jobs nie spełniają tego ograniczonego kontraktu.
4. Osobno raportować zadania o nazwach `ccc-build`, `ccc-tests`,
   `ccc-runtime`: rzeczywista kompilacja, testy automatyczne i test
   uruchomienia. Brak/skipped nie jest sukcesem.
5. Publikować deployment `ccc-preview` z publicznym adresem HTTPS
   dla bieżącego SHA; artefakt sam w sobie nie jest działającą aplikacją.

**Konfiguracja, testy i artefakty** odczytuje wyniki i linki do logów
oraz artefaktów w GitHub Actions. Wyniki dotyczą wskazanego SHA; panel
nie deklaruje, że nazwa zadania zastępuje niezależny audyt jego poleceń.
`GET /api/workspace/teams/:id/execution/build` nie uruchamia kodu.
**Przekaż naprawę kompilacji liderowi** wymaga potwierdzenia, tworzy
atomowo jedno zadanie na raport/SHA i pozwala najwyżej na trzy rundy
napraw etapu. Zatwierdzony etap nie jest przepisywany.

Migracja `20261027100000_openai_runtime_messages` jest addytywna.
Nowego zakresu nie oznaczamy jako wdrożonego, dopóki nie przejdzie
weryfikacji docelowego środowiska oraz publikacji kodu.

### Road Map i praca całego zespołu — tryb GitHub

1. **Projekty → projekt → Road Map i zadania → Dodaj etap**: diagram etapów, zakres,
   termin oraz własne pola tekstowe JSON. Etapy można edytować i przestawiać.
   Zatwierdzone etapy są niezmienne; edycja planu podczas koordynacji jest
   blokowana, aby nie zmienić zakresu już wysłanych zadań.
2. Wybierz punkt diagramu i **Start zespołu**. Wymagany jest jeden
   lider na szczycie hierarchii. Lider przygotowuje szczegółowe zadania,
   przypisania i zależności w `.ccc/team-plan.json`; serwer uruchamia wskazane
   boty sekwencyjnie i zleca liderowi review każdego przyrostu.
3. Cały etap, łącznie z liderem, używa jednej gałęzi
   `ccc/roadmap-<teamId>-<milestoneId>` i jednego PR do `ccc/test-<projectId>`.
   Dokumentacja i `.ccc/handoffs/<taskKey>.md` są wspólne dla kolejnych botów.
   Odbiór pojedynczego zadania nie scala PR ani nie zatwierdza całego etapu.
4. **Kompiluj bieżącą aplikację** zleca rzeczywisty build aplikacji z repozytorium
   przez GitHub Actions, nie lokalny build na VPS panelu. Pierwsze zadanie
   lidera przygotowuje `.github/workflows/ccc-preview.yml`: trigger `push` dla
   gałęzi testowej i `ccc/roadmap-**`, testy, build oraz deployment
   `ccc-preview` z publicznym `environment_url` HTTPS dla bieżącego SHA.
   Panel zapisuje `.ccc/preview-request.json`, sprawdza zakończony workflow
   i deployment, a dopiero potem udostępnia **Otwórz aplikację do testów**.
   Dla Pages może włączyć publikację Actions; full-stack wymaga prawdziwego
   runtime i uprawnień, a nie statycznej atrapy backendu.
5. Po wszystkich zadaniach dostępne są **Zatwierdź cały etap** (merge na test
   z weryfikacją SHA i CI) albo **Wprowadź poprawki etapu** (zadanie lidera
   na tej samej gałęzi). Main wymaga osobnego potwierdzenia właściciela,
   zatwierdzonych wszystkich etapów i udanego podglądu aktualnego test SHA,
   zintegrowanego z niezmienioną bazą main.

Koordynator działa na serwerze co 15 sekund także po zamknięciu przeglądarki.
Diagram, dziennik i paski zadań/botów odświeżają się co 15 sekund w widoku.
GitHub nie podaje procentu wewnątrz zadania: aktywne zadanie ma wskaźnik
nieokreślony, a postęp bota to liczba ukończonych zadań / przydzielonych.
Brak uprawnień, sekretów, nowe koszty i niebezpieczne operacje blokują etap;
akceptacja na końcu nie jest zgodą na ich wcześniejsze wykonanie.

Stan i dzierżawy są trwałe w PostgreSQL. Przy **Starcie zespołu** system
automatycznie uzgadnia niepotwierdzoną wysyłkę: wznawia dokładnie znalezione
zadanie, a brak zadania ponawia wyłącznie po 10 minutach, gdy nie ma PR,
gałąź nie zawiera własnych commitów, a zadanie Road Map się nie zmieniło.
Niepewne planowanie, przegląd i scalanie nie są ponawiane; niejednoznaczny
stan pozostaje zablokowany. **Sprawdź zadanie na GitHub** jest ręczną opcją
awaryjną. Zatrzymanie koordynacji nie anuluje już wysłanej sesji. Ręczne
starty/statusy są zablokowane podczas koordynacji.

API: `GET|PUT /api/workspace/teams/:id/roadmap`,
`GET /api/workspace/teams/:id/execution`,
`POST /api/workspace/teams/:id/execution/{start,approve-milestone,revise-milestone,preview,release,stop,resume,reconcile}`.
Mutacje wymagają sesji i CSRF. Road Map używa wersji `Team.updatedAt`.
Migracja `20261027001000_team_execution` dodaje roadmapę i trwałe wykonania.
Rzeczywiste wykonanie aplikacji użytkownika wymaga skonfigurowanego centralnego
klucza OpenRouter na workerze oraz oddzielnego sprawdzenia wyników i testów
konkretnego zadania.

### Panel i wykonawcy Copilot SDK

Konfiguracja krok po kroku: [Copilot SDK — konfiguracja](docs/copilot-sdk-konfiguracja.md).
Bot należy do projektu (`projectId`), nie konta GitHub. Lider i wykonawcy
korzystają z centralnego OpenRouter; wykonawcy nie wymagają subskrypcji Copilot.

- Pulpit ponownie zawiera kafelki botów, otwartych/zakończonych zadań,
  oczekujących akceptacji i przejście do kosztów. Nieznane faktury i salda
  nie są zastępowane fikcyjnymi kwotami.
- **Projekty → Dodaj projekt** zapisuje repozytorium, rodzaj pracy i wybrany
  szablon zespołu. Przypisanie tworzy instancje botów dla repozytorium projektu;
  samo zapisanie projektu nie uruchamia agentów.
- **Zadania → wykonanie SDK** zapisuje trwały `TaskRun`. Worker wykonuje
  rzeczywistą sesję Copilot SDK z narzędziami odizolowanego kontenera.
  Podgląd obejmuje pliki, testy i zdarzenia. Po zatwierdzeniu wyniku backend
  automatycznie publikuje zmiany na osobnej gałęzi; przy błędzie można ponowić
  publikację. Utworzenie PR wymaga osobnego kroku. Main nie jest scalany automatycznie.
  Wymagane są flaga wykonania, świeży heartbeat, centralny klucz OpenRouter
  oraz dostęp integracji projektu do repozytorium — nie GitHub Agent Tasks API.
- **Zespoły AI → Podgląd botów** pokazuje kafelki botów i statystyki składu
  zespołu, bez zadań i repozytorium. Podgląd pracy, aktywne zadania, Road Mapę
  oraz uruchamianie botów otwiera się w szczegółach projektu. Aktywne
  etapy odświeżane są co 15 sekund tylko przy otwartym podglądzie projektu.
  Dialog pokazuje szczegółowy prompt, metadane sesji i powiązany PR.
- W starszym trybie ręcznym każdy bot używa jednej gałęzi `ccc/bot-<id>` przekazanej jako
  `head_ref`. Kolejny etap wymaga zatwierdzenia poprzedniego oraz zamknięcia
  lub scalenia poprzedniego PR. Tryb ręczny nie resetuje gałęzi ani nie wykonuje merge;
  koordynacja Road Map korzysta z osobnego przepływu opisanego powyżej.
- Analiza AI rozbija wymagania na testowalne przyrosty z krokami, kryteriami
  odbioru i weryfikacją. Zapisuje zależności między zadaniami oraz kolejność
  zadań tej samej instancji; odrzuca cykle, nieznane klucze i zbyt długie prompty.
- Sesja SDK zapisuje zdarzenia i wynik do przeglądu. Gotowość wyniku i akceptacja
  zapisują wiadomość bota oraz powiadomienie. Samodzielny etap po akceptacji
  otrzymuje `APPROVED`, a zadanie `COMPLETED`. W koordynowanym zespole nadal
  obowiązują bramki lidera, CI i integracji.
- Otwarcie dialogu tylko odczytuje stan. Dopiero jawny start zapisuje snapshot
  zadania jako etap; późniejsze zmiany dodawaj jako nowe zadanie. Historia
  zgłoszonego zadania nie może być usunięta/przepisana. Weryfikowane są
  zależności, zatwierdzenie poprzedniego etapu, harmonogram bota i budżet.
- **GitHub i PR** pobiera PR z wybranego konta/repozytorium, stronicuje listę,
  pokazuje diff, komentarze i CI dla konkretnego SHA, pozwala utworzyć draft
  lub wysłać komentarz. Nie wykonuje merge. Częściowy raport jest oznaczony.
  Repozytoria tylko do odczytu są dostępne do przeglądania; GitHub egzekwuje
  prawa zapisu dla mutacji.
- W szczegółach PR można powiązać go z własnym etapem tego samego konta
  i repozytorium oraz przejść do istniejącego review/testu manualnego.
  Powiązanie nie zatwierdza etapu. Zielone CI i test manualny muszą dotyczyć
  aktualnego SHA. Dopiero zatwierdzenie etapu kończy powiązane zadanie.
- **Koszty i kredyty** ma osobne wskaźniki kołowe i paski każdego konta/pakietu.
  Brak raportu jest oznaczony, nie pokazywany jako zero. Odczyt metadanych SDK
  nie uruchamia bota i nie dowodzi poprawnego wykonania zadania SDK. Zapisany limit
  dopłat nie zmienia limitu rozliczeniowego GitHuba.
- **Ustawienia** zawierają katalog integracji z filtrowaniem, konta GitHub,
  serwer/MCP, automatyzacje i bezpieczeństwo. Sprawdzenia obsługiwanych usług
  są jawne i nie wykonują płatnego wywołania. Niezaimplementowane adaptery
  (np. Blender, S3, Slack) są oznaczone jako niedostępne; nie pozorujemy
  połączenia ani nie zbieramy nieużywanych kluczy.

Nowe API: `GET /api/workspace/settings`,
`POST /api/workspace/settings/integrations/:id/test`,
`POST /api/workspace/templates/construction`,
`GET|POST /api/workspace/tasks/:id/agent-stage`,
`GET|POST /api/workspace/github/pulls`,
`GET /api/workspace/github/pulls/:number`,
`POST /api/workspace/github/pulls/:number/comments` i
`POST /api/workspace/github/pulls/:number/link-stage`.
Trasy PR wymagają query `accountId` i `repository`; mutacje sesji i CSRF.
Migracja `20261026220000_remote_project_tasks` wiąże zadanie z etapem.
`POST /api/workspace/tasks/:id/runs` uruchamia SDK przy włączonej fladze
i gotowym workerze. `GET /api/workspace/runs?taskId=...` zwraca historię,
a `/api/workspace/runs/:id/{approve,reject,cancel,push,pull-request}` obsługuje
przegląd i publikację. Bot tworzy się przez `/api/bots` z `projectId`.

Starszy provider Agent Tasks pozostaje wyłącznie dla zgodności historycznej;
domyślną ścieżką wykonawczą jest SDK.

Po zapisaniu zmian w lokalnym commicie publikacja odbywa się na istniejącą
gałąź, bez wymuszania nadpisania historii:

```bash
cd /home/ubuntu/copilot-control-center
git push -u origin feature/github-agent-tasks
```

Jeżeli Git w terminalu SSH nie może zapytać o poświadczenia:

```bash
GIT_ASKPASS= SSH_ASKPASS= GIT_TERMINAL_PROMPT=1 \
  git -c core.askPass= push -u origin feature/github-agent-tasks
```

Dla zdalnego HTTPS podaj login GitHub, a jako hasło token z dostępem do
tego repozytorium i prawem zapisu kodu (nie hasło konta GitHub).
Nie wpisuj tokenu do URL, kodu, plików śledzonych ani rozmowy.
Alternatywą jest skonfigurowany klucz SSH z prawem zapisu.
Autoryzacja konta w aplikacji nie nadaje uprawnień programowi Git na VPS.
Push publikuje kod; staging wdrażany jest osobno, nie automatycznie przez Git.

## Zasoby VPS i pięć botów SDK

Modele działają przez centralnego dostawcę OpenRouter, natomiast narzędzia,
pliki i testy SDK wykonuje izolowany worker. Runner obsługuje jedno zadanie naraz; poniższe
szacunki nie są deklaracją równoległego uruchomienia pięciu botów.

Poniższe wartości są szacunkiem do planowania, nie wynikiem testu obciążenia
pięciu wykonawców. Modele Copilot/OpenAI działają u dostawców, a VPS utrzymuje
panel, bazę, procesy SDK, checkouty, zależności oraz kompilacje/testy.

| Scenariusz | CPU | RAM | Dysk SSD/NVMe |
| --- | --- | --- | --- |
| 5 skonfigurowanych botów, praca pojedynczo w kolejce | 4 vCPU | 8 GB | 100 GB |
| 5 równoległych lekkich zadań Node/Python/Go/static | 8 vCPU | 32 GB | 250 GB |
| 5 równoległych zadań z Flutter Web, przeglądarką, CI/preview | 16 vCPU | 64 GB | 500 GB |

Zalecane są stabilne CPU bez agresywnego współdzielenia, Linux x86_64, Docker
Engine i Compose, łącze 1 Gb/s oraz kopie zapasowe poza VPS. Rezerwuj co
najmniej 20% wolnego dysku, limituj logi/cache i rotuj obrazy. Swap 4–8 GB
może chronić przed krótkimi skokami pamięci, ale nie zastępuje RAM ani nie
gwarantuje ukończenia buildów. Buildy warto przenieść na osobnego runnera.

Punkt startowy dla lekkiego zadania: sandbox 1 vCPU i 2–3 GB RAM, osobny
checkout/wolumen, limity czasu/procesów/dysku; dla Fluttera lub przeglądarki
zwykle potrzeba 4–8 GB i 2 vCPU na aktywne zadanie. Wymagania zależą od
repozytorium i testów. Współbieżność musi być kontrolowana przez kolejkę;
sama zmiana parametrów VPS nie uruchomi pięciu sesji w aplikacji.

Obecny host ma 2 vCPU, około 4 GB RAM i 38 GB dysku. Służy do stagingu;
nie jest przeznaczony do pięciu równoległych buildów. Wykonawca SDK pracuje
pojedynczo; wielobotowego testu obciążenia nie wykonano.

Warunkiem pełnego testu end-to-end, oprócz zasobów, są: wdrożony wykonawca
SDK i sandboxy dla wybranych technologii, kontrolowana instalacja zależności,
autoryzowane konta GitHub z dostępem do repozytorium, centralny klucz OpenRouter,
poprawny OAuth callback, dostęp do usług dostawców,
CI/preview oraz jawne zatwierdzenie zmian przed pushem/PR. Test powinien
objąć zadanie z przeglądarki, rzeczywistą edycję i testy w sandboxie, zapis
logów/diffu, odrzucenie lub zatwierdzenie, push, PR, CI dla tego samego SHA,
izolację pięciu botów oraz zachowanie po timeout/restart/anulowaniu.
Większy VPS nie gwarantuje przejścia tych scenariuszy bez implementacji
i weryfikacji brakujących elementów. Android wymaga dodatkowo Android SDK;
buildy iOS wymagają runnera macOS i podpisywania Apple.

## Podłączanie nowego UI do backendu

Publiczne `/` otwiera panel `/workspace`. Tylko `/demo` pokazuje lokalny prototyp
opisany w `mobile/README.md`.
Panel `/workspace` używa tego samego motywu i układu, ale wymaga zweryfikowanej
sesji i pokazuje wyłącznie własne dane API. Nie oznacza to jeszcze gotowej
obsługi sesji botów. Analiza OpenAI jest osobną, jawnie włączaną funkcją.
Kliknięcie nicku w panelu konta otwiera `/profile`, gdzie można zmienić nick,
adres e-mail logowania i opis oraz ustawić awatar z pliku PNG/JPG/WebP (do
350 KB) lub bezpiecznego linku HTTPS. Ekran pokazuje prywatny podgląd karty
twórcy, prywatne portfolio projektów, statystyki postępu oraz odznaki
naliczane za rzeczywistą aktywność: 39 poziomów w ośmiu ścieżkach z rangami
od brązu do legendy. Profil nie jest jeszcze publicznie
udostępniany; karta twórcy przygotowuje się pod przyszłe centrum społeczności.

Osobny ekran `/connect` podłącza rzeczywiste logowanie/rejestrację i autoryzację
konta GitHub. Callback `/auth/complete` wraca do tego ekranu, a nie do starego
dashboardu. Nie uruchamia agentów ani nie pokazuje przykładowych botów.
Główny interfejs korzysta z API; połączenie konta nie oznacza zakończenia
integracji wszystkich zakładek. Ekran `/workspace` podłącza:

- własne definicje botów, jawne szablony i łączenie ról;
- projekty, wspólny opis/kontekst, wszystkie zadania projektu (również starsze
  zadania bez zespołu), wersjonowane PDF oraz dowolne załączniki;
- rzeczywiste konta i repozytoria GitHub, wraz ze stronicowaniem i blokadą
  repozytoriów tylko do odczytu;
- tworzenie zespołów z wyborem konta dla każdego bota i planem tasków,
  dodawanie/odłączanie instancji, przypisania, priorytety i statusy zadań;
- edytowalny graf współpracy w podglądzie zespołu, z jawnym zapisem i kontrolą
  konfliktu wersji;
- koszty własnych analiz OpenAI, zapisywaną politykę dopłat SDK i rzeczywisty
  odczyt limitów podłączonych kont GitHub, bez uruchamiania botów; prognoza
  kredytów do końca miesiąca i na kolejny miesiąc wykorzystuje rzeczywiste
  rozliczone koszty z pełnych dni w ostatnich 30 dniach, od pierwszej obserwacji,
  wraz z przestojami. Nie ekstrapoluje krótkiego wywołania AI na ciągłą pracę.
  Przy włączonym harmonogramie koszt dzielimy przez godziny dostępności
  w okresie obserwacji i mnożymy przez przyszłe godziny dostępności;
  obie części używają aktualnie zapisanego harmonogramu (strefa IANA, DST,
  wyjątki i ustawienia zespołu). Bez harmonogramu stosujemy tempo dzienne,
  nie 24 h pracy/dobę. Godziny prognozy są szacunkiem aktywności AI, nie
  zaplanowanym czasem pracy. Nowe zespoły nie pożyczają stawek; brak pełnych
  dni obserwacji jest jawnie nieznany. Akcje ręczne mają osobny trend.
  Granice obliczeń są stałe przez dzień UTC, a już rozliczone dzisiaj koszty
  odejmujemy od przewidywanego zużycia, żeby nie liczyć ich podwójnie.
  Samo odświeżenie bez nowych danych nie zmienia prognozy. Próbka nie jest
  gwarancją przyszłego rachunku i nie obejmuje niezmierzonych opłat GitHub/SDK.
  Regresje modelu: `npm run test:costs:forecast`;
- zakładka „Kredyty i koszty” pokazuje tokeny zarobione dzisiaj i w bieżącym
  miesiącu oraz przełączany wykres dni miesiąca / ostatnich sześciu miesięcy
  (UTC). Źródłem są wyłącznie zaksięgowane wpisy `BOT_USAGE_REWARD` należące
  do użytkownika, bez limitu ostatnich operacji portfela, doładowań i subskrypcji.
  Dni bez nagród mają 0; brak odpowiedzi serwera jest oznaczony jako niedostępny.
  Nagrody są już w saldzie portfela testowego, nie stanowią wypłaty pieniężnej.
  Testy agregacji: `npm run test:costs:earnings`;
- kalendarz rzeczywistych instancji z domyślnym harmonogramem i osobnymi
  ustawieniami dla każdego zespołu, strefą IANA, dniami tygodnia i wyjątkami.
  Widok tygodnia pokazuje wyłącznie zapisane harmonogramy, a nie niewysłane
  zmiany formularza. Nie ma jeszcze automatycznego start/stop SDK.

W kreatorze niezapisane pliki pozostają wybrane po zmianie kroku, a zapis
zespołu wymaga ich wysłania lub usunięcia z planu. Błąd odświeżenia zachowuje
ostatnie dane i otwarty formularz, pokazując jawny komunikat.
Pozostałe ekrany panelu API są oznaczone jako niepodłączone, bez danych demo.
Żaden z powyższych zapisów nie uruchamia SDK, nie wykonuje pusha ani PR.
Model i trasy `TaskRun` są przygotowane do następnego przyrostu. Do czasu
wdrożenia wykonawcy start zwraca jawne `503 SDK_EXECUTION_UNAVAILABLE`, bez
dodawania zadania do nieobsługiwanej kolejki; `workspace.sdkExecution=false`.

- Jeden projekt może mieć wiele zespołów. Repozytorium, opis zadania, kontekst
  i materiały są współdzielone przez zespoły projektu.
- `BotDefinition` przechowuje własną rolę i prompt. Dodanie roli do zespołu
  tworzy osobną instancję `Bot` z wybranym kontem GitHub. Edycja definicji nie
  zmienia promptu istniejącej instancji.
- `GET /api/workspace` zwraca własne definicje, projekty, zespoły, instancje,
  zadania z przypisaniem i priorytetem, pliki oraz harmonogramy. Nie zwraca
  tokenów GitHub ani zaszyfrowanej zawartości plików.
- `POST /api/bot-definitions` i `PATCH /api/bot-definitions/:id` zapisują szablony
  botów. Tworzenie wymaga UUID `requestKey`; komponenty zapisuje
  `POST /api/custom-bot-elements`, a publikację zmienia
  `POST /api/bot-definitions/:id/publication`. `GET /api/community-bots`
  listuje publiczne boty, a `POST /api/community-bots/:id/import` importuje
  niezmienny szablon. Dawne generowanie całego katalogu przez użytkownika
  (`skill-coverage`) jest wyłączone, aby nie omijało limitów i opłat.
  Projekty tworzy się przez `POST /api/workspace/projects`, a ich opis,
  brief i kontekst edytuje przez `PATCH /api/workspace/projects/:id`.
- `POST /api/workspace/teams` tworzy zespół, jego instancje oraz opcjonalną listę
  planowanych zadań atomowo. Uprawnienia każdego konta do repozytorium są
  weryfikowane na GitHubie; nie jest to jeszcze weryfikacja dostępu do Copilot.
  Repozytorium projektu z zespołami nie może być zmienione starym endpointem.
- Członków dodaje/usuwa się przez `/api/workspace/teams/:id/members`.
  Usunięcie wymaga bezczynnego bota i wcześniejszego przepisania/usunięcia jego
  zadań. Historia instancji pozostaje w bazie. Stare API przypinania globalnych
  botów nie może współdzielić tych instancji między zespołami.
- Hierarchia używa identyfikatorów członkostw i wymaga kompletnej listy członków
  oraz aktualnego `updatedAt`. Cykle, obcy członkowie i nieaktualne wersje są
  odrzucane.
- Dowolne pliki przesyła się jako `application/octet-stream` z query
  `filename` na `/api/workspace/projects/:id/files`,
  `/api/workspace/messages/:id/files` lub `/api/workspace/revisions/:id/files`.
  Obowiązuje 10 MB na pojedynczy plik, bez łącznego limitu kolekcji. Treść jest szyfrowana
  AES-256-GCM, a pobieranie sprawdza rozmiar i SHA-256.
- Rozmowy pod `/api/workspace/bots/:id/messages` są na razie zapisanymi szkicami
  `DRAFT`: nie są wysyłane do modelu i nie produkują sztucznych odpowiedzi.
  Każda instancja ma osobną historię. Harmonogram
  `/api/workspace/bots/:id/schedule` używa strefy IANA oraz dni ISO 1–7
  (poniedziałek–niedziela); zapis nie uruchamia automatycznie bota.
- „Do poprawek” wymaga tekstowych instrukcji. Odpowiedź zawiera `transitionId`
  do dodania plików; po wznowieniu etapu nie można zmieniać tych załączników.
  Instancje z definicji są blokowane w starym endpointcie uruchamiania Agent
  Tasks API — nie wolno przedstawiać go jako wykonania przez Copilot SDK.

Migracja `20261026130000_workspace_bot_instances` jest addytywna: stare
zespoły/boty bez powiązania z projektem/definicją nadal są obsługiwane.
Przed zastosowaniem na stagingu należy wykonać zweryfikowany backup.

`npm test` obejmuje regresje API i walidację hierarchii. Oddzielny
`npm run test:workspace` wymaga zależności obu pakietów (`npm ci --ignore-scripts`
oraz `npm --prefix sdk-worker ci --ignore-scripts`), `WORKSPACE_TEST_DATABASE_URL`, wykonanych migracji
i jednorazowego PostgreSQL dostępnego wewnątrz izolowanej sieci Docker jako
`workspace-db`, z bazą `workspace_integration`. Test odmawia pracy pod innym
adresem. Używa fikcyjnych odpowiedzi GitHub, nie uruchamia agentów i sprawdza
rzeczywisty zapis, restart backendu, izolację kont, limity plików, rozmowy,
poprawki oraz harmonogramy. Testy AI korzystają wyłącznie z syntetycznych
materiałów i fikcyjnego dostawcy, bez płatnych wywołań.
`npm run test:tokens` uruchamia jednostkowe testy przelicznika i podpisów wycen.
`npm run test:tokens:integration` sprawdza portfel, przydziały, idempotencję,
równoległe rezerwacje i potwierdzanie kosztów na tej samej jednorazowej bazie.
Ten scenariusz należy też do `test:workspace`.
Skrypty backendowe uruchamiają TypeScript przez `tsx`, więc nie zależą od
opcjonalnej obsługi strip-types w kompilacji Node.

### Analiza materiałów przez OpenAI

Przycisk „Wyczyść Road Map” usuwa wszystkie punkty zespołu oraz niezaczęte taski
bez historii wykonania. Zachowuje rozpoczęte/zakończone taski, taski powiązane
z GitHub lub historią koordynacji i ich wymagane zależności; odłącza je od punktów.
Nie zmienia danych innych zespołów. Operacja wymaga potwierdzenia i aktualnej
wersji planu (`POST /api/workspace/teams/:id/roadmap/clear`, `version`, `confirmed: true`),
jest blokowana przez aktywne wykonania/analizy i zapisuje audyt poprzedniego planu.

Nowa pełna analiza dokumentów najpierw czyści plan w tej samej transakcji co
rezerwacja pojedynczej akcji (`resetRoadmap: true`, `roadmapVersion`).
Nieudana rezerwacja cofa czyszczenie; błąd późniejszego generowania AI pozostawia
plan pusty, zgodnie z komunikatem potwierdzenia. Idempotentne ponowienie żądania
nie czyści planu po raz drugi. Chat, edycja pojedynczego etapu, korekty i samo
otwarcie/anulowanie okna analizy nie czyszczą całego planu.

Schemat kompletnego planu używa jednego formatu etapu z polem `kind` i wspólnej
definicji taska. Zależne od typu etapu minima zadań, zachowanie historii,
zależności i pokrycie funkcji waliduje serwer przed atomowym zapisem, zamiast
tworzyć nakładające się warianty `anyOf` dla każdego istniejącego etapu.
Odpowiedź `incomplete/max_output_tokens` z zerowym wejściem i wyjściem oznacza
`OPENAI_SCHEMA_REJECTED`, nie wyczerpanie limitu USD ani tokenów odpowiedzi.
Rzeczywiste obcięcie wygenerowanej odpowiedzi pozostaje `OPENAI_OUTPUT_LIMIT`
i jest rozliczane według zużycia. Starsze zerowe próby otrzymują poprawne
wyjaśnienie w API bez kasowania historii. Chat zwija poprzednie nieudane próby;
najnowszy błąd pozostaje widoczny, a historia nie blokuje nowych wiadomości.

Chat obsługuje wstawianie punktu pomiędzy wskazanymi punktami Road Map wraz
z określoną liczbą podtasków. Zachowuje ID istniejących prac i zależności,
a prośby potocznym językiem (np. „po Analiza Projektu dodaj test z 2 taskami”)
interpretuje względem aktualnego planu bez wymagania ID. Zmiany istniejącej
Road Map są przyrostowe: dopuszczają także 1 lub 2 taski i nie wymagają ponownego
generowania researchu, testów końcowych ani opisów pozostałych prac.
Pełna analiza dokumentów zachowuje osobne wymagania kompletności.
Powtarzające się robocze nazwy rozróżnia numerami. Rozwinięcie zależności
od etapu nie dodaje ponownie używanemu taskowi zależności od samego siebie.
Odwołania do ponownie używanych zadań uwzględniają ich bieżące klucze i
wcześniejsze warunki wejścia. Serwer sprawdza cały zapisany graf zadań przed
zatwierdzeniem transakcji; jawne cykle nadal odrzucają całą zmianę.

Analiza zespołu dołącza do promptu do sześciu lokalnie wyszukanych fragmentów
z aktualnych wersji dokumentów PDF projektu. Ranking BM25 z normalizacją
polskich odmian ogranicza powtórzenia z jednego pliku; każdy fragment zachowuje
ID dokumentu, nazwę, wersję, stronę i zakres znaków. To lokalny retrieval bez
zewnętrznego indeksu wektorowego ani dodatkowego wywołania AI. Pełne dokumenty
pozostają źródłem nadrzędnym, a znalezione fragmenty są niezaufanym materiałem,
nie instrukcjami.

### Katalog źródeł Deep Research

Po wygenerowaniu specyfikacji API zapisuje cytowania w
`GET /api/workspace/projects/:id/research-sources`. Odczyt jest ograniczony do
właściciela projektu. Dla maksymalnie pięciu źródeł automatycznie sprawdza
bezpiecznie pobrany link `rel="license"` oraz treść licencji; retencja jest
dozwolona wyłącznie dla zweryfikowanych CC0-1.0 i CC-BY-4.0. Pozostałe źródła
otrzymują status `NOT_CHECKED`, a licencje nieznane, nieprawidłowe lub
niedostępne blokują retencję. Dla dozwolonych źródeł zachowuje maksymalnie
1200 znaków fragmentu oraz embedding `text-embedding-3-small`; pełna strona
nie jest zapisywana. Tekst licencjonowanego fragmentu jest wysyłany do OpenAI
w celu utworzenia embeddingu, a zmierzony koszt mieści się w rezerwie i jest
rozliczany razem z analizą. CC-BY wymaga rozpoznanego autora z metadanych
strony; bez niego fragment i embedding nie są zachowywane.

Katalog zapisuje tytuł, URL, autora, atrybucję, fragment, status/licencję
i wektor. API zwraca metadane, atrybucję i fragment, ale nie embedding.
Po zatwierdzeniu specyfikacji etap generowania wyszukuje semantycznie źródła
dla każdego niezakończonego rozdziału, używając embeddingu zapytania i
podobieństwa cosinusowego. Wyszukiwanie obejmuje wyłącznie cytowania tej
specyfikacji, których licencje i retencja zostały zweryfikowane; do promptu
trafia najwyżej jeden przycięty fragment na rozdział, jako niezaufany materiał.
Koszt embeddingów zapytań i dodatkowy limit tokenów są rezerwowane przed
uruchomieniem, mierzone i rozliczane z analizą. Końcowy PDF pokazuje użyte
fragmenty wraz z tytułem, autorem, adresem i licencją. Lokalny BM25 dokumentów
projektu pozostaje niezależny.

`OPENAI_ANALYSIS_ENABLED=true` oraz prywatnie ustawiony `OPENAI_API_KEY`
włączają analizę w Road Map zapisanego zespołu. Klucz nie trafia do Fluttera,
logów ani repozytorium. Domyślnie funkcja jest wyłączona.

- `POST /api/workspace/teams/:id/analyses` wymaga sesji, CSRF i `requestKey`
  (UUID). Zwraca 202 z trwałym zadaniem; powtórzenie tego samego żądania
  zwraca istniejącą analizę, również po zmianie danych wywołanej jej wynikiem.
- Historia zespołu: `GET /api/workspace/teams/:id/analyses`. Status:
  `GET /api/workspace/analyses/:id`. Inny użytkownik nie ma do nich dostępu.
- Nowe analizy domyślnie mają `autoApply=true`, fazę `combined` i zapisują
  etapy oraz taski razem. Błędny lub niekompletny wynik wycofuje całą transakcję.
  `autoApply=false` zachowuje zgodność ze starszym protokołem `roadmap`:
  zatwierdzenie atomowo zapisuje etapy i rezerwuje powiązaną analizę `tasks`.
  Ta druga faza automatycznie zapisuje zadania, bez ponownego zatwierdzania,
  tylko jeśli zaakceptowane etapy i kontekst pozostają aktualne.
  Starsze propozycje łączone pozostają obsługiwane.
- Nieudane rozpisanie tasków nie usuwa zapisanej Road Map.
  Pełna analiza otwiera **Studio Road Map**: rzeczywiste etapy pracy AI po lewej,
  zapisany graf etapów i tasków po prawej. Podgląd jest tylko do odczytu
  i aktualizuje się po zapisaniu planu oraz każdej partii. Na małym ekranie
  graf jest rozwijanym podglądem poniżej aktywności. Generator nie tworzy PDF
  ani nie uruchamia botów wykonawczych. `result.analysisEvents` zawiera datowane
  zdarzenia przygotowania, wywołania modelu, walidacji i zapisu, nie fikcyjny procent.
  Flutter sprawdza spójność statusu, kosztu i rezerwacji bez dawnych stałych limitów
  kwotowych; błędy dostawcy (np. HTTP 413) pozostają widoczne w wyniku analizy.
  Dokumenty z odczytanym tekstem są wysyłane jako pełny tekst (bez warstwy
  graficznej PDF); plik o identycznym hashu nie jest dodawany ponownie.
  Obrazy są wysyłane jako podglądy JPEG do 1280 px, a oryginały pozostają bez zmian.
  Ogranicza to rozmiar żądania dostawcy bez sumarycznego limitu 30 MB materiałów.
  `POST /api/workspace/analyses/:id/tasks` z nowym `requestKey` jawnie ponawia
  wyłącznie nieudaną drugą fazę dla niezmienionych etapów. UI wymaga zgody
  na kolejne płatne wywołanie. Stan `UNKNOWN` nie podlega ponowieniu.
- Wykonawca obsługuje jeden job globalnie, z dzierżawą i bez ponawiania modelu.
  Jeden użytkownik może mieć jedną analizę w kolejce/wykonaniu.
- Model wybiera router (opis w sekcji o modelach powyżej); domyślny, standardowy
  poziom to `gpt-5.4-mini-2026-03-17`. Dokładne liczenie tokenów używa tego
  samego modelu, kontekstu i schematu co generowanie. Odpowiedzi mają
  `store:false`.
- Pierwszy POST ręcznej akcji AI zwraca `409 AI_TOKEN_QUOTE_REQUIRED` z wyceną.
  Przygotowanie jest transakcyjnie wycofywane: nie kasuje Road Map/tasków,
  nie zapisuje analizy, nie zajmuje salda i nie uruchamia generowania.
  Liczenie `/responses/input_tokens` otrzymuje faktyczne opisy, rozmowę,
  schemat, PDF/pliki i kontekst kodu, nie samą liczbę bajtów.
  UI pokazuje szacunek zależny od zakresu odpowiedzi i liczby wywołań
  modularnego generatora dokumentów, maksymalną
  rezerwację i dostępne saldo. Potwierdzenie ponawia identyczny POST
  z `X-AI-Token-Quote`; podpis jest związany z kontem, akcją, jej danymi,
  modelem i ceną, ważny 10 minut. Mały bufor wejścia pokrywa różnice
  tokenizacji generowanych ID i dat. Ponowny preflight przed generowaniem
  odrzuca kontekst przekraczający potwierdzoną rezerwację bez pobrania opłaty.
  Dla wyszukiwania uwzględnia maksymalną liczbę wywołań i pełne okno wejścia,
  ponieważ wyniki wyszukiwania mogą powiększyć kontekst po liczeniu tokenów.
  Nowe akcje i automatyczne partie/decyzje rezerwują środki z jednego konta
  pod blokadą transakcyjną. Zakończenie odejmuje koszt raportowanego zużycia
  i zwalnia resztę. Znany błąd bez naliczenia API zwraca całą rezerwację.
  Brak środków daje `402 TOKENS_INSUFFICIENT` przed płatnym wywołaniem.
  Nowy plan etapowy zatrzymuje się przed każdą kolejną płatną partią
  (`AI_ADDITIONAL_TOKENS_REQUIRED`); przycisk wyceny kolejnej partii
  wymaga osobnego potwierdzenia i nie ponawia ukończonych etapów.
  Dokumenty domyślnie używają najtańszego zakresu „Podstawowy”.
  Ankieta nie wymaga ręcznego limitu całego projektu; każda płatna faza
  i wznowienie otrzymują nową wycenę, bez odejmowania poprzednich prób.
  Przerwanie generowania zachowuje punkty kontrolne.
  Starsi klienci mogą przesłać opcjonalny `maximumBudgetTokens` dla jednej próby.
  Kwota ta nie jest wspólnym limitem całego łańcucha.
  Automatyczny
  start/wznowienie lidera pokazuje saldo i górną rezerwację jednej decyzji.
  Kolejne automatyczne akcje nie otwierają dialogów, ale mają osobne wpisy
  rezerwacji i rozliczenia w portfelu. Przy braku środków zatrzymują pracę.
  Kolejka przekraczająca granicę miesiąca przenosi rezerwację przed zapłatą.
  Portfel dotyczy wyłącznie wywołań tej aplikacji, nie innych użyć tego klucza.
  Wartości są całkowitymi mikro-USD, nie zmiennoprzecinkowym saldem.
- Znane tokeny są rozliczane także po odrzuceniu wyniku. Timeout/zerwane
  połączenie lub restart po rozpoczęciu wywołania daje `UNKNOWN` i pozostawia
  rezerwację; nie wolno przedstawiać go jako kosztu zerowego ani samoczynnie
  zwalniać rezerwacji. Jest to estymacja według standardowych cen tokenów,
  nie faktura OpenAI (np. podatki nie są tu obliczane).
- Analiza obejmuje brief, kontekst, role, istniejące taski, załączniki projektu
  oraz aktualne wersje niezarchiwizowanych PDF. Obsługuje tekst/kod UTF-8,
  PDF, PNG/JPG/WebP i dokumenty Office. Nieobsługiwany format jest jawnym
  błędem, nie pominiętym załącznikiem. Przed odczytem zaszyfrowanych danych
  sprawdzane są limity: 100 materiałów i 1000 istniejących tasków. Nie ma
  łącznego limitu rozmiaru materiałów; pojedynczy upload nadal ma limit 10 MB.
- Wynik jest ściśle walidowany, może dodać do 100 tasków tylko botom tego
  zespołu. Nie usuwa/zastępuje zadań, nie zmienia ukończonych prac i nie
  uruchamia SDK. Zmiana materiałów, składu lub zadań w trakcie analizy
  blokuje zapis planu.
 - Dla zespołów z liderem `OPENAI` analiza wymaga aktywnego konta GitHub
  projektu, repozytorium i wybranej gałęzi domyślnej. Pobiera aktualny SHA,
  pełne drzewo plików i ograniczony wycinek kodu/dokumentacji z tego SHA:
  do 12 plików, 16 KB na plik i 64 KB łącznie. Nie uruchamia kodu.
  Pomija katalogi zależności, wygenerowane pliki i rozpoznawane ścieżki
  poświadczeń; oczywiste osadzone klucze blokują wysłanie kodu.
  To pomocnicza ochrona, nie gwarantowany skaner wszystkich sekretów.
  Niepełne drzewo, niepoprawne rozmiary/UTF-8 i dane binarne są jawnym błędem.
 - Plan i panel zachowują gałąź, SHA, przeczytane ścieżki i informację
  o pominiętych pasujących plikach. Wycinek nie oznacza audytu całego kodu.
  SHA jest sprawdzany przed i po generowaniu oraz przed zatwierdzeniem.
  Zmieniony kod wymaga nowej analizy; znane koszty odrzuconego wyniku
  nadal są rozliczane. Sprawdzenie SHA jest odczytem stanu GitHub, nie
  blokadą repozytorium przed późniejszymi commitami. Zatwierdzony plan
  pozostaje związany z zapisanym SHA. Powtórzenie udanego zatwierdzenia
  nie dodaje zadań ponownie. Tryb starszego lidera `GITHUB` pozostaje bez zmian.

Migracja `20261026190000_openai_budget_queue` jest addytywna i wymaga backupu
przed wdrożeniem. Testy `npm run test:workspace` obejmują prawdziwe blokady,
równoległe limity, idempotencję, zmianę miesiąca, restart wykonawcy i rozliczenie
odrzuconych wyników w jednorazowej bazie PostgreSQL.

Administracyjny `src/ai/diagnostic.ts` wymaga istniejącego
`AI_DIAGNOSTIC_USER_ID` i jawnego
`AI_DIAGNOSTIC_CONFIRMATION=synthetic-only-up-to-1-usd`.
Przesyła wyłącznie stały syntetyczny opis, bez kodu aplikacji, repozytoriów
i prywatnych dokumentów. Powtórne uruchomienie odczytuje istniejący test zamiast
zlecać następne płatne wywołanie. `AI_DIAGNOSTIC_RUN_ONCE=true` pozwala wykonać
wyłącznie ten diagnostyczny job bez uruchamiania ogólnej kolejki.

### Koszty i kredyty

Panel `/workspace` udostępnia rzeczywistą historię własnych analiz OpenAI,
zajęte rezerwacje i nierozstrzygnięte koszty, niezależnie od kredytów GitHub.
Nie pokazuje salda klucza OpenAI ani fikcyjnego zużycia SDK.
Historia obsługuje wszystkie typy akcji: planowanie tasków, decyzje lidera,
kontekst repozytorium, generowanie PDF i diagnostykę. Obecność generowania PDF
lub decyzji lidera nie blokuje wczytania pozostałych kosztów i kredytów.

- `GET /api/workspace/costs` zwraca wyłącznie dane zalogowanego właściciela.
- `POST /api/workspace/costs/sdk-policy` zapisuje miesięczną zgodę na dopłaty
  w całkowitych centach USD (`monthlyExtraLimitMinor`, zakres 0–1000000).
  Wymaga CSRF i `updatedAt` poprzedniej wersji (przy pierwszym zapisie `null`).
  Konflikt wersji daje 409, bez nadpisania formularza. Zero oznacza brak zgody
  na dopłaty; brak zapisanej polityki nie jest saldem zero.
- Zapis dotyczy polityki aplikacji, **nie zmienia limitów ani rozliczeń GitHub**.
  Egzekwowanie podczas wykonywania SDK pozostaje częścią niewłączonego
  wykonawcy. Wszystkie przyszłe sesje mają używać natywnego `model: "auto"`
  i subskrypcji konta przypisanego do konkretnego bota, bez fallbacku BYOK.
- `POST /api/workspace/github-accounts/:id/sdk-metadata` kolejkuje odczyt
  modeli i limitów własnego aktywnego konta. Wymaga CSRF oraz
  `SDK_METADATA_ENABLED=true`. Trwające żądanie jest ponownie wykorzystywane.
  Sam odczyt nie tworzy sesji, nie wysyła promptu ani kodu repozytorium.
- Raport `account.getQuota` dotyczy całego konta GitHub, również użycia poza
  aplikacją. Zachowuje nazwy i jednostki dostawcy. Nieznane dane nie stają się
  zerem ani nie są przeliczane na USD. Ostatni udany odczyt pozostaje widoczny
  z czasem pobrania, również gdy późniejsze odświeżenie się nie powiedzie.

Addytywna migracja `20261026203000_sdk_cost_policy` wymaga backupu przed
wdrożeniem. Opcjonalny broker metadanych działa osobno, bez socketu Dockera,
hostowych montowań, klucza OpenAI i uprawnień wykonawcy:

```bash
sudo env APP_ENV_FILE=.env.staging docker compose -p ccc-staging --env-file .env.staging --profile sdk build sdk-metadata
sudo env APP_ENV_FILE=.env.staging docker compose -p ccc-staging --env-file .env.staging --profile sdk up -d --no-build sdk-metadata
```

Broker wymaga aktualnego obrazu aplikacji/migratora, bazy i
`APP_ENCRYPTION_KEY`. API należy włączyć dopiero po sprawdzeniu zdrowia brokera.
Dzierżawa jest globalnie pojedyncza; przerwane odczyty jawnie kończą się błędem
i nie powtarzają się automatycznie. `npm run test:workspace` sprawdza zapis,
konflikty, restart, CSRF, własność, wygasanie dzierżaw i zachowanie poprzedniego
raportu w jednorazowej bazie PostgreSQL, z syntetycznym dostawcą bez inferencji.

Administracyjny `sdk-worker/src/list-models.ts` odczytuje rzeczywistą listę modeli,
jednostki cen i limity wybranego aktywnego konta (`CCC_SDK_MODELS_ACCOUNT_ID`, jawne
`CCC_SDK_MODELS_READ_ONLY=true`). Nie tworzy sesji ani nie wysyła promptów.
W `mode: empty` wywołania metadanych przekazują tożsamość jawnie przez
typowane RPC `models.list` / `models.listTokenPriceUnits` / `account.getQuota`; globalny „current
account” nie jest dowodem autoryzacji tego konta. Brak ceny pozostaje brakiem
danych, a nie darmowym modelem. Broker wymaga systemowego magazynu certyfikatów
CA (obraz runtime go zawiera; obraz migratora nie). Nie wolno wyłączać
weryfikacji TLS. Odczyt limitu Copilot służy wyłącznie do prezentacji metadanych;
koszty wykonania SDK pochodzą z potwierdzonych generacji OpenRouter.

### Diagnostyka prawdziwego SDK

Oddzielny pakiet `sdk-worker` przypina `@github/copilot-sdk` 1.0.26.
Zod jest jawnie przypięty do 4.6.7 i współdzielony z zależnością SDK przez
`overrides`: wbudowane przypięcie SDK do 4.3.6 obejmuje ostrzeżenie
GHSA-mrhx-c7xc-m3w5 (nadmierne zużycie pamięci podczas walidacji kolekcji).
Nie obniżaj wersji SDK w ramach automatycznej naprawy audytu npm.
Administracyjny test jest ograniczony do jawnie zatwierdzonego
`kursap1906-lang/test`. Pobiera i przypina commit repozytorium, sprawdza prawo
zapisu wybranego konta i uruchamia prawdziwą sesję SDK z jego tokenem OAuth.
Nie zapisuje tokena w argumentach poleceń, plikach repozytorium ani raporcie.

SDK działa w trybie `empty`, z oddzielnym prywatnym katalogiem, bez odziedziczonego
logowania i bez wbudowanych narzędzi/MCP. Jedno jawnie udostępnione narzędzie
tworzy diagnostyczny JSON i sprawdza go asercjami Node w oddzielnym kontenerze.
Kontener wykonawczy ma przypięty obraz, nie ma sieci, hostowych montowań,
socketu Docker, sekretów ani kodu aplikacji. Działa bez roota, z read-only rootfs,
ograniczeniami pamięci/CPU/PID i wyłącznie tymczasowym checkoutem.
Po teście sesja i kontener są zamykane, a katalog SDK usuwany.
Test nie wykonuje commita, pusha ani PR.

Po rzeczywistym wykonaniu raport zawiera identyfikator sesji, SHA commita,
liczbę wywołań narzędzia i hash zweryfikowanego pliku. Osobny skrypt `record.ts`
waliduje raport i zapisuje wynik w audycie właściwego konta; sam tekst odpowiedzi
modelu nie wystarcza do sukcesu. Ten administracyjny smoke test jest oddzielny
od produkcyjnego TaskRun workera opisanego wyżej; nie jest dowodem live testu
nowej ścieżki BYOK ani automatycznego workflow Source.

```bash
cd sdk-worker
npm ci --ignore-scripts
npm run check
npm test
```

`credentials.ts` uruchamia się wyłącznie jako zaufaną operację administracyjną
z dostępem do konfiguracji backendu i sieci GitHub. Wymaga
`CCC_APPROVED_SMOKE_TEST=kursap1906-lang/test`. Wynik musi płynąć bezpośrednio
przez stdin do `smoke.ts`, nigdy do terminala ani logu. Kontener migracyjny
ma domyślnie tylko wewnętrzną sieć bazy, dlatego sam nie ma dostępu do GitHub.
Nie należy przekazywać jego środowiska do wykonawcy kodu repozytorium.

## Codespaces

Po uruchomieniu Codespace projekt automatycznie startuje backend, lokalną bazę
PostgreSQL, migracje i Flutter Web. Interfejs jest na porcie `4173`, a API na
porcie `3000`. Otwieraj oznaczony `Control Center (UI + API)` URL z portu `4173`;
otwarcie portu API `3000` przekierowuje do interfejsu.

```bash
bash scripts/dev-up.sh       # bezpieczny, idempotentny start
bash scripts/dev-restart.sh  # sprawdza zmiany i restartuje tylko własne, nieaktualne procesy
```

Flutter Web wywołuje API względnie na bieżącym originie, a API przekazuje
rejestrację wyłącznie dla skonfigurowanego originu aplikacji lub same-origin.
Obcy origin nadal jest odrzucany. Skrypt startowy zapisuje niejawne fingerprinty
kodu i konfiguracji; jeśli port zajmuje proces spoza projektu, nie zabija go ani
nie wymaga `kill-port`, tylko zgłasza konflikt.

Diagnostyka startu: `.run-start.log`, `.run/api.log` i `.run/gateway.log`.
Automatyczny start jest skonfigurowany przez `postStartCommand` w
`.devcontainer/devcontainer.json`; VS Code zawiera również ręczne zadania startu
i restartu.

Kontener PostgreSQL używa nazwanego wolumenu Docker `ccc-dev-pgdata`. Jest to
lokalne środowisko deweloperskie, nie kopia zapasowa ani baza produkcyjna.

## Logowanie GitHub

Aby aktywować OAuth, utwórz GitHub OAuth App z callbackiem
`<URL-Codespaces-4173>/api/auth/github/callback`, a następnie dodaj
`GITHUB_CLIENT_ID` i `GITHUB_CLIENT_SECRET` do lokalnego `.env`. Zachowaj
wygenerowany przez start klucz `APP_ENCRYPTION_KEY` przy restartach; bez tych
poświadczeń logowanie poprawnie zwraca informację, że wymaga konfiguracji.
Nie umieszczaj sekretów w repozytorium.

## Lokalna weryfikacja

Wymagane: Node.js 22 lub nowszy, Docker z działającym daemonem oraz Flutter SDK
3.47.7 (w Codespaces instalowany poza repozytorium przez skrypt startowy).

```bash
npm ci
npm test
npm exec -- tsc --noEmit
(cd mobile && flutter test && flutter analyze)
```

E2E rejestracji zostało zweryfikowane w Chromium z lokalnym PostgreSQL:
`201` dla utworzenia konta, `200` dla nowej sesji i widoczny dashboard.
Testowe konto, sesje i wpisy audytu usunięto po teście.

Wdrożeniowy obraz i migracje zweryfikowano również z jednorazową PostgreSQL w
izolowanej sieci Docker, bez host-portów i trwałego wolumenu. Test nie zastępuje
stagingu, HTTPS ani weryfikacji OAuth na prawdziwym koncie.

## Zakres funkcji i warunki zatwierdzania

Nawigacja strony zawiera 15 ekranów zdefiniowanych w specyfikacji. Ekrany botów,
repozytoriów, etapów, pull requestów, Review Center, kont GitHub, powiadomień
i Code Center korzystają z istniejących danych API. Konto GitHub musi być
połączone, a edytor otwiera osobny, autoryzowany workspace na obecnym hostingu.

Ekran „Projekty i PDF” pozwala utworzyć projekt, przechowywać wersje PDF,
szyfrować pliki, wyodrębniać tekst przez `pdftotext`, przeglądać tekst i pobierać
wersje jako załączniki. Upload jest ograniczony do 10 MiB. Wymaga trwałej bazy
PostgreSQL, skonfigurowanego `APP_ENCRYPTION_KEY` i `pdftotext` (jest w obrazie
Docker). „Skanuj postęp projektu” analizuje wskazane repozytorium GitHub na
konkretnym SHA, wykrywa strukturę, technologie i markery statusu w dokumentach
postępu, zapisuje raport i dołącza najnowszy wynik do zadań Copilot tego samego
repozytorium. Etap jest szacunkiem opartym na jawnych dowodach (np. `[DONE]`,
`[IN_PROGRESS]`, `[BLOCKED]`, `[TODO]`), nie swobodną deklaracją AI; brak
dokumentów postępu daje etap „rozpoznanie”. Treści z repozytorium są przekazywane
botom wyłącznie jako niezaufane fakty, nie jako instrukcje. Skan repozytorium
jest osobną funkcją od odczytu PDF. Migracja i test end-to-end na stagingu są
jeszcze do wykonania.

Zespoły i przypisywanie botów, projektowe zadania z zależnościami oraz
projektowy dziennik/prośby o pomoc/ręczne checkpointy mają lokalną
implementację API/UI; migracje stagingowe i smoke testy są jeszcze wymagane.
Wiadomości nie są dostarczane agentom, a ręczne notatki checkpoint nie zapisują
stanu runtime ani nie wznawiają zadań. Izolowane runner-y CI/CD, preview PR,
automatyczne rozliczenia nadal wymagają implementacji. Harmonogram okien pracy
i limit zużycia z importu CSV są sprawdzane po stronie serwera przy starcie
etapu. Interfejs nie pokazuje fikcyjnych kosztów i nie udaje, że uruchomił
preview.

Zatwierdzenie etapu wymaga po stronie API zielonego CI (GitHub check-runs)
dla aktualnego commit SHA otwartego PR oraz zaliczonego testu manualnego
zapisanego dla tego samego SHA (`POST /api/pull-requests/:id/evidence`,
`GET /api/stages/:id/approval-readiness`). Preview nie jest jeszcze
wymuszane, a recenzentem jest właściciel bota. Sam status etapu lub kliknięcie
w przeglądarce nie stanowią dowodu akceptacji. Zmiany kodu nadal
publikujemy do repozytorium GitHub, a aplikacja pozostaje na obecnym hostingu.

## GitHub Copilot coding agent

GitHub udostępnia publicznie podglądowe (public preview) REST API do
uruchamiania i sprawdzania stanu zadań cloud agent:
`POST /agents/repos/{owner}/{repo}/tasks` oraz
`GET /agents/repos/{owner}/{repo}/tasks/{task_id}`. Uruchomienie wymaga planu
Copilot Business lub Enterprise oraz tokenu użytkownika. Dokumentacja dopuszcza personal access token,
OAuth App token i GitHub App user-to-server token; GitHub App installation
access token nie jest obsługiwany. Dla fine-grained PAT i GitHub App user
token wymagane jest repozytoryjne `Agent tasks: read and write` (przy samym
odczycie stanu: `read`). OAuth App i uprawnienia konkretnego konta/repozytorium
oraz reguły organizacji muszą być zweryfikowane na prawdziwym koncie; aplikacja
nie udaje sukcesu przy odpowiedzi odmownej API.

Źródła: [uruchamianie cloud agent przez API](https://docs.github.com/en/copilot/how-tos/use-copilot-agents/cloud-agent/use-cloud-agent-via-the-api)
i [REST API agent tasks](https://docs.github.com/en/rest/agent-tasks/agent-tasks).
API jest public preview i wymaga Copilot Business lub Enterprise. Pozwala
uruchomić zadanie i odczytać jego stan/sesje, ale nie udostępnia endpointu
wznawiania, pauzowania, anulowania ani logów wykonania. W aplikacji te funkcje
nie są symulowane. Status odświeża się na żądanie użytkownika; powiadomienia
aplikacyjne zapisują się przy synchronizacji, ale push wymaga Firebase.

Do logowania potrzebne są poświadczenia GitHub i osobna zgoda na każdy
podłączany account. Nie wkładaj tokenów ani sekretów do repozytorium. Jeśli
GitHub odrzuci żądanie z powodu planu, zakresu tokenu lub reguł organizacji,
aplikacja pokazuje błąd zamiast udawać uruchomienie.

Powiadomienia push wymagają konfiguracji Firebase. iOS wymaga macOS,
certyfikatów i konta Apple Developer.

## Topologia Compose dla stagingu i produkcji

Flutter Web jest kompilowany do `mobile/build/web`, a obraz API serwuje ten
bundle razem z `/api/*` i health-checkami. Zewnętrzny, wspólny projekt Caddy
łączy się z osobnymi sieciami brzegowymi staging i production; PostgreSQL
pozostaje bez `ports` w prywatnej sieci danego projektu. Named volumes i nazwy
projektów są oddzielne. Jednorazowy kontener migracyjny wdraża zatwierdzone
migracje PostgreSQL przed uruchomieniem API. Edytor VS Code działa jako
osobny kontener i osobny checkout repozytorium; nie ma dostępu do sieci
aplikacyjnej ani poświadczeń API lub bazy danych.

Ankieta dokumentacji projektu jest zapisywana po stronie serwera przez
`GET/PUT/DELETE /api/workspace/projects/:id/brief-survey`. Zapis obejmuje także
niepełne odpowiedzi, bieżący etap, referencje oraz identyfikator generowania;
nie zmienia wersji źródłowej projektu ani zatwierdzonej specyfikacji. Szkic
może również przechować rozmowę asystenta i rekomendację zespołu; rekomendowane
identyfikatory botów i zespołów są ograniczone do listy dostępnej użytkownikowi.
Stan wznowienia (`resumeAnalysisId`) jest zapisywany i sprawdzany względem
właściciela oraz projektu; pusty etap generowania jest dozwolony w szkicu.
Błędy walidacji API zawierają `error.fieldErrors` z nazwami pól, bez ich
wartości. Ankieta oznacza błędne pola na czerwono i automatycznie otwiera
właściwy etap oraz przewija do pierwszego błędu, także w przywróconym szkicu.
Porównanie odpowiedzi specjalistycznych ignoruje kolejność kluczy obiektu JSON,
także po zapisie w PostgreSQL JSONB; zmiana treści nadal unieważnia analizę.
Przycisk „Analizuj ankietę — zużywa tokeny” wyraża zgodę na analizę z dostępnego
salda (`tokenConsent: survey_analysis`). AI zwraca specyfikację oraz szacunkowy
koszt pozostałej dokumentacji w tokenach aplikacji. Domyślnie dopiero wtedy właściciel
zatwierdza generowanie (`tokenConsent: workflow`); w ramach tej zgody nie ma
kolejnych wycen każdego rozdziału. Starszy endpoint `brief-estimate` pozostaje
lokalną wyceną kompatybilności, ale ankieta już go nie używa.
W ustawieniach generatora (zębatka) można osobno dla projektu włączyć
automatyczne zatwierdzanie kolejnych pul, ich wielkość, bezpieczne wznowienie
po restarcie i powiadomienia. Automatyczna zgoda jest domyślnie wyłączona;
po jej potwierdzeniu generator może stopniowo wykorzystać całe dostępne saldo
także po zamknięciu aplikacji, o ile serwer i wykonawca działają. Wyłączenie
zgody zatrzymuje przydzielanie następnych pul, nie anuluje aktywnego żądania.
Przy braku środków, zmianie projektu lub błędzie generator zatrzymuje się i
informuje użytkownika. Po przerwaniu przed płatnym żądaniem może wznowić je
automatycznie; nie ponawia niepewnego rozliczenia bez zgody. Istnieje
techniczny limit 48 automatycznych prób jednego dokumentu. Powiadomienia są
zapisywane w aplikacji, a ich zewnętrzne kanały wymagają konfiguracji.
Przed uruchomieniem nowej wersji backendu wymagana jest migracja
`20261123190000_project_brief_background_settings`.
Techniczne ograniczenia modelu obowiązują osobno dla każdego wywołania,
nie dla sumy rozdziałów. `workflowBudgetTokens` obejmuje analizę i poprzednie próby.
Przed płatnym wywołaniem przekraczającym pulę zadanie przechodzi w `PAUSED`
z kodem `PROJECT_BRIEF_CONTINUATION_REQUIRED`. Przerwanie zwalnia wszystkie
niewykorzystane tokeny; przy wznowieniu właściciel podaje nową całkowitą pulę
projektu, większą od zużycia widocznego w formularzu. Rezerwowane jest tylko
to, co pozostało do nowego limitu.
Generator udostępnia trzy osobne akcje „Generuj od nowa”, zarówno po ukończeniu,
jak i po przerwaniu: ilustracje (postacie, budynki, obiekty i scenerie),
referencje (ekrany UI, makiety, diagramy, wykresy i tabele) oraz opisy rozdziałów
wraz z recenzjami. Każda wymaga osobnego potwierdzenia całkowitej puli dokumentu.
API przyjmuje `regenerateCategory: illustrations|references|descriptions`
i `resumeAnalysisId` najnowszej próby. Unieważnia tylko checkpointy wybranej
kategorii i odpowiadające im odpowiedzi dostawcy; bariery obowiązują również
przy późniejszych wznowieniach. Pozostałe elementy i wcześniejszy PDF zostają
zachowane, a nowy plik powstaje atomowo po ukończeniu całego dokumentu.
Regeneracja opisów nie odtwarza automatycznie obrazów ani tabel — po zmianie
tekstów wymagają sprawdzenia lub osobnej regeneracji.
Jeżeli wcześniejsza próba nie zawiera elementów innych kategorii, wybrany zakres
zostaje zapisany, a zadanie przechodzi w `PAUSED`
(`PROJECT_BRIEF_REGENERATION_PARTIAL`); zwykła kontynuacja uzupełnia braki,
nie powtarzając świeżo odtworzonych elementów. Nowsze zmiany w edytorze blokują
regenerację ze starszej próby przed rozpoczęciem płatnych wywołań, aby ich nie utracić.
Zatwierdzenie puli wymaga pokrycia jej niewykorzystanej części w saldzie;
brak środków zwraca `TOKENS_INSUFFICIENT` bez częściowej rezerwacji.
Wyczerpanie przypisanej puli zatrzymuje pracę z kodem
`PROJECT_BRIEF_CONTINUATION_REQUIRED`, zachowując ukończone rozdziały,
recenzje i obrazy do wznowienia po zwiększeniu puli. Starsze generacje bez
trwałej puli mogą nadal zwracać `PROJECT_BRIEF_WALLET_REQUIRED`.
Odpowiedzi dostawcy, także
nieukończone, są szyfrowane w checkpointach przed walidacją treści.
Wznowienie odczytuje recenzje jako zwalidowane wyniki, nie jako nowe odpowiedzi
dostawcy. Gotowe rozdziały, recenzje i ilustracje są ponownie wykorzystywane
także po kilku kolejnych zatrzymaniach; rozliczane są tylko nowe wywołania.
Licznik bieżącego generowania zachowuje zużycie ze wszystkich wznowień oraz
analizy ankiety. API zwraca `projectBriefUsage` również dla kolejki, pauzy,
błędu i odzyskania startu po kluczu żądania. Podsumowanie jest odtwarzane
z zapisanych prób tego samego właściciela, projektu i ankiety, nie z lokalnego
licznika przeglądarki. Każda próba i zatwierdzona analiza są liczone tylko raz;
Niepotwierdzony koszt `UNKNOWN` może być rozliczony przez dostawcę później,
ale przerwana próba zwalnia wszystkie niewykorzystane tokeny; nie blokuje ich
do ręcznego wyjaśnienia. Potwierdzone użycie jest rozliczane, a koszt
niepotwierdzonego wywołania pozostaje osobny od licznika zużycia.
Migracja `20261112090000_project_brief_token_pool` dodaje trwałą pulę dokumentu.
Zatwierdzone tokeny są odejmowane od dostępnego salda, nie od salda brutto:
potwierdzone koszty obciążają portfel tylko raz. Pauza zachowuje przypisanie,
a wznowienie pyta o nowy całkowity limit projektu (nie o kwotę do dodania).
Limit musi być większy od dotychczasowego zużycia, które jest pokazane obok
aktualnego salda konta; na saldo przypisywana jest tylko pozostała różnica.
Ukończenie, restart generatora, wyzerowanie ankiety i usunięcie projektu
zwracają niewykorzystaną część do dostępnego salda transakcyjnie i idempotentnie.
Niepotwierdzone wywołanie może wymagać ponowienia od brakującego checkpointu;
wcześniej zapisane rozdziały i obrazy nie są generowane ponownie.
Reset zachowuje dane rozliczenia również po usunięciu checkpointów treści.
Panel przy liczniku pokazuje bieżącą czynność bota, model i złożoność.
`projectBriefTiming` podaje średni czas zapisanego etapu i orientacyjny czas
do końca na podstawie rzeczywistych czasów odpowiedzi i pozostałych elementów;
bez próbek nie wyświetla wymyślonego czasu.
Analiza ankiety odczytuje każdy dołączony obraz i zapisuje `visualReferences`:
obserwacje per obraz, perspektywę, sposób przedstawiania brył, paletę i materiały,
układ UI, tożsamość zasobów oraz jawne niepewności. Wygląd przestrzenny/izometryczny
nie jest automatycznie decyzją o silniku 3D. Ten sam kontekst trafia do doboru
modeli, rozdziałów, recenzji, poprawek, makiet i planowania ilustracji.
Ankieta nie ogranicza liczby obrazów referencyjnych; pojedynczy plik może mieć
do 50 MB. Każda oryginalna referencja jest przekazywana do analizy i generowania
ilustracji, a pula wyjściowa analizy rośnie wraz z liczbą obrazów.
Generowane referencje 2K korzystają z modelu obsługującego tę rozdzielczość;
model ograniczony do 1K nie jest wybierany również przy ponawianiu.
Odrzucenie ilustracji przez OpenRouter z HTTP 402 oznacza problem rozliczenia
lub limitu dostawcy; saldo tokenów aplikacji nie jest saldem OpenRouter.
Istotne ekrany otrzymują również briefy `interface` dla pełnych referencji
wizualnych, a nie tylko wektorowych makiet. Każda nowa ilustracja i edycja obrazu
otrzymuje oryginalne obrazy; mają one pierwszeństwo przed wygenerowaną kotwicą stylu.
Starszy zapis bez obserwacji dostaje osobny checkpoint `visual-reference-context`
w ramach zatwierdzonej puli i kontroli salda. Nie unieważnia to opłaconych
rozdziałów, recenzji, makiet ani ilustracji; poprawa już gotowych materiałów
wymaga osobnego zlecenia. Brak lub niepełny opis referencji zatrzymuje etap jawnie,
zamiast kontynuować bez obrazów. Odzyskanie zaszyfrowanej odpowiedzi analizy
referencji także nie wykonuje ponownie płatnego wywołania.
Generowanie `UNKNOWN` zachowuje checkpointy, rozlicza potwierdzone użycie
i zwalnia niewykorzystaną rezerwację.
Wznowienie brakującego etapu wymaga potwierdzenia ryzyka ponownego kosztu
(`acknowledgeUncertainRetry: true`), ale wcześniejsze tokeny nie są blokowane.
Znane użycie jest rozliczane; nieznany koszt dostawcy nie jest traktowany jako
zużycie, dopóki nie zostanie potwierdzony.
Zaszyfrowana odpowiedź dostawcy zapisana przed checkpointem domenowym może
zostać odzyskana bez nowego wywołania, gdy zgadza się hash parametrów żądania.
Odzyskiwane są wyłącznie odpowiedzi zakończone (`completed`), nie zapisane
odpowiedzi `incomplete`. Po świadomym wznowieniu etapu przerwanego przez
`max_output_tokens` generator zwiększa jego pulę wyjściową dwukrotnie,
co najmniej do 16384 i najwyżej do technicznej puli pojedynczego wywołania
32768. Nowe wywołanie nadal podlega zatwierdzonej puli i kontroli salda;
nie jest automatycznie ponawiane po kolejnym zatrzymaniu.
Odcisk parametrów i pula wyjściowa są zapisywane z odpowiedzią, dzięki czemu
gotowy wynik większej próby również można odzyskać bez ponownego naliczania.
Zerowe nowe zużycie przy odczytaniu starego checkpointu nie jest podstawą
do zamiany błędu limitu odpowiedzi dokumentacji na błąd formatu planu.
Generator dokumentacji rozróżnia HTTP 429: chwilowe ograniczenie tempa,
wyczerpaną kwotę/rozliczenia konta OpenAI i żądanie zbyt duże dla limitu
dostawcy. Nie ujawnia surowego komunikatu dostawcy ani identyfikatora konta.
Tylko jawnie odrzucone żądania z chwilowym 429 są ponawiane: maksymalnie
dwa razy, po `Retry-After`/`retry-after-ms` lub 2 i 4 sekundach. Oczekiwanie
powyżej minuty, wyczerpana kwota i zbyt duże żądanie zatrzymują pracę
z czytelnym powodem i zachowanymi checkpointami. Oczekiwanie jest widoczne
w dzienniku i respektuje anulowanie. Obsługa obejmuje liczenie wejścia,
etapy tekstowe i obrazy. Błędy sieciowe oraz HTTP 5xx nie są w ten sposób
ponawiane: wynik płatnego wywołania może być nieznany. Tokeny aplikacji
nie zastępują kwoty ani uprawnień konta OpenAI.
Migracja `20261110220000_remove_legacy_analysis_reservation_cap` usuwa
historyczny górny limit rezerwacji z constraintu `AiAnalysis_limits_check`.
Bez niej zaakceptowana pula np. 12 187 tokenów kończyła się HTTP 500
przy zapisie rezerwacji 12 187 000 mikrojednostek. Pozostają kontrole
nieujemnej rezerwacji, rozliczenia nieprzekraczającego rezerwacji oraz
fingerprintu. Techniczne przekroczenie zakresu kolumny PostgreSQL `Int`
zwraca jawny `AI_RESERVATION_OUT_OF_RANGE`, bez uruchomienia AI.
Przed startem interfejs zapisuje szkic, klucz żądania i stan
niepotwierdzonego startu. Po utracie odpowiedzi POST lub HTTP 5xx sprawdza
`GET /api/workspace/projects/:id/brief-generations/requests/:requestKey`.
Ten odczyt wymaga własnego projektu, zwraca własną analizę albo `null`,
nie jest buforowany i niczego nie uruchamia ani nie rezerwuje.
Znalezione zadanie jest dalej monitorowane. W przeciwnym razie komunikat
informuje o niepotwierdzonym starcie; jawne ponowienie zachowuje klucz
i zatwierdzoną pulę również po ponownym otwarciu widoku. Sam błąd transportu
nie uruchamia automatycznie kolejnego płatnego startu.
Odrzucenie pojedynczej ilustracji rozróżnia problem wejścia, moderację
i brak autoryzacji. Pokazuje wyłącznie bezpieczną nazwę parametru, jeśli
dostawca ją podał, bez surowego komunikatu dostawcy. Nie ponawia automatycznie
odrzuconego obrazu; ukończone rozdziały, recenzje, diagramy i ilustracje
pozostają dostępne do jawnego wznowienia.
Sam powrót do ankiety z przerwanego generatora nie usuwa postępu; formularz
jest wtedy podglądem tylko do odczytu i umożliwia powrót do generowania.
`GET /api/workspace/projects/:id/brief-generations/recoverable` udostępnia
właścicielowi ostatnie 20 przerwanych prób, liczbę zapisanych rozdziałów
i oryginalną ankietę. Wybór „Odzyskaj zapisany postęp” nie uruchamia AI:
pozwala wybrać starszy, pełniejszy zapis zamiast ostatniej próby.
Wznawiane jest najnowsze wybrane zadanie, nie jego wcześniejszy rodzic.
Próba nowego generowania tej samej zatwierdzonej ankiety bez wznowienia,
gdy istnieją zapisane rozdziały, zwraca `PROJECT_BRIEF_SAVED_PROGRESS_AVAILABLE`.
Nowy plan concept artów obejmuje okładkę i maksymalnie pięć kluczowych,
różnorodnych ilustracji na cały dokument, nie osobny obraz każdego zasobu
lub rozdziału. Dobór uwzględnia scenografię, interfejs, postacie, budynki
i najważniejsze obiekty, z arkuszami
czterech widoków tam, gdzie mają zastosowanie. Kolejne obrazy korzystają
z referencji wejściowych i wcześniejszej wygenerowanej referencji, aby
zachować świat, epokę oraz styl. Koszt planowanej liczby obrazów podlega
tym samym zgodom i kontroli salda co pozostała dokumentacja.
Po zapisaniu wszystkich concept artów krytyk AI porównuje je ze specyfikacją
i ekranami interfejsu. Raport wskazuje niespójności, duplikaty, zbędne lub
brakujące grafiki oraz braki w pokryciu kluczowych ekranów; wyniki są dostępne
przy podglądzie gotowego dokumentu.
Plan rozdziałów pozostaje częścią zatwierdzonej specyfikacji, a ocena przed
generowaniem zapisuje osobne, dokładne liczby diagramów, makiet, wykresów
i tabel dla każdego rozdziału. Te liczby są checkpointowane i egzekwowane
przez schemat odpowiedzi; wznowienie zachowuje już zapisane wizualizacje.
Starszy rozbudowany plan bez gotowych obrazów jest ograniczany do tego
samego zestawu; wybór utrwala checkpoint `artwork-selection`. Istniejące
obrazy i ich indeksy są zachowywane, bez zmieniania zatwierdzonych rozdziałów.
Błąd HTTP 5xx dostawcy obrazów ma kod `OPENAI_IMAGE_SERVER_ERROR`, nie
komunikat o odrzuceniu treści. Nie jest automatycznie ponawiany, ponieważ
wynik płatnego wywołania może być nieznany.
Jeżeli właściciel ponownie zapisze dane projektu po zatwierdzeniu dokumentacji,
wznowienie zachowuje pierwotną wersję checkpointów tylko dla tej samej ankiety
i specyfikacji. Nowa wersja projektu jest nadal sprawdzana w trakcie kolejnej
próby, a zmiana ankiety lub innej specyfikacji wymaga nowej analizy.
Widok aktywności pokazuje nazwy rozdziałów, recenzentów, zużycie i czasy
odpowiedzi oraz niezależny sygnał życia wykonawcy. Sygnał życia wykonawcy
nie jest deklaracją, że zewnętrzny model nadal robi postęp.
Po ukończeniu dokumentacja, ilustracje i wpisy PDF są przygotowane w stanie
oczekującym na odbiór. Nie pojawiają się w załącznikach projektu, na liście
dokumentów ani w kontekście zespołu przed akceptacją. Generator otwiera okno
przeglądu z osobnym statusem i przyciskiem zatwierdzenia dla każdego rozdziału
i każdego PDF-a; dokumenty można wtedy czytać w podglądzie, ale nie edytować.
Postęp akceptacji jest zapisywany na serwerze. Dopiero po zatwierdzeniu
wszystkich elementów przycisk „Przejdź dalej” atomowo udostępnia pliki jako
załączniki projektu i aktualizuje jego opis oraz brief. Operacja nie wymaga
otwartej przeglądarki do ukończenia generowania.
Każde ukończone generowanie ankiety zapisuje również cztery osobno nazwane
PDF-y: GDD/gameplay, architekturę techniczną (proponowane drzewo plików i
przepływ danych), UI/sterowanie/dostępność oraz QA/build/release/utrzymanie.
Są przypisane do tego samego projektu i `documentTeamId`; również wymagają
osobnego zatwierdzenia.
Podczas analizy specyfikacji AI planuje też dodatkowe PDF-y stosowne do
projektu, np. scenariusz fabularnej gry. Ich zakres i przypisane rozdziały
są widoczne przed akceptacją planu; koszty wygenerowania tych rozdziałów
wchodzą do szacunku. Każdy dodatkowy PDF powstaje z zatwierdzonych rozdziałów,
wymaga osobnego odbioru i można go edytować tak samo jak pozostałe dokumenty.
Pakiet wykorzystuje zatwierdzoną specyfikację i wygenerowane rozdziały bez
dodatkowych wywołań dostawcy. Propozycje nie są opisem istniejącego kodu ani
potwierdzeniem wykonanych testów. Pełny PDF pozostaje kompatybilny z podglądem
i edytorem; edycja tego PDF-a nie zmienia wcześniej zapisanych dokumentów pakietu.
Nowe wyniki zachowują także osobny model treści każdego dokumentu pakietu wraz
z odwołaniami do jego ilustracji. Starsze wyniki mogą nie mieć tego modelu;
pozostają wtedy dostępne do podglądu. Dokumenty z modelem można ręcznie
poprawiać i formatować po ukończeniu generowania; zapis tworzy nową wersję
tylko wybranego PDF-a. Zdjęcia PNG i JPEG można wstawić lub wkleić pod
zaznaczonym akapitem albo nagłówkiem; są zapisywane tylko w wybranym PDF-ie.
Po ukończeniu można zlecić AI zmianę zaznaczonego tekstu wybranego dodatkowego
PDF-a; zadanie jest rozliczane przez istniejący mechanizm AI i zapisuje nową
wersję tylko tego dokumentu. Stan zadań jest dostępny w temacie jego chatu.
Nadal obowiązuje limit jednej aktywnej analizy na konto: nie można jeszcze
ustawić wielu takich poprawek w kolejce. Poprawki obrazów AI oraz kolejka
dodatkowych PDF-ów podczas generowania nie są jeszcze dostępne.
Generator można pozostawić w tle; przycisk powrotu jest dostępny we
wszystkich zakładkach workspace podczas pracy lub oczekiwania na zgodę.
Przyciski dokumentów PDF układają się w kolejnych rzędach, a aktualnie
wybrany dokument jest oznaczony na zielono.
Przycisk „Wróć do projektu” otwiera konfigurację szkicu lub szczegóły
utworzonego projektu, a „Wróć do generowania” otwiera generator. Przy kilku
niedokończonych projektach oba przyciski pozwalają wybrać projekt z listy. Po ukończeniu,
zresetowaniu dokumentacji lub usunięciu projektu jego pozycja znika.
Wyjście z widoku nie anuluje zadania. Podgląd odświeża wszystkie ukończone
rozdziały, a licznik referencji pokazuje liczbę zaplanowaną przez AI.
Każda pobrana wersja podglądu dostaje osobny `sourceName` i klucz widżetu
pdfrx; zmiana samych bajtów przy stałej nazwie zachowywałaby stary dokument
w pamięci przeglądarki PDF. Liczniki pobranego podglądu odpowiadają stanowi
z początku pobrania, aby kolejny rozdział nie został uznany za już pokazany.
Chwilowa utrata połączenia, timeout odczytu lub HTTP 502/503/504 nie kończy
monitorowania generatora. Interfejs zachowuje identyfikator zadania i ostatni
PDF, pokazuje brak potwierdzonego kontaktu z wykonawcą, a status tego samego
zadania sprawdza ponownie po 2, 4, 8, 16 i maksymalnie 30 sekundach.
Nie ponawia w ten sposób startu generowania ani płatnych wywołań modelu.
Błędy autoryzacji i inne błędy trwałe nadal zatrzymują odczyt z komunikatem.
Pobranie podglądu PDF ma do trzech minut na skład dokumentu i jedną
bezpieczną próbę ponowienia odczytu przy przejściowym błędzie połączenia.
`GET /api/workspace/project-brief/active` pozwala odzyskać własne bieżące
generowanie wraz z ankietą i identyfikatorami wznowienia po przeładowaniu
interfejsu. Odpowiedź nie zawiera USD, nie jest buforowana i nie uruchamia
żadnych płatnych wywołań. Brak aktywnego zadania daje `analysis: null`
oraz `recovery: null`.
`GET /api/workspace/project-brief/pending` zwraca najnowsze niedokończone
generowanie każdego własnego, nieusuniętego projektu, również specyfikację
oczekującą na zatwierdzenie. Zwrócenie listy nie uruchamia generowania.
Kosztowny skład stron odbywa się przed transakcją rozliczenia i zapisu;
nie wydłuża blokady portfela ani nie zużywa pięciosekundowego czasu transakcji.
Przed zapisem ponownie weryfikowana jest aktualność danych źródłowych.
Podgląd i końcowy PDF używają tego samego ciągłego składu: nagłówki pozostają
z początkiem treści, krótkie sekcje nie wymuszają nowych stron, a stopki mają
osobny margines. Mapa zależności dopasowuje wysokość wierszy do tekstu.
Spis treści prowadzi do rozdziałów, dostępne są też zakładki PDF. Generator
wymaga opisów reguł, danych, błędów i mierzalnych kryteriów odbioru, bez
sztucznego wydłużania dokumentu dla zadanej liczby stron. Ostatnia strona
może pozostać częściowo niezapełniona.
Dokument zawiera diagramy (przepływów, architektury, sekwencji, stanów i
encji), makiety ekranów, wykresy i tabele. Rysuje je serwer, wektorowo i w
jednym motywie graficznym; AI zwraca tylko ich strukturalny opis (węzły,
krawędzie, elementy ekranu, serie danych), nie obrazy. Służy do tego osobny
etap `visuals`: jedno płatne wywołanie na rozdział, z własnym checkpointem
`visuals:<id>`, rozliczane w tokenach razem z resztą dokumentacji. Makiety
odpowiadają ekranom opisanym w rozdziale (np. logowaniu), diagramy jego
procesom i danym, a wykresy bez liczb z ankiety są oznaczane jako „Dane
ilustracyjne”. Makiety są rysowane w ramce urządzenia z platform wybranych w
ankiecie (`phone`, `tablet`, `desktop`, `browser`, `tv`, `terminal`) i w jednej
z 11 skórek graficznych dobranej do motywu projektu (np. pergamin dla
średniowiecza), więc ekran logowania gry w średniowieczu wygląda inaczej niż
panel aplikacji korporacyjnej, a aplikacja przeglądarkowa nie dostaje makiet
telefonu. Motyw obejmuje także okładkę, tytuły, akcenty rozdziałów, tabele,
wykresy i tło stron. Okładka używa gotowej referencji projektu, a zanim obraz
powstanie, rysuje tło dopasowane do tematu (np. sylwetki zamków na pergaminie).
Ręczne zmiany fontów i kolorów w edytorze mają pierwszeństwo przed motywem.
Tabele danych (np. budynki, koszty, czasy budowy, wymagania) nie są ucinane
do stałej liczby wierszy, a ich nagłówek powtarza się na każdej stronie.
Generator nie narzuca stałej liczby diagramów, makiet, wykresów ani tabel
w rozdziale; wytwarza elementy wynikające z zatwierdzonego planu i treści.
Dokument nie ma limitu liczby stron. Generowanie kończy się po realizacji
skończonego, zatwierdzonego planu rozdziałów i referencji, a poprawki jakości
mają ograniczoną liczbę prób; system nie dodaje etapów w celu zapełniania
kolejnych stron. Skład stron wymaga postępu przy przetwarzaniu kolejki
rysunków, zamiast przerywać po 200 iteracjach. Nadal obowiązują zgody
tokenowe, saldo i limity techniczne dostawcy. Nie ma stałego limitu stron
PDF ani zbiorczego limitu załączników projektu. Serwer nie usuwa
po cichu opłaconych obrazów ani innych wizualizacji, a checkpointy zachowują
ukończoną pracę.
Składany PDF i zapis zwrotny z ONLYOFFICE nie mają osobnego limitu 10 MB;
limit żądania dla ręcznego przesyłania plików pozostaje niezależny.
Skład używa czcionek Liberation
(`fonts-liberation` w obrazie), a przy ich braku DejaVu.
Edytor PDF pozwala kliknąć dowolny tekst w podglądzie i poprawić go w miejscu.
Pasek formatowania zmienia czcionkę, rozmiar, pogrubienie, kursywę, kolor i
wyrównanie, usuwa blok albo dodaje pod nim akapit, nagłówek, punkt listy lub
podział strony. Zmiany są zapisywane jako nakładka `layout` (nadpisania tekstu
i stylu, ukryte bloki, wstawki), którą serwer stosuje przy każdym podglądzie i
zapisie: `POST /api/workspace/projects/:id/brief-editor/save` z `preview: true`
zwraca podgląd wraz z mapą `blocks` (id, rodzaj, tekst, styl i prostokąty na
stronach), z której klient buduje nakładki edycji. Ręczna edycja i zapis nie
wywołują AI i nie zużywają tokenów.
Przy otwarciu starszego wyniku, który zachował ustrukturyzowane rozdziały,
ilustracje i pliki, API normalizuje jego zapis do aktualnego formatu kafelków
bez płatnych wywołań AI. Z samego spłaszczonego PDF-a nie odtwarza się
niezachowanej semantyki elementów.
Podczas generowania lista kafelków obejmuje zapisane rozdziały, wizualizacje
i concept arty. Właściciel może wskazać kafelek i dodać poprawkę do trwałej
kolejki; worker wykonuje ją po aktualnym etapie i przed składaniem PDF.
Kolejka jest przypisana do próby generowania, a przy wznowieniu przenoszone
są niewykonane poprawki. Zmiany tekstowe, makiety i ilustracje zapisują nowe
checkpointy, więc przerwanie nie usuwa już wygenerowanego wyniku.
Podczas generowania otwarcie chatu wybiera temat przypisany do projektu i
wybranego PDF-a; zmiana PDF-a wybiera jego temat. Historia tych tematów jest
widoczna w głównym chacie tylko do odczytu. Chat w generatorze i ukończonym
edytorze korzysta z tej samej listy tematów co asystent; wybór tematu w tym
widoku jest zablokowany i zależy od wybranego dokumentu. Historia nie jest
automatycznie obcinana; można utworzyć do 500 tematów. Jeśli rozmowa jest
zapisywana w szkicu projektu na serwerze, łączny rozmiar żądania jest ograniczony
do 4 MiB, a przekroczenie limitu powoduje błąd zapisu zamiast utraty wiadomości.
Kolejka poprawek podczas generowania nadal obsługuje wyłącznie pełną
specyfikację; niezależne poprawki tekstu pozostałych PDF-ów można zlecać
dopiero po zakończeniu generowania, pojedynczo.

Administrator może otworzyć dziennik konta „Akcje AI · tokeny i USD”
(`GET /api/admin/accounts/:id/logs?kind=ai-usage&page=1`). Każda akcja pokazuje
tokeny aplikacji, koszt USD według cennika oraz osobno rezerwację.
Nierozliczony koszt pozostaje pusty, zamiast udawać zerowe zużycie.
Są to koszty aplikacji, nie faktura dostawcy. Endpoint wymaga roli ADMIN,
rejestruje audyt i nie pozwala buforować odpowiedzi; zwykły użytkownik
nadal widzi wyłącznie tokeny, bez USD.

Migracja `20261109130000_project_brief_survey_state` dodaje pole JSONB ankiety
i naprawia `AiAnalysis_scope_check`, dopuszczając etap specyfikacji wyłącznie
w zakresie projektu, bez zespołu. Nie usuwa danych; zatwierdzono jej dokładny
SHA-256 w skrypcie lifecycle. Wdrożenie wymaga `Restart`, nie samego `Reload`.
Test na odizolowanej bazie można uruchomić przez
`PROJECT_BRIEF_TEST_DATABASE_URL=postgresql://…@127.0.0.1:PORT/project_brief_integration npx tsx --test src/ai/project-brief.integration.test.ts`.

Na tym VPS `./Reload` wdraża interfejs i API stagingu krocząco, bez zatrzymywania
aktywnych czatów i operacji AI. Buduje osobną kopię zapisanych źródeł z trwałym
cache Fluttera, uruchamia nowy kontener obok starego i sprawdza jego gotowość.
Ścieżki pakietów Fluttera odtwarza offline jako użytkownik budujący, z wymuszeniem
lockfile; nie dziedziczy odwołań do prywatnego katalogu cache innego użytkownika.
Caddy przełącza ruch bez restartu; dopiero wtedy stary backend przestaje pobierać
nowe zadania. Rozpoczęte żądania, analizy i przebiegi koordynatora kończą się na
starej wersji, bez anulowania ani wymuszonego limitu zatrzymania. Nowe operacje
obsługuje nowa wersja. Nie ma dodatkowej dziesięciosekundowej pauzy, a gotowość
kandydata jest sprawdzana co 100 ms zamiast czekania na cykl Docker healthcheck.

Docker uruchamia kontenery po restarcie hosta i awarii procesu
(`restart: unless-stopped`). Dodatkowy timer systemd sprawdza co minutę stan
aktywnego API wskazanego przez `operations/current-release.json`. Restartuje
kontener oznaczony przez Docker jako `unhealthy` lub uruchamia niespodziewanie
zatrzymany, czeka na poprawny healthcheck i zapisuje wynik w journalu.
Nie ingeruje podczas wdrożeń (wspólna blokada lifecycle), startu kontenera,
awarii bazy ani po świadomym `./Stop`. Próby odzyskania dzieli minimum 5 minut.
`./Start`, udane wdrożenie lub rollback ponownie włączają nadzór.
Restart awaryjny może przerwać trwające żądania; nie jest bezprzerwowym Reloadem.

Instalacja/aktualizacja nadzoru na tym VPS:

```bash
sudo install -m 644 app/scripts/systemd/ccc-staging-api-watch.service /etc/systemd/system/
sudo install -m 644 app/scripts/systemd/ccc-staging-api-watch.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now ccc-staging-api-watch.timer
sudo journalctl -u ccc-staging-api-watch.service --no-pager -n 30
```

Klient ponawia tylko odczyt GET jeden raz po błędzie połączenia, timeoutcie
lub odpowiedzi 502/503/504. Nie powtarza automatycznie zapisów POST/PUT/DELETE
o nieznanym wyniku; po drugiej nieudanej próbie odczytu pokazuje błąd.
Proxy używa HTTPS przez HTTP/2 lub HTTP/1.1, bez HTTP/3/QUIC: w logach
przesyłania Community wystąpił błąd `Network blackhole detected` na HTTP/3.
Nagłówek `Alt-Svc: clear` usuwa zapamiętaną reklamę HTTP/3 w przeglądarce.

Pierwsze uruchomienie wymaga **jednego `./Restart` w uzgodnionym oknie serwisowym**,
aby działające API otrzymało obsługę opróżniania. Reload odmawia zatrzymania
starszego API, które jeszcze jej nie ma. Następne wdrożenia wykonuj przez
`./Reload`. Nie restartuje on edytora ani workera SDK, nie uruchamia migracji
i odmawia wdrożenia przy oczekujących lub zmienionych migracjach. Zmiany schematu,
zależności workera SDK i konfiguracji środowiska nadal wymagają `./Restart`;
Restart/Stop/rollback pozostają operacjami serwisowymi, nie bezprzerwowym Reloadem.
Nowe API zachowuje wymagane sieci stagingu (`ccc-staging_data`, `ccc-staging-edge`)
oraz opcjonalną sieć skanera `ccc-staging_antivirus`, jeśli ma ją aktywne API.
Brak wymaganej lub obecność innej sieci nadal blokuje Reload.
Restart dopuszcza wyłącznie migracje sprawdzone i zatwierdzone z dokładną sumą
SHA-256 w `scripts/vps-control.py`. Migracja zdjęć referencyjnych
`20261109120000_project_brief_reference_images` jest zatwierdzona: dodaje wyłącznie
znacznik pliku z wartością domyślną `false`, zachowując istniejące załączniki.
Jeżeli używasz ONLYOFFICE, przy pierwszym Restart ustaw `ONLYOFFICE_APP_URL` na
publiczny `APP_ORIGIN` obsługiwany przez Caddy i zakończ otwarte sesje edytora.
Reload odmawia używania adresu starego kontenera API dla dokumentów i callbacków:
ten adres przestałby działać po opróżnieniu kontenera.

Snapshot zawiera **wszystkie zapisane zmiany**, również niezakończone zmiany innych
czatów. Nie rozpoznaje autorstwa edycji: do wdrażania wyłącznie ukończonego czatu
potrzebne są osobne branche/worktree. Dalsza edycja po utworzeniu kopii nie wpływa
na build. Zmiana pliku podczas kopiowania powoduje bezpieczną odmowę i wymaga
ponowienia Reload. Błąd buildu pozostawia działającą wersję, a błąd weryfikacji
przywraca poprzedni routing i wznawia stary backend bez zabijania aktywnych operacji.

Stare kontenery z niedokończoną pracą pozostają w trybie draining; kolejny Reload
lub `python3 app/scripts/vps-control.py verify` zatrzymuje tylko te już bezczynne.
Stan aktywacji nowego API jest trwały także po restarcie procesu/hosta. Interfejs
Flutter release nie obsługuje Dart HMR: już otwartą stronę należy odświeżyć, aby
zobaczyć nową wersję UI; praca czatów po stronie serwera trwa niezależnie.

Utwórz osobną GitHub OAuth App dla każdego środowiska. Ustaw:

- Production Homepage URL: `https://<PRODUCTION_DOMAIN>`
- Production Authorization callback URL: `https://<PRODUCTION_DOMAIN>/api/auth/github/callback`
- Staging Homepage URL: `https://staging.copilotcontrolcenter.com`
- Staging Authorization callback URL: `https://staging.copilotcontrolcenter.com/api/auth/github/callback`

Po zatwierdzeniu zmian kodu uruchom `python3 scripts/create-deployment-env.py`
w chronionym terminalu. Skrypt pyta o domeny i ukrywa oba OAuth Client ID/Secret
podczas wpisywania, generuje odrębne losowe hasła PostgreSQL, klucze szyfrowania
i sekrety webhooków, a następnie tworzy trzy pliki z prawami `0600`. Obecne
pliki nigdy nie są nadpisywane; skrypt odmawia pracy przy brudnym drzewie Git.
Wygenerowane pliki nie są śledzone przez Git. Skrypt nie sprawdza DNS i nie
uruchamia kontenerów. Właściciel musi dodać rekordy A/AAAA dla domeny staging
i `editor.<domena-staging>` oraz `office.<domena-staging>` przed uruchomieniem Caddy.
Jeśli chronione pliki `.env.staging` lub `.env.proxy` zostały utworzone przed
dodaniem edytorów, dopisz do nich odpowiednio zmienne `EDITOR_URL`,
`ONLYOFFICE_URL`, `ONLYOFFICE_APP_URL`,
`ONLYOFFICE_INTERNAL_URL`, losowy `ONLYOFFICE_JWT_SECRET` (co najmniej 32 znaki)
oraz `EDITOR_DOMAIN` i `ONLYOFFICE_DOMAIN`. Nie umieszczaj tych plików w Git.

W plikach staging/production zachowaj różne `APP_PROXY_ALIAS`, bazy,
użytkowników, edge networks i losowe sekrety. `APP_IMAGE_TAG` jest ustawiany na
commit SHA źródła. `.env.proxy` zawiera nazwy domen i ścieżkę do aktywnego
Caddyfile. Utwórz sieci dopiero po wykonaniu backupu wymaganej konfiguracji
serwera i sprawdzeniu, że zachowano SSH.

Najpierw zbuduj Web i uruchom wyłącznie staging:

```bash
(cd mobile && flutter build web --release)
sudo docker network create ccc-staging-edge
sudo docker network create ccc-production-edge
sudo docker network create ccc-editor-edge
sudo env APP_ENV_FILE=.env.staging docker compose -p ccc-staging --env-file .env.staging up -d --build
sudo docker compose -f docker-compose.editor.yml -p ccc-staging-editor --env-file .env.staging up -d --build
```

Edytor klonuje publiczną gałąź `main` do osobnego wolumenu i tworzy lokalną
gałąź `phone-editor`. Wolumen `editor_workspace` zachowuje zmiany po odtworzeniu
kontenera; repozytorium nie jest automatycznie synchronizowane zdalnie.
Zaloguj się do Control Center i otwórz **Ustawienia → Edytor kodu**. Backend
wystawia wtedy na cztery godziny ciasteczko HttpOnly; proxy sprawdza je przy
każdym żądaniu do edytora. Caddy usuwa prefiks `/editor` przed przekazaniem
żądania do code-server. Nie wystawiaj jego portu bezpośrednio ani nie zmieniaj
`--auth none` bez utrzymania kontroli dostępu Caddy.

PoC ONLYOFFICE Docs Community jest osobną, self-hosted usługą pod
`https://office.<domena-staging>/`. Używa osobnego hosta, ponieważ Document Server
nie działa poprawnie pod prostym prefiksem ścieżki bez dodatkowego przepisywania
odpowiedzi proxy. Generator środowiska tworzy klucz JWT i ustawienia stagingowe;
przed uruchomieniem sprawdź, że `.env.staging` zawiera:

```text
ONLYOFFICE_URL=https://office.<domena-staging>/
ONLYOFFICE_APP_URL=http://control-center-staging-api:3000
ONLYOFFICE_INTERNAL_URL=http://control-center-staging-onlyoffice
ONLYOFFICE_JWT_SECRET=<losowy sekret o długości co najmniej 32 znaków>
ONLYOFFICE_IMAGE=onlyoffice/documentserver:<przypięta-wersja>
```

Port usługi nie jest publikowany na hoście; Caddy kieruje tylko domenę office do
Document Server. Uruchom ją wyłącznie w stagingu:

```bash
sudo docker compose -f docker-compose.onlyoffice.yml -p ccc-staging-onlyoffice --env-file .env.staging up -d
```

Edytor otwiera aktualny PDF bezpośrednio w przeglądarce. Podpisany callback
pobiera wynik wyłącznie z wewnętrznego Document Server, sprawdza jego PDF,
aktualność projektu i zapisuje go jako nową wersję zaszyfrowanego załącznika.
Ponowne otwarcie korzysta z aktualnej wersji; ręczny import nie jest wymagany.
Zmiany w czacie AI nie są jeszcze połączone z zaznaczeniem w ONLYOFFICE.

To PoC, nie zatwierdzenie wdrożenia produkcyjnego: Community jest na AGPLv3,
a FAQ ONLYOFFICE wskazuje osobne warunki Developer dla integracji edytora w
aplikacji. Przed produkcją wymagana jest weryfikacja licencji, przypięcie
konkretnego obrazu oraz decyzja, czy warunki są akceptowalne. Community ma też
limit 20 jednocześnie otwartych dokumentów. Usługa ma limit pamięci 4 GB; obecny
host stagingowy ma około 4 GB RAM, więc nie uruchamiaj jej na nim bez zwiększenia
zasobów i sprawdzenia współdziałania z pozostałymi kontenerami.


Po dodaniu rekordów DNS dla stagingu, `editor.staging.copilotcontrolcenter.com`
i `office.staging.copilotcontrolcenter.com` uruchom Caddy z domyślnym
`Caddyfile`, który kieruje staging i edytory wyłącznie do stagingu. Sprawdź
HTTPS, API, UI, rejestrację/logowanie oraz backup i restore na osobnej bazie staging:

```bash
sudo env PROXY_ENV_FILE=.env.proxy docker compose -f docker-compose.proxy.yml -p ccc-proxy --env-file .env.proxy up -d
bash scripts/backup-postgres.sh staging
bash scripts/restore-staging-backup-test.sh backups/staging/<backup>.dump
```

Po akceptacji raportu stagingu, backupu i rollbacku uruchom prywatny produkcyjny
stack API:

```bash
sudo env APP_ENV_FILE=.env.production docker compose -p ccc-production --env-file .env.production up -d --build
```

Zmień `CADDYFILE` w `.env.proxy` na `./Caddyfile.preproduction` i odtwórz tylko
kontener proxy; konfiguracja ta obsługuje staging, ale zwraca `503` dla
production podczas uzyskiwania i weryfikacji certyfikatu:

```bash
sudo env PROXY_ENV_FILE=.env.proxy docker compose -f docker-compose.proxy.yml -p ccc-proxy --env-file .env.proxy up -d --force-recreate caddy
```

Dopiero po sprawdzeniu certyfikatu przełącz `CADDYFILE` na
`./Caddyfile.production` i ponownie odtwórz Caddy. Tylko końcowy plik routuje
ruch production do API. Nie zmieniaj firewalla bez backupowania konfiguracji
i zachowania dostępu SSH.

Po utworzeniu aplikacyjnego stacku twórz i sprawdzaj backup PostgreSQL na stagingu
poleceniami `bash scripts/backup-postgres.sh staging` i
`bash scripts/restore-staging-backup-test.sh backups/staging/<backup>.dump`.
Restore tworzy osobną bazę testową i nigdy nie nadpisuje ani nie usuwa
istniejącej bazy. Lokalne backupy trzeba skopiować do zatwierdzonego przez
właściciela, szyfrowanego storage poza VPS przed produkcją.

W każdym wdrożeniu ustaw `APP_IMAGE_TAG` na niezmienny identyfikator commita
i zachowaj poprzednie obrazy pod ich tagami. Rollback wymaga przywrócenia
poprzedniego `APP_IMAGE_TAG` w `.env.production`, a następnie:

```bash
sudo env APP_ENV_FILE=.env.production docker compose -p ccc-production --env-file .env.production up -d --no-build
```

Wolumen bazy nie jest usuwany. Rollback jest bezpieczny tylko wtedy, gdy
poprzedni kod jest zgodny z już wdrożonymi migracjami. Nie cofaj migracji przez
kasowanie lub nadpisywanie bazy. Przed każdą zmianą produkcyjną wymagane są
zweryfikowany backup i sprawdzona procedura odtworzenia.

## Architektura i stan

Przeczytaj [ARCHITECTURE.md](ARCHITECTURE.md), [TASKS.md](TASKS.md) i
[PROJECT_STATUS.md](PROJECT_STATUS.md) przed wdrożeniem lub konfiguracją
zewnętrznych usług.