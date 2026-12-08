# Copilot Control Center - nowy VPS

Stan: 2026-10-27. Obsluga aplikacji odbywa sie lokalnie na nowym VPS.
Nie uruchamiac ponownie migracji stream ani historycznych skryptow restore.
Ten dokument zastepuje poprzednia instrukcje przygotowania migracji.

## Host i zakres

- Host: `169.58.42.185`, Ubuntu 26.04, amd64, hostname `vmi3703262`.
- Dostep administracyjny dziala; konto `ubuntu` ma UID/GID 1000 i nalezy
  do istniejacej grupy `docker`. Nie dodawano nowych uprawnien sudo.
- System nowego VPS, SSH, siec, machine-id, fstab, kernel, bootloader
  i baza pakietow hosta nie byly zastepowane starym systemem.
- To dzialajaca aplikacja, odtworzone dane i srodowisko developerskie,
  nie bootowalny klon systemu 1:1.
- Po zmianie polecenia przez wlasciciela nie wykonywano kolejnych polaczen
  do hosta zrodlowego. Start, Stop, Restart i rollback nie uzywaja SSH
  ani zadnego zdalnego hosta migracyjnego.

## Uporzadkowane katalogi

Katalog glowny: `/srv/copilotcontrolcenter`.
Wygodne wejscie roota: `/root/copilotcontrolcenter` jest symlinkiem do niego.

```text
copilotcontrolcenter/
  Start
  Stop
  Restart
  app/                       repozytorium i aktualny kod
  operations/                konfiguracja wydania i wyniki kontroli
    compose.runtime.yml
    current-release.json
    container-verification.json
    data-verification.json
  logs/                      prywatne logi polecen i kontroli
  tools/
    restore-helper.sh        historyczne narzedzie, nie uruchamiac w ciemno
  backups/                   root-only, nie publikowac
    archives/
      rootfs.tar.gz
      rootfs.tar.gz.sha256
    databases/               logiczne dumpy migracyjne i porownania licznikow
    migration/               manifesty, raporty pakietow, poprzedni handoff
    previous-target-data/    zachowane poprzednie dane Docker/containerd
    restore-staging/         juz rozpakowana paczka, pozostalosci stagingu
    releases/                dumpy i obrazy opisane dla kazdego Restart
```

Repozytorium zostalo przeniesione z `/home/ubuntu/copilot-control-center`
do `app/`. Stara sciezka jest symlinkiem kompatybilnosci: pozostawic go,
poniewaz istniejacy Caddy ma bind mount do pliku pod ta sciezka.
Pliki projektu nadal naleza do `ubuntu:ubuntu`; pliki env maja tryb 0600.

Usunieto tylko utworzone podczas tej pracy zbedne symlinki kompatybilnosci
z katalogu roota i `/var/tmp` oraz wlasny cache Pythona. Nie usuwano archiwum,
kopii baz, obrazow, wolumenow ani `previous-target-data`.
Katalogi `.ssh`, `.vscode-server`, `.copilot`, `.local`, cache narzedzi
i dane systemowe pozostaja we wlasciwych miejscach. Nie sa to smieci
do masowego usuniecia.

## Paczka jest juz rozpakowana

Archiwum ma 19166111494 bajty. Po przeniesieniu ponownie sprawdzono SHA256:

```text
80b742585df2f0af7fa11468e12d89896f4792a4958e62d6627da0dc7d1fbb01
```

Pierwotna kontrola gzip i struktury tar byla wykonana przed ta kontynuacja.
Dane aplikacji, `/home/ubuntu`, `/opt`, `/usr/local`, konfiguracja Dockera,
`/var/lib/docker` oraz `/var/lib/containerd` zostaly juz aktywowane.
Nie rozpakowywano ponownie calego archiwum na `/`.
Porzadkowanie przez przeniesienie katalogow na tym samym filesystemie
nie zmienia UID/GID, ACL, xattr ani symlinkow.

