# Boty wykonawcze na Copilot SDK

Bot jest przypisany do **projektu i jego repozytorium**, nie do konta GitHub.
Lider zespołu nadal używa **OpenAI API**. Model wykonawcy działa przez
`@github/copilot-sdk`; pliki i testy powstają w odizolowanym kontenerze.

## 1. Przygotuj GitHub

1. Utwórz lub wybierz repozytorium z co najmniej jednym commitem.
2. Na koncie obsługującym SDK włącz uprawnienie do GitHub Copilot i sprawdź
   dostępny limit użycia. Organizacja musi zezwalać na Copilot CLI/SDK;
   w razie potrzeby administrator zatwierdza aplikację OAuth i dostęp SSO.
   Nie jest wymagany dawny endpoint GitHub Agent Tasks.
3. Dla logowania i dostępu aplikacji do repozytoriów utwórz aplikację OAuth:
   **GitHub → Settings → Developer settings → OAuth Apps → New OAuth App**.
   Ustaw adres strony aplikacji, a callback na
   `https://TWOJA-DOMENA/api/auth/github/callback`.
4. Zapisz Client ID i Client Secret wyłącznie w prywatnej konfiguracji serwera
   (`GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET`). Ustaw odpowiadający im
   `PUBLIC_API_URL`. Nie zapisuj sekretów w repozytorium.
5. W aplikacji połącz GitHub i wybierz konto integracji **projektu**.
   Aplikacja żąda `read:user repo`. Konto musi widzieć wybrane repozytorium,
   a do publikacji mieć prawo zapisu kodu i tworzenia PR.
   Konto integracji nie jest wybierane osobno dla każdego bota.

## 2. Skonfiguruj uwierzytelnienie SDK

Są dwa oddzielne zastosowania poświadczeń:

| Poświadczenie | Zastosowanie |
|---|---|
| Integracja GitHub projektu, zaszyfrowana w bazie | Odczyt repozytorium, branch, sesja modelu SDK, push i PR |
| `OPENAI_API_KEY` backendu | Lider, planowanie i analizy OpenAI |

1. Połącz konto GitHub w aplikacji i wybierz je wraz z repozytorium w
   konfiguracji projektu Source. Konto musi mieć dostęp do Copilot oraz
   uprawnienie zapisu do repozytorium. Token OAuth jest przechowywany
   zaszyfrowany i używany przez workera dla zadań tego projektu.
