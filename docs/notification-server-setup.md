# Uruchomienie powiadomień na serwerze — krok po kroku

Instrukcja dotyczy istniejącego wdrożenia staging pod
`https://staging.copilotcontrolcenter.com`. Backend aplikacji już zawiera
adaptery Discord, Telegram, SMTP i Web Push: nie uruchamiaj dodatkowego
procesu bota. Sekrety skonfiguruj na serwerze, a odbiorcy łączą własne konta
w ustawieniach aplikacji.

## 1. Przygotuj prywatny plik środowiska

1. Połącz się z VPS przez SSH kontem administracyjnym.
2. Otwórz **istniejący** `/srv/copilotcontrolcenter/app/.env.staging`
   swoim edytorem. Nie zastępuj go plikiem przykładowym: zawiera ustawienia
   bazy, logowania i klucz szyfrowania.
3. Uzupełnij poniższe grupy w tym pliku. Jeśli dana zmienna już występuje,
   edytuj ją zamiast dodawać drugą definicję.
4. Zachowaj istniejący `APP_ENCRYPTION_KEY`. Jego zmiana bez migracji
   uniemożliwia odczyt zapisanych sekretów.
5. Sprawdź, że oba adresy mają schemat HTTPS, bez końcowego `/`:

   ```dotenv
   APP_ORIGIN=https://staging.copilotcontrolcenter.com
   PUBLIC_API_URL=https://staging.copilotcontrolcenter.com
   ```

6. Ogranicz dostęp do pliku, zachowując właściciela używanego przez
   wdrożenie: `chmod 600 /srv/copilotcontrolcenter/app/.env.staging`.

Wszystkie wartości poniżej to **miejsca do uzupełnienia**, nie działająca
konfiguracja. Nigdy nie commituj tokenów, haseł ani kluczy prywatnych do
szablonów `.env.*.example`, dokumentacji lub repozytorium. Jeśli prawdziwe
sekrety trafiły do takiego pliku, unieważnij je u dostawcy i wygeneruj nowe;
samo usunięcie z pliku nie unieważnia sekretu.

## 2. Discord