Nie odtwarzac hostowego urzadzenia `backingFsBlockDev`.
Nie usuwac whiteoutow overlayfs w containerd.
Historyczny `restore-stage` wskazuje teraz `backups/restore-staging`.
Staging po aktywacji nie jest niezalezna kompletna kopia rootfs;
oryginalnym zrodlem odzyskania pozostaje archiwum.

## Codzienna obsluga

Migracja `20261101110000_community_bots` jest zatwierdzona przez dokladna
sume SHA-256 w `scripts/vps-control.py`. Wykonuje sie w jednej transakcji:
dodaje prywatne domyslnie definicje spolecznosciowe i tabele wlasnych
elementow, zachowujac przygotowany katalog jako oficjalny. Wymaga `Restart`,
nie `Reload`. Procedura tworzy backup, sprawdza migracje na odizolowanej kopii
bazy i porownuje liczniki istniejacych tabel przed i po migracji.
Migracja `20261101130000_workspace_automation` dodaje do konta pole JSONB
z domyslna wartoscia `{}`; rowniez ma zatwierdzona sume kontrolna i wymaga
`Restart`. Domyslne zachowanie automatyzacji okresla kod aplikacji.
Migracja `20261101150000_account_roles_and_soft_deletes` dodaje role kont
oraz znaczniki usuniecia botow, projektow i zespolow. Nie usuwa tabel ani
rekordow; jej suma SHA-256 jest jawnie zatwierdzona w `scripts/vps-control.py`.
Wymaga `Restart`, ktory najpierw sprawdza ja na odizolowanej kopii bazy.

Migracja `20261102170000_team_templates_project_types` dodaje typ projektu
z zachowujaca dotychczasowe zachowanie wartoscia `APPLICATION_CREATION`
oraz liste definicji botow szablonu zespolu. Liste uzupelnia na podstawie
istniejacych czlonkostw i definicji; nie usuwa projektow, zespolow ani botow.
Jej dokladna suma SHA-256 zostala sprawdzona i zatwierdzona.
`Restart` nadal wymaga testu na kopii bazy, backupu i kontroli licznikow.

Jako root:

```bash
cd /root/copilotcontrolcenter
./Start
./Stop
./Restart
```

Z konta `ubuntu` mozna uzyc tych samych plikow w
`/srv/copilotcontrolcenter`; wymagane podniesienie uprawnien odbywa sie
przez istniejace sudo. Nie ustanawiano bezhaslowego sudo.

- **Start**: startuje zachowane kontenery, najpierw baze, potem API,
  metadane SDK, edytor i Caddy oraz istniejaca usluge systemd
  `ccc-staging-sdk-task-runner.service`. Sprawdza nowy heartbeat workera.
  Niczego nie buduje i nie migruje.
- **Stop**: zatrzymuje worker systemd i kontenery stagingu, z baza na koncu.
  Wspolny Caddy pozostaje uruchomiony, aby nie zatrzymywac produkcji.
  Nie usuwa kontenerow, danych ani sieci. SSH i inne uslugi hosta dzialaja.
  Publiczna aplikacja jest wtedy niedostepna.
- **Restart**: buduje i wdraza kod z `app/`, takze niezacommitowane zmiany.
  Nie wykonuje `git pull`, push ani operacji na galeziach.
  Zmiany trzeba zapisywac w `app/`, nie w archiwum ani kopii stagingowej.
  Dzialajaca aplikacja pozostaje dostepna podczas builda; przelaczenie
  wymaga krotkiej przerwy.

Przebieg Restart:

1. Sprawdza historie i checksumy migracji. Odmawia automatycznego
   uruchomienia nieprzejrzanych nowych migracji.
2. Tworzy stabilny snapshot sledzonych i nieignorowanych nowych plikow,
   uwzgledniajac lokalne zmiany. Z niego wykonuje analize Fluttera
   i wszystkie testy zespolow oraz test przegladu/push/PR SDK.