2. Nie konfiguruj wspólnego `COPILOT_GITHUB_TOKEN` na workerze ani nie
   przekazuj tokenów w poleceniach, URL-ach, logach lub formularzach botów.
   Szczegóły uwierzytelniania SDK:
   [dokumentacja GitHub Copilot SDK](https://github.com/github/copilot-sdk/blob/main/docs/auth/authenticate.md).

## 3. Uruchom backend i worker

1. Użyj Node.js 24 i istniejących lockfile:

   ```sh
   npm ci
   npm --prefix sdk-worker ci
   npm run db:generate
   npm run db:migrate
   ```

   Przed migracją wykonaj backup. Migracja `20261102160000_bot_project_sdk`
   zachowuje boty, ich etapy i projekty, usuwa powiązanie konta z botem
   i udostępnia stare etapy jako zadania SDK. Backend i worker muszą używać
   tego samego schematu.
2. Zbuduj obraz piaskownicy i przygotuj izolowany host workera zgodnie z
   [dokumentacją task-runnera](sdk-task-runner.md).
   Worker wymaga dostępu do Dockera; API i model **nie** otrzymują socketu.
   Kontenery z narzędziami nie mają sieci, sekretów ani katalogów hosta.
3. Skonfiguruj prywatne zmienne workera:

   ```dotenv
   DATABASE_URL=postgresql://...
   APP_ENCRYPTION_KEY=...
   SDK_TASK_EXECUTION_ENABLED=true
   ```

   Baza i klucz szyfrowania muszą odpowiadać backendowi. Worker potrzebuje
   dostępu do sieci dla SDK i GitHub, ale narzędzia modelu działają offline.
4. Uruchom `npm --prefix sdk-worker run task-runner` jako nadzorowaną usługę
   systemd na hoście workera. Sprawdź faktyczną nazwę skryptu w
   [package.json](../sdk-worker/package.json). Usługa ma działać także po
   zamknięciu terminala i otrzymywać SIGTERM przy zatrzymaniu.
5. Ustaw `SDK_TASK_EXECUTION_ENABLED=true` również w backendzie i uruchom go
   ponownie. Nie włączaj flagi przed przygotowaniem workera.
   `/api/capabilities` i panel sprawdzają świeży heartbeat kompatybilnego
   workera (`local-sdk`, `task-run:ready`), nie samo istnienie procesu.
6. Pozostaw `OPENAI_ANALYSIS_ENABLED=true` i prawidłowy `OPENAI_API_KEY`,
   jeżeli używasz lidera. SDK nie zastępuje lidera OpenAI.

## 4. Uruchom zadanie i potwierdź etap

1. Utwórz projekt, wybierz repozytorium i integrację GitHub projektu.
2. Utwórz bota wykonawczego w tym projekcie lub zespół z liderem OpenAI.
   Wybierz role, bez przypisywania kont GitHub do botów.
3. Dodaj zadanie z opisem plików i sposobem testowania.
4. Otwórz **Wynik SDK** / wykonanie zadania i uruchom je. Historia zawiera
   identyfikator sesji, zdarzenia, proponowane pliki i wynik testów.
5. Sprawdź pliki/testy i zatwierdź wynik. Niezaliczone lub niewykonane testy
   wymagają jawnego potwierdzenia; nie oznaczamy ich jako zaliczone.
6. Dla samodzielnego zadania etap otrzymuje `APPROVED`, zadanie `COMPLETED`;
   bot zapisuje wiadomość zwrotną oraz powiadomienie o ukończeniu.
   Dla aktywnej koordynacji zespołu dalsza akceptacja nadal należy do lidera.
7. Osobno wykonaj push na gałąź `ccc/...` i utwórz PR. Zatwierdzenie wyniku
   nie oznacza scalenia do main. W zespole nadal obowiązują bramki review/CI,
   zgody na test i publikację.

## 5. Rzeczywisty przykład kontrolny

[Skrypt example.ts](../sdk-worker/src/example.ts) tworzy nowy projekt z jednym
botem, uruchamia **rzeczywistą sesję SDK**, zleca plik `dzialam.txt` o treści
`działam\n` i test Node, zatwierdza wynik, publikuje oddzielną gałąź i PR.
Nie scala PR. Weryfikuje bajty pliku przez GitHub po SHA, zaliczenie testu,
status etapu/zadania, wiadomość i powiadomienie; zapisuje audyt.

Skrypt jest celowo ograniczony do autoryzowanego repozytorium
`kursap1906-lang/test`. Wymaga prywatnej konfiguracji workera oraz jawnych
zmiennych `CCC_APPROVED_SDK_EXAMPLE`, `CCC_APPROVED_SDK_EXAMPLE_PUBLISH=true`,
`CCC_SDK_EXAMPLE_ACCOUNT_ID`. Nie wolno używać cudzego profilu. Wynik JSON
`verified:true` jest potwierdzeniem dopiero po wszystkich kontrolach;
sam odczyt listy modeli nim nie jest.

## Problemy

- Brak workera: sprawdź usługę, Dockera, heartbeat oraz flagę po obu stronach.
- `SDK_AUTH_REQUIRED`: sprawdź, czy konto GitHub wybrane dla projektu ma dostęp do Copilot
  Copilot, politykę organizacji i SSO. Ponów jako nowe wykonanie.
- Brak dostępu do repozytorium: popraw integrację **projektu**, nie bota.
- Błąd testów: przejrzyj zdarzenia i pliki; nie deklaruj sukcesu bez dowodu.
- Brak powiadomienia zewnętrznego: wiadomość i powiadomienie są trwałe w
  aplikacji; e-mail/Discord/Telegram wymagają skonfigurowanego adaptera.

## Zweryfikowany przykład na stagingu

2 listopada 2026 wykonano rzeczywistą sesję SDK dla nowego projektu
**Copilot SDK — przykład 8cbb98a8** (profil Kursa), z dokładnie jednym botem.

- Plik: [`sdk-example-8cbb98a8/dzialam.txt`](https://github.com/kursap1906-lang/test/blob/ffbd4e608c366cba4e5610a7d57560790757cd6a/sdk-example-8cbb98a8/dzialam.txt),
  dokładna treść UTF-8: `działam\n`.
- Test Node: zaliczony przez narzędzie SDK, nie symulowany.
- Sesja: `04cfc27a-99d1-47a0-861d-4ea147f47063`.
- Etap: `APPROVED`; zadanie: `COMPLETED`.
- [PR #4](https://github.com/kursap1906-lang/test/pull/4): utworzony, **niescalony**;
  SHA main przed i po próbie był identyczny.
- Wiadomość bota oraz powiadomienie są zapisane w bazie aplikacji:
  „Etap został ukończony przez Copilot SDK: testy i wynik sprawdzono,
  właściciel zatwierdził etap. Zmiany nie zostały scalone do main.”
- Worker stagingu działa jako włączona usługa
  `ccc-staging-sdk-task-runner.service`; produkcji nie wdrażano.
  Na stagingu usługa i API współdzielą VPS, ale narzędzia modelu działają
  w oddzielnych kontenerach bez sieci i dostępu do hosta. Nie oznacza to
  pełnego rozdzielenia hostów; dla produkcji zalecany jest osobny host workera.

Walidacja: 229/229 testów jednostkowych backendu, 69/69 testów API/SDK
z rzeczywistą piaskownicą, 5/5 wybranych testów bazodanowych SDK/OpenAI,
53/53 testów API pod natywnym Node 24, test interfejsu przegląd/push/PR
oraz kontrola typów backendu i workera. Sprawdzono publiczny staging,
projekt z postępem 100% oraz widoczne powiadomienie o ukończeniu.
Starszy, szerszy zestaw integracyjny workspace zatrzymuje się na
niezwiązanym wymaganiu `BOT_PRO_REQUIRED`; nie deklarujemy jego zaliczenia.
Błąd nullable `initialDate` i nieaktualne oczekiwania przypisania konta
w testach zespołów naprawiono. Analiza i pełny zestaw testów zespołów
oraz test interfejsu SDK stanowią bramkę `Restart`.
`Start`, `Stop`, `Restart` i `Rollback` obsługują również istniejącą usługę
systemd workera, a wdrożenie zachowuje aktywną flagę wykonywania SDK.

To potwierdzenie dotyczy tego konkretnego przykładu i wdrożenia staging,
nie jest deklaracją zaliczenia testów dowolnych przyszłych aplikacji.