1. Otwórz [Discord Developer Portal](https://discord.com/developers/applications).
2. Wybierz istniejącą aplikację centralnego bota albo utwórz **New Application**.
3. W **General Information** skopiuj **Application ID** do `DISCORD_CLIENT_ID`.
4. W **OAuth2** skopiuj **Client Secret** do `DISCORD_CLIENT_SECRET`.
   W **Redirects** dodaj dokładnie:

   ```text
   https://staging.copilotcontrolcenter.com/api/notifications/discord/callback
   ```

   Zapisz zmianę. Nie dodawaj zmiennej `DISCORD_REDIRECT_URI`: backend
   wylicza adres z `PUBLIC_API_URL`.
5. W **Bot** utwórz bota, jeśli go nie ma. **Reset Token** generuje token:
   zapisz go jako `DISCORD_BOT_TOKEN`. Nie myl go z OAuth Client Secret.
6. Do wysyłki przez REST API nie potrzebujesz Message Content Intent,
   dostępu Administrator ani osobnej sesji Gateway.
7. Dla wiadomości prywatnych użytkownik musi mieć możliwość otrzymywania
   DM od bota. Zwykle potrzebny jest wspólny serwer i włączone wiadomości
   prywatne od członków tego serwera; sama autoryzacja OAuth nie gwarantuje DM.
   Dodaj bota do swojego serwera przez instalację serwerową (`bot` scope).
   Dla dostawy do kanału nadaj botowi **View Channel** i **Send Messages**
   na wybranym kanale. Nie nadawaj Administrator.
8. Uzupełnij prywatny ENV:

   ```dotenv
   DISCORD_CLIENT_ID=ID_APLIKACJI
   DISCORD_CLIENT_SECRET=SEKRET_OAUTH_APLIKACJI
   DISCORD_BOT_TOKEN=TOKEN_CENTRALNEGO_BOTA
   ```

Po wdrożeniu użytkownik wybiera **Włącz** na kafelku Discord, loguje się
na oficjalnej stronie Discord i zatwierdza autoryzację. Po powrocie
wybiera **Wyślij test**. Domyślny odbiorca to DM. Jeśli Discord blokuje DM,
sprawdź wspólny serwer i ustawienia prywatności lub wybierz kanał
w rozwijanej konfiguracji. Wybranie serwera w aplikacji wymaga uprawnień
zarządzania tym serwerem.

## 3. Telegram

1. Otwórz oficjalnego [@BotFather](https://t.me/BotFather) w Telegramie.
2. Dla nowego bota wyślij `/newbot` i nadaj mu nazwę oraz unikalny username.
   Dla istniejącego wybierz go przez `/mybots`; jeśli token ujawniono,
   unieważnij go i wygeneruj nowy przez opcje BotFather.
3. Zapisz token jako `TELEGRAM_BOT_TOKEN`, a username **bez `@`** jako
   `TELEGRAM_BOT_USERNAME`.
4. Wygeneruj osobny sekret webhooka na swoim serwerze:

   ```sh
   openssl rand -hex 32
   ```

   Skopiuj wynik wyłącznie do prywatnego ENV. To nie jest token BotFather.
5. Uzupełnij całą grupę:

   ```dotenv
   TELEGRAM_BOT_TOKEN=TOKEN_OD_BOTFATHER
   TELEGRAM_BOT_USERNAME=NAZWA_BOTA_BEZ_MALPY
   TELEGRAM_WEBHOOK_SECRET=WYGENEROWANY_SEKRET_WEBHOOKA
   ```

6. Po ponownym wdrożeniu backendu (krok 6) zarejestruj webhook.
   Uruchom poniższy kod na VPS w katalogu aplikacji. Czyta prywatny ENV
   przez parser dotenv, bez wykonywania jego zawartości jako poleceń
   i bez umieszczania tokenu w historii powłoki lub argumentach procesu:

   ```sh
   cd /srv/copilotcontrolcenter/app
   node --input-type=module <<'JS'
   import { readFileSync } from 'node:fs';
   import { parse } from 'dotenv';
   const env = parse(readFileSync('.env.staging'));
   for (const key of ['PUBLIC_API_URL', 'TELEGRAM_BOT_TOKEN', 'TELEGRAM_WEBHOOK_SECRET']) {
     if (!env[key]) throw new Error(`Brak konfiguracji: ${key}`);
   }
   const endpoint = `https://api.telegram.org/bot${env.TELEGRAM_BOT_TOKEN}`;
   const response = await fetch(`${endpoint}/setWebhook`, {
     method: 'POST',
     headers: { 'content-type': 'application/json' },
     body: JSON.stringify({
       url: `${env.PUBLIC_API_URL.replace(/\/$/, '')}/api/webhooks/telegram`,
       secret_token: env.TELEGRAM_WEBHOOK_SECRET,
       allowed_updates: ['message'],
     }),
     signal: AbortSignal.timeout(15000),
   });
   const result = await response.json();
   if (!response.ok || result.ok !== true) {
     throw new Error('Telegram odrzucił rejestrację webhooka. Sprawdź token i adres HTTPS.');
   }
   console.log('Webhook Telegram zarejestrowany.');
   const check = await fetch(`${endpoint}/getWebhookInfo`, {
     signal: AbortSignal.timeout(15000),
   });
   const info = await check.json();
   if (!check.ok || info.ok !== true) throw new Error('Nie można sprawdzić webhooka.');
   console.log({
     url: info.result.url,
     pendingUpdates: info.result.pending_update_count,
     lastError: info.result.last_error_message ?? null,
   });
   JS
   ```

   Oczekiwany URL kończy się `/api/webhooks/telegram`. Nie ustawiaj
   `drop_pending_updates`: nie ma potrzeby kasować oczekujących zdarzeń.
7. Bot może mieć tylko jeden webhook: dla produkcji i staging użyj
   oddzielnych botów, aby środowiska nie nadpisywały sobie adresu.
8. Użytkownik wybiera **Włącz** w aplikacji, otwiera rozmowę i klika
   **Start**. Link wygasa po 10 minutach. Samo logowanie do Telegrama
   nie upoważnia bota do wysyłania wiadomości. Po połączeniu wyślij test.

Webhook wymaga publicznego HTTPS z ważnym certyfikatem i dostępem do
portu 443. Błąd 403 oznacza m.in. niezgodność `secret_token` z ENV;
404 wskazuje niewłaściwy adres lub routing proxy. Przy błędach 502
sprawdź zdrowie backendu. Nie uruchamiaj drugiego procesu `getUpdates`
dla tego samego bota, gdy webhook jest aktywny.

## 4. E-mail / SMTP

1. Wybierz dostawcę SMTP (własna poczta domenowa lub usługa wysyłkowa).
   W panelu dostawcy utwórz dane SMTP i zweryfikuj adres albo domenę nadawcy.
2. Dodaj w DNS rekordy SPF/DKIM podane przez dostawcę; skonfiguruj DMARC.
   Nie dodawaj drugiego niezależnego rekordu SPF dla tej samej domeny.
3. Pobierz host, użytkownika i hasło SMTP — nie klucz HTTP API,
   chyba że dostawca wyraźnie wymaga go jako hasła SMTP.
4. Uzupełnij:

   ```dotenv
   SMTP_HOST=HOST_OD_DOSTAWCY
   SMTP_PORT=587
   SMTP_USER=UZYTKOWNIK_SMTP
   SMTP_PASSWORD="HASLO_SMTP"
   SMTP_FROM=powiadomienia@twoja-domena.pl
   ```

   Port `587` używa STARTTLS, a `465` TLS od początku połączenia.
   Backend dopuszcza tylko te dwa porty i sprawdza certyfikat.
   `SMTP_FROM` to sam adres e-mail, bez nazwy typu `Nazwa <adres>`.
   Hasła zawierające `#` lub spacje ujmij w cudzysłów zgodnie z dotenv.
5. Sprawdź reguły firewalla i ograniczenia VPS: potrzebne jest wyjście
   do hosta SMTP na wybranym porcie oraz DNS. Nie otwieraj portu SMTP
   do swojego backendu od strony Internetu.
6. Po wdrożeniu użytkownik musi mieć adres w swoim profilu. Wybiera
   **Włącz** na kafelku E-mail i wpisuje kod z wiadomości (ważny 15 minut).
   Następnie **Wyślij test**. Adres odbiorcy pochodzi z konta, nie z ENV.
7. Jeśli nic nie dociera, sprawdź spam, weryfikację nadawcy, limity
   dostawcy i ewentualny tryb sandbox ograniczający odbiorców.

## 5. Przeglądarka / Web Push / PWA

1. Wygeneruj parę VAPID **raz**, na VPS:

   ```sh
   cd /srv/copilotcontrolcenter/app
   npm exec -- web-push generate-vapid-keys
   ```

2. Umieść ją tylko w prywatnym ENV:

   ```dotenv
   VAPID_PUBLIC_KEY=KLUCZ_PUBLICZNY_VAPID
   VAPID_PRIVATE_KEY=KLUCZ_PRYWATNY_VAPID
   VAPID_SUBJECT=mailto:administrator@twoja-domena.pl
   ```

   Nie generuj nowej pary przy każdym wdrożeniu. Po rotacji klucza
   użytkownicy muszą usunąć starą subskrypcję i ponownie włączyć push.
3. Po wdrożeniu otwórz aplikację bezpośrednio przez HTTPS.
4. Wybierz **Włącz** na kafelku przeglądarki lub PWA. Przy pierwszym
   uruchomieniu aplikacja wywołuje `Notification.requestPermission()`
   bezpośrednio z kliknięcia, przed rejestracją Service Workera i
   subskrypcji. Przeglądarka pokaże swoje pytanie o zgodę (lub własny
   dyskretny interfejs zgodnie z jej ustawieniami).
5. Wybierz **Zezwalaj**, a następnie **Wyślij test**.
   Nie trzeba wcześniej ręcznie włączać uprawnienia witryny.
6. Jeśli zgodę już udzielono, ponowne pytanie nie jest potrzebne.
   Jeśli ją **zablokowano**, strona nie może wymusić kolejnego pytania
   ani sama zmienić uprawnienia. Wtedy konieczna jest jednorazowa zmiana
   w ustawieniach witryny; przycisk pokazuje instrukcję.
7. Na iOS/iPadOS Web Push wymaga instalacji na ekranie początkowym
   i uruchomienia aplikacji z ikony. PWA i przeglądarka korzystają
   z jednego kanału Web Push, bez podwójnych wiadomości.

## 6. Zastosuj ENV i sprawdź działanie

1. Wypełnij każdą włączaną grupę zmiennych w całości. Niewykorzystywaną
   grupę zostaw całkowicie pustą; np. sam `SMTP_PORT` bez reszty
   konfiguracji powoduje błąd walidacji.
2. Dla tego wdrożenia staging uruchom:

   ```sh
   /root/copilotcontrolcenter/Reload
   ```

   Procedura tworzy nowy backend z prywatnego ENV i przełącza ruch.
   Zwykłe `docker restart` nie wczytuje zmienionego ENV.
   Jeśli procedura wskaże oczekujące migracje, nie omijaj kontroli:
   migracje wymagają przeglądu i procedury **Restart** z backupem.
3. Sprawdź:

   ```sh
   curl -fsS https://staging.copilotcontrolcenter.com/health/ready
   ```

   Oczekiwane: `"status":"ok"` i `"database":"connected"`.
4. Dla Telegrama wykonaj rejestrację webhooka z kroku 3.
5. W aplikacji: **Ustawienia → Powiadomienia**. Włącz główny przełącznik,
   odpowiedni kanał oraz wybrane kategorie: **Krytyczne**, **Ostrzeżenia**,
   **Informacje**, **Raporty**. Kategorie dotyczą wszystkich kanałów.
6. Wykonaj **Wyślij test** dla każdego kanału i sprawdź rzeczywiste
   otrzymanie wiadomości. Status przyjęcia przez usługę nie jest
   dowodem odczytania ani dostarczenia do skrzynki.
7. Sprawdź też rzeczywiste zdarzenie aplikacji, np. zakończenie etapu.
   **Wyłącz** wybrany kanał i potwierdź, że kolejne zdarzenie tam nie trafia.

**Włącz/Wyłącz** Discord, Telegram i E-mail zmienia preferencję konta,
bez ponownego logowania lub weryfikacji przy każdym włączeniu.
Web Push **Wyłącz** usuwa subskrypcję tego urządzenia, nie innych urządzeń;
przełącznik w konfiguracji Web Push dotyczy całego kanału konta.
Włączenie Web Push zapisuje subskrypcję i wznawia preferencję kanału.
Główny przełącznik pozostaje nadrzędny, a zmiana kanału nie włącza go
automatycznie.

Produkcja używa osobnego prywatnego `.env.production` i własnej domeny.
Nie wykonuj powyższego stagingowego Reload jako wdrożenia produkcji.
Dopasuj redirect Discord, webhook Telegram i URL API do środowiska.

Źródła: [Discord Developer Portal](https://discord.com/developers/applications),
[Telegram Bot API](https://core.telegram.org/bots/api#setwebhook),
[MDN: Notification.requestPermission](https://developer.mozilla.org/en-US/docs/Web/API/Notification/requestPermission_static).