3. Odkłada wygenerowany cache Fluttera i poprzedni web build do kopii
   danego wydania. Nie uzywa stampow kompilacji ze starymi sciezkami.
4. Buduje Flutter web release i sprawdza obecnosc niepustych
   `index.html`, `flutter_bootstrap.js`, `main.dart.js`, manifestu fontow.
5. Buduje obrazy API, migratora i SDK workera z tagiem `vps-...`.
   Uzywa istniejacego Dockerfile, lockfile i lokalnego obrazu Node.
   Nie przebudowuje edytora ani bazy.
6. Wykonuje pelny zestaw testow jednostkowych backendu w kontenerze bez sieci, sekretow
   i dostepu do produkcyjnej bazy.
7. Sprawdza, ze nowa konfiguracja zachowuje dokladnie DATABASE_URL
   i APP_ENCRYPTION_KEY dotychczasowych API i workera. Zachowuje tez
   aktywna wartosc SDK_TASK_EXECUTION_ENABLED, zamiast wylaczac boty
   przez starsza wartosc w pliku srodowiskowym.
8. Robi dump `pg_dump -Fc`, sprawdza `pg_restore --list` i checksum.
   Plik `.partial` staje sie `.dump` dopiero po powodzeniu kontroli.
9. Jezeli konieczne sa przejrzane migracje, sprawdza je najpierw
   na osobnej, tymczasowej bazie odtworzonej z dumpa. Ta baza testowa
   jest usuwana po sprawdzeniu; produkcyjna baza nie jest usuwana.
10. Zatrzymuje worker systemd i procesy stagingu (bez wspolnego proxy), robi drugi dump
    `before-switch/database.dump` - dokladny punkt rollbacku.
11. Stosuje tylko konieczne zatwierdzone migracje i porownuje
    liczby rekordow we wszystkich istniejacych tabelach danych.
12. Przelacza tylko API i worker przez Compose `--no-deps --no-build`,
    przywraca edytor i worker systemd, sprawdza nowy heartbeat SDK oraz
    dwukrotnie sprawdza health i publiczne HTTPS.
13. Sprawdza hash publicznego JS i manifestu wzgledem lokalnego builda,
    identyfikator `deployment.json` oraz odmowe wejscia do edytora bez sesji.
14. Dopiero po powodzeniu zapisuje `operations/current-release.json`,
    wskazujac kanoniczny kontener API zamiast poprzedniego kontenera Reload.

Przeglad migracji z 2026-10-29 obejmuje `notification_adapters`,
`sdk_task_runner` i `account_tokens`: dodaja nowe tabele oraz kolumne
`AiAnalysis.walletReservation` z wartoscia domyslna `false`, bez usuwania
istniejacych danych. Ich dokladne SHA256 sa zatwierdzone w
`APPROVED_MIGRATIONS`. Zmiana SQL lub kolejna nieprzejrzana migracja nadal
blokuje Restart; nie nalezy obchodzic tej kontroli. Test na kopii bazy
i backup przed przelaczeniem pozostaja wymagane.

Kolejny przeglad obejmuje `team_leader_display_name` (zmienia tylko trzy
stare nazwy botow z `automation.kind = OPENAI_TEAM_LEADER`),
`notification_center` (cztery nowe tabele z indeksami i kluczami obcymi),
`project_brief_checkpoints` (nowa tabela checkpointow) oraz
`project_brief_workflow_controls` (nowe wartosci enum i dodatkowe kolumny).
Migracje nie usuwaja tabel, kolumn ani rekordow. Zatwierdzono ich konkretne
SHA256; kazda pozniejsza zmiana SQL ponownie blokuje Restart. Migracja nazw
aktualizuje tez `Bot.updatedAt`, ale nie zmienia liczby rekordow.

Przeglad `20261030200000_bot_quality_feedback` zatwierdza dokladny SHA256
migracji dodajacej enum ocen, trzy tabele miernikow i feedbacku, indeksy
oraz klucze obce. Nie zmienia ani nie usuwa istniejacych rekordow.
Przy tej zmianie schematu nalezy jednorazowo uzyc `./Restart`: `./Reload`
celowo nie wykonuje migracji. Po wdrozeniu schematu mozna ponownie uzywac
`./Reload` dla zmian kodu bez zmian bazy.

Polecenia maja wspolna blokade, wiec dwa wdrozenia nie uruchomia sie rownolegle.
Blad builda nie zatrzymuje dzialajacej wersji. Blad po przelaczeniu
przywraca poprzednie obrazy i jawnie konczy polecenie bledem.
Nie ma automatycznego destrukcyjnego cofania bazy.
Log kazdego polecenia jest prywatny (0600).

Implementacja: [vps-control.py](../scripts/vps-control.py).
Testy zabezpieczen: [test-vps-control.py](../scripts/test-vps-control.py).
Wykonano 11 testow zabezpieczen polecen cyklu zycia.
Konfiguracja wydania: [compose.runtime.yml](../../operations/compose.runtime.yml).
Stan tagow: [current-release.json](../../operations/current-release.json).
Nie uzywac golej komendy `docker compose up` do nowego wdrozenia:
plik `.env.staging` zachowuje stary APP_IMAGE_TAG, a aktualne tagi
sa przekazywane przez runtime override skryptu.
Hashe zasobow sa zapisywane trwale w `asset-hashes.json` danego wydania.
Start sprawdza te hashe, nie zmienne pliki roboczego builda; nieudany
pozniejszy build nie psuje mozliwosci uruchomienia poprzedniej wersji.

## Dane i historia uruchomienia

Przed rezygnacja z dalszych kontaktow ze zrodlem zabezpieczono swiezy
dump bazy oraz osobny logiczny dump bazy odtworzonej z archiwum.
Zweryfikowano transfer, wynik `pg_dump`, `pg_restore --list` i SHA256.
Swiezy dump zaimportowano atomowo z kontrola bledow.
Oba pierwotne dumpy mialy identyczny SHA256:

```text
4d59888e65903e813e0aa6d0c0117b3a349e14ed9a3d997c520715f53a2afcfd
```

Historyczny raport licznikow zawiera 84 wiersze: 42 wygenerowane polecenia
SQL i 42 wyniki, a nie 84 tabele. Przed aktualizacja bylo 41 tabel danych
oraz `_prisma_migrations`. Porownanie wszystkich 41 pierwotnych tabel
danych nadal potwierdza zgodnosc liczby rekordow.

Po poleceniu budowania najnowszego kodu konieczne okazaly sie dwie migracje:

- `20261027093000_roadmap_graph_tasks`
- `20261027100000_openai_runtime_messages`

Najpierw przeszly na odizolowanej kopii, potem na bazie aplikacji.
Dodano m.in. pola roadmapy i nowa tabele `AiCostPolicy`. Obecnie sa
42 tabele danych i `_prisma_migrations`, bez oczekujacych migracji.
Zachowano 1 konto uzytkownika, 3 zespoly, 3 projekty oraz liczby
rekordow ustawien, kont powiazanych, zadan i pozostalych danych.
Nie zmieniano APP_ENCRYPTION_KEY. Nie ujawniano danych uzytkownikow
ani wartosci sekretow.

Pierwsze wdrozenie aktualnego kodu zostalo automatycznie wycofane:
Flutter zglosil udany build, ale brakowalo bootstrapu JS.
Po odlozeniu przeniesionego cache kompilacji czysty build wytworzyl
wszystkie pliki. Dodano kontrole kompletnosci przed budowaniem obrazow.
Nie uznano pierwszej, nieudanej proby za sukces.

Zachowano niezacommitowane zmiany:

- `mobile/lib/src/features/workspace/workspace_teams_page.dart`
- `mobile/test/live_workspace_teams_test.dart`

Ich SHA256 sa zgodne z wartosciami sprzed porzadkowania. Publiczny build
zawiera te zmiany. Commit bazowy pozostaje
`bc520075e41bc860b9da125bb338e912edf417da`,
galaz `feature/openai-team-orchestration`. Nie wykonywano commit ani push.

## Potwierdzone kontrole

- Piec uslug aplikacji: running.
- Baza, API, worker i Caddy: healthy. Edytor nie ma healthchecka;
  odpowiedz wewnetrznego HTTP jest sprawdzana osobno.
- Publiczne `https://staging.copilotcontrolcenter.com/health/ready`:
  HTTP 200, `{"status":"ok","database":"connected"}`.
- Publiczny Flutter UI, bootstrap, main JS i manifest fontow: HTTP 200;
  hashe zgodne z nowym buildem.
- Rzeczywista przegladarka renderuje ekran logowania Fluttera, tytul
  `Copilot Control Center`, element `flutter-view` i canvas.
  Anonimowa odpowiedz 401 podczas sprawdzania sesji jest oczekiwana.
- `https://editor.staging.copilotcontrolcenter.com/editor/`: HTTP 401
  bez uwierzytelnienia. Nie obchodzono bramki logowania.
- A obu domen: `169.58.42.185`. Brak AAAA.
- TLS zweryfikowany bez `--insecure`; certyfikaty Let's Encrypt.
  Waznosc stagingu do 2027-01-17, edytora do 2027-01-21.
- Caddy publikuje 80/tcp, 443/tcp i 443/udp na IPv4/IPv6.
  HTTP przekierowuje do HTTPS. Hostowy Caddyfile i bind mount sa zgodne.
- Sieci `ccc-staging-edge`, `ccc-editor-edge`, `ccc-production-edge`
  i wewnetrzna `ccc-staging_data` zachowane.
- Wolumeny PostgreSQL, edytora i certyfikatow Caddy zachowane.
  Nie publikowano bazy ani edytora bezposrednio na portach hosta.
- Rzeczywiste `./Stop` i `./Start` przeszly; wszystkie 42 liczniki tabel
  danych pozostaly identyczne. SSH nadal sluchalo na porcie 22.
- Brak restart-loop; RestartCount=0 dla wszystkich pieciu uslug.
  Kontrola logow po starcie: zero wpisow poziomu error/fatal/panic.
- Wszystkie piec uslug ma `restart: unless-stopped`.
  Docker i containerd sa active i enabled.
  Nie wykonywano reboot hosta; potwierdzono konfiguracje autostartu
  i rzeczywisty restart aplikacji, nie test rozruchu calej maszyny.
- Kontener `stupefied_hamilton` pozostaje zatrzymany; nie jest czescia aplikacji.
- UFW byl juz inactive i nie byl wylaczany podczas tej pracy.
  Reguly nftables Dockera i dostep SSH pozostaly zachowane.
- Nie uruchamiano testowych botow, platnych wywolan AI, branchy ani PR.
  Testy backendu uruchomiono z `--network none`.

Wyniki maszynowe sa w `operations/container-verification.json`
i `operations/data-verification.json`; logi w `logs/`.
Ostatni w pelni sprawdzony Restart wdrozyl `vps-20261027-223429`.
Powtorne wywolanie Start bylo idempotentne i takze przeszlo kontrole HTTPS.

## Srodowisko i roznice wersji

- Docker: 29.1.3, driver overlayfs; zachowano takze dane containerd.
- Compose: 2.40.3+ds1-0ubuntu1.
- Hostowy containerd: 2.2.2-0ubuntu1.2 zamiast 2.2.2-0ubuntu1.1.
- API: Node 24.22.1; lokalny Node uzytkownika: 24.22.0.
- PostgreSQL w kontenerze: 17.11.
- Flutter: 3.47.7, Dart: 3.13.5.
- Systemd/libsystemd/libudev na nowym hoscie: 259.9-0ubuntu0.1
  zamiast 259.5-0ubuntu3.4.
- Kernel nowego VPS: 7.0.0-38-generic; nie wymuszano zmian pakietow
  kernela ani pakietow specyficznych dla starego dostawcy.
- Przyklady pozostalych zachowanych nowszych pakietow:
  apparmor 5.0.2-0ubuntu1~26.04.1 zamiast 5.0.0~beta1-0ubuntu7,
  base-files 14ubuntu6.2 zamiast 14ubuntu6.1,
  cloud-init 26.1-0ubuntu3~26.04.1 zamiast 26.1-0ubuntu2,
  grub 2.14-2ubuntu2.1 zamiast 2.14-2ubuntu2,
  snapd 2.77.1+ubuntu26.04.2 zamiast 2.76+ubuntu26.04.3.

Pelny wykaz kazdej roznicy i zachowanych pakietow dostawcy:
[package-final-differences.tsv](../../backups/migration/package-final-differences.tsv).
Wczesniejsze instalacje 24 brakujacych pakietow sa opisane w
`backups/migration/apt-environment-install.log`. `dpkg --audit` jest czyste.
Nie wykonywano downgrade bibliotek, systemd, sieci ani bootloadera.

Narzedzia developerskie naleza do `ubuntu` i sa w `/home/ubuntu/.local`.
Do `.profile` dodano PATH do istniejacego Node i Fluttera.
Sprawdzono node, npm, Flutter, Dart oraz Docker z konta `ubuntu`.
Nie instalowano drugiego Node ani PostgreSQL na hoscie.
Budowanie uzywa dzialajacego lokalnego buildera legacy, bo brak buildx;
Docker wypisuje ostrzezenie o jego przyszlym wycofaniu.
Build z istniejacego lockfile zglosil takze 1 moderate dependency advisory
oraz ostrzezenie Fluttera dotyczace CupertinoIcons; nie wykonywano
automatycznego `npm audit fix` ani niezleconych zmian zaleznosci.

## Bezpieczny rollback bez innego VPS

Rollback obrazow nie cofa ani nie kasuje danych:

```bash
cd /srv/copilotcontrolcenter
sudo python3 app/scripts/vps-control.py rollback --release vps-RRRRMMDD-HHMMSS
```

Podac nazwe katalogu wydania, ktorego poprzednie obrazy maja zostac
przywrocone. Skrypt bierze `previous-images.json` z
`backups/releases/<wydanie>/`, sprawdza klucz szyfrowania i polaczenie bazy,
przelacza API/worker i sprawdza HTTPS. Obrazy nie sa pobierane z rejestru.
Pierwsza proba wdrozenia przetestowala automatyczny rollback obrazow
w rzeczywistosci; poprzednia aplikacja wrocila do healthy.

Jesli potrzebne jest cofniecie danych, nie importowac niczego w ciemno.
Zatrzymac proxy i procesy zapisujace, pozostawic baze uruchomiona,
wykonac dodatkowy dump aktualnego stanu i zweryfikowac SHA256 oraz
`pg_restore --list` wybranego dumpa. Nastepnie, swiadomie akceptujac utrate
zapisow nowszych od dumpa, wykonac `pg_restore --clean --if-exists
--exit-on-error --single-transaction` z POSTGRES_USER/POSTGRES_DB
pobranymi wewnatrz kontenera, bez drukowania sekretow.
Dobierac obrazy zgodne ze schematem z dumpa.

Dokladny punkt sprzed przelaczenia:
`backups/releases/<wydanie>/before-switch/database.dump`.
Oryginalny APP_ENCRYPTION_KEY musi pozostac ten sam co dla tej bazy.
Nie usuwac kopii przed potwierdzeniem rollbacku i porownaniem danych.
Nie uzywac `docker system prune`, `compose down -v`, masowego `rm`
ani ponownego restore calego rootfs na dzialajacym hoscie.
