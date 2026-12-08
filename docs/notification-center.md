# Centrum powiadomień

[Konfiguracja serwera krok po kroku](./notification-server-setup.md) opisuje
utworzenie botów, SMTP, VAPID, rejestrację webhooka i sprawdzenie dostawy.

Centrum powiadomień dostarcza wiadomości do konta użytkownika przez Web Push,
Discord, Telegram i centralny serwer SMTP. Przeglądarka i zainstalowana PWA
korzystają z jednej subskrypcji Web Push na instalację; nie konfiguruj ich jako
oddzielnych kanałów. Status „przyjęte” oznacza, że dostawca przyjął wiadomość,
a nie że użytkownik ją przeczytał.

Dzwonek w panelu otwiera **Powiadomienia** z rzeczywistymi zdarzeniami konta,
ich treścią, datą i stanem odczytu. Lista odświeża się co 30 sekund oraz
ręcznie; starsze zdarzenia można wczytywać partiami. Ta sama lista jest
dostępna pod `/notifications`, także po otwarciu linku z Web Push lub e-maila.
Nie zależy od podłączenia lokalnego SDK.

W ustawieniach w zakładce **Powiadomienia** kliknij kafelek kanału lub
**Konfiguruj**, aby rozwinąć jego konfigurację. Panel pokazuje instrukcję
połączenia, dostępne akcje aktywacji, testowania i rozłączania oraz ostatnią
dostawę. Ponowne kliknięcie zwija panel, a wybór innego kafelka przełącza
konfigurację. Kafelki można otworzyć również bez konfiguracji dostawcy na
serwerze — wtedy panel wyjaśnia blokadę aktywacji i testowania.
Przełącznik kategorii pod kafelkami dotyczy wszystkich kanałów.

Subskrypcja jest przypisana do konta i urządzenia, a nie do krótkotrwałej sesji
logowania. Pozostaje aktywna po wylogowaniu, aby dostarczać powiadomienia w
tle; użytkownik może ją usunąć przez **Wyłącz** na kafelku Web Push/PWA lub cofając
zgodę w przeglądarce. Usunięcie konta usuwa również jego subskrypcje przez
kaskadę bazy danych. Na urządzeniu współdzielonym wyłącz push przed
wylogowaniem.

## Konfiguracja środowiska

Wszystkie wartości sekretne ustaw wyłącznie w środowisku backendu. Nie
umieszczaj ich w aplikacji Flutter ani w plikach `mobile/web`.
Na wdrożeniu Docker produkcyjny backend pobiera je z prywatnego
`.env.production` w katalogu `app` (staging z `.env.staging`). Przykładowe
szablony to [`.env.production.example`](../.env.production.example) i
[`.env.staging.example`](../.env.staging.example). Nie commituj prywatnych
plików `.env.*`.

Discord Redirect URI ustaw dokładnie na
`${PUBLIC_API_URL}/api/notifications/discord/callback`. Nie dodawaj
`DISCORD_REDIRECT_URI` do ENV — backend wylicza callback z `PUBLIC_API_URL`.

| Zmienna | Wymagana do | Uwagi |
| --- | --- | --- |
| `APP_ENCRYPTION_KEY` | Wszystkich integracji | Istniejący 32-bajtowy klucz aplikacji, używany do szyfrowania subskrypcji i tokenów OAuth. |
| `VAPID_PUBLIC_KEY` | Web Push/PWA | Klucz publiczny VAPID, bez paddingu Base64URL. |
| `VAPID_PRIVATE_KEY` | Web Push/PWA | Klucz prywatny VAPID, bez paddingu Base64URL. |
| `VAPID_SUBJECT` | Web Push/PWA | `mailto:adres@example.com` albo adres HTTPS administratora. |
| `SMTP_HOST` | Email | Host centralnego serwera SMTP. |
| `SMTP_PORT` | Email | `465` (TLS) albo `587` (STARTTLS). |
| `SMTP_USER` | Email | Konto nadawcze backendu. |
| `SMTP_PASSWORD` | Email | Hasło lub sekret konta nadawczego. |
| `SMTP_FROM` | Email | Zweryfikowany adres nadawcy. |
| `DISCORD_CLIENT_ID` | Discord | ID aplikacji Discord. |
| `DISCORD_CLIENT_SECRET` | Discord | OAuth2 client secret. |
| `DISCORD_BOT_TOKEN` | Discord | Token centralnego bota, przechowywany tylko na backendzie. |
| `TELEGRAM_BOT_TOKEN` | Telegram | Token centralnego bota. |
| `TELEGRAM_BOT_USERNAME` | Telegram | Nazwa bota bez `@`. |
| `TELEGRAM_WEBHOOK_SECRET` | Telegram | Losowy sekret nagłówka webhooka, co najmniej 32 znaki. |

Grupy zmiennych dostawcy należy ustawiać w całości. Po zmianie środowiska
zrestartuj backend. Klucz VAPID można wygenerować z zainstalowanego pakietu:

```sh
npx web-push generate-vapid-keys
```

Włącz powiadomienia dopiero po wdrożeniu HTTPS oraz publicznego API. Service
Worker wymaga bezpiecznego kontekstu i jest udostępniany pod
`/notifications/notification-sw.js`.
Po wcześniejszym zablokowaniu zgody przeglądarka nie pozwala stronie
internetowej otworzyć swoich wewnętrznych ustawień. Użytkownik musi zmienić
uprawnienie witryny przy pasku adresu, a następnie odświeżyć status w aplikacji.
Przy pierwszym kliknięciu **Włącz** pytanie o zgodę jest wywoływane
automatycznie, przed rejestracją subskrypcji. Przyciski **Włącz/Wyłącz**
są dostępne bez rozwijania kafelków, także dla E-mail i Web Push/PWA.
Wyłączenie Web Push usuwa subskrypcję tylko bieżącego urządzenia;
przełącznik preferencji w konfiguracji dotyczy wszystkich urządzeń konta.

## Discord

1. Utwórz aplikację i bota w Discord Developer Portal. Skonfiguruj OAuth2
   redirect URI na
   `${PUBLIC_API_URL}/api/notifications/discord/callback`.
2. Ustaw `DISCORD_CLIENT_ID`, `DISCORD_CLIENT_SECRET` oraz
   `DISCORD_BOT_TOKEN` na backendzie.
3. Użytkownik klika **Włącz** bezpośrednio na kafelku i zatwierdza OAuth2
   na oficjalnej stronie Discord (loguje się tam, jeśli to konieczne).
   Po powrocie widzi ustawienia powiadomień. Aplikacja używa
   zweryfikowanej tożsamości Discord; nick ani link zaproszenia nie łączą kont.
   Nazwa użytkownika jest pobierana automatycznie po autoryzacji — nie wpisuj
   nicku ani tokenu bota w ustawieniach konta.
4. Wybierz serwer, na którym użytkownik ma uprawnienia zarządzania. Jeśli bota
   jeszcze tam nie ma, dodaj centralnego bota przez link instalacyjny zwrócony
   przez aplikację. Bot potrzebuje dostępu do kanału oraz praw wyświetlania i
   wysyłania wiadomości. Sam link zaproszenia nie wskazuje kanału docelowego;
   aplikacja pobiera dostępne kanały po dodaniu bota i pozwala wybrać jeden.
5. Wybór kanału jest opcjonalny w rozwijanej konfiguracji.
   **Wyślij test** sprawdza realne wysłanie przez bot
   token. Powiadomienia bez wybranego kanału są wysyłane jako DM do połączonego
   użytkownika, jeśli bot może do niego napisać.
   **Wyłącz** wstrzymuje wysyłkę bez usuwania połączenia; **Włącz** ją wznawia.
   **Rozłącz** w konfiguracji usuwa połączenie. Ponowna autoryzacja ustawia
   odbiorcę na DM i włącza preferencję Discord, nie zmieniając pozostałych
   kanałów ani głównego przełącznika.

## Telegram

1. Utwórz bota przez BotFather i ustaw `TELEGRAM_BOT_TOKEN` oraz
   `TELEGRAM_BOT_USERNAME`.
2. Ustaw losowy `TELEGRAM_WEBHOOK_SECRET`, a webhook bota wskaż na
   `https://<PUBLIC_API_URL>/api/webhooks/telegram` z tym sekretem jako
   `secret_token`. Przykład konfiguracji (token pobiera się z sekretów
   środowiska, nie z kodu aplikacji):

   ```sh
   curl -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/setWebhook" \
     --data-urlencode "url=${PUBLIC_API_URL}/api/webhooks/telegram" \
     --data-urlencode "secret_token=${TELEGRAM_WEBHOOK_SECRET}"
   ```

3. Użytkownik klika **Włącz** bezpośrednio na kafelku. Aplikacja od razu
   otwiera prywatną rozmowę z centralnym botem, bez dodatkowego wyboru.
   Użytkownik loguje się w Telegramie, jeśli trzeba, i klika **Start**.
   Samo logowanie nie wystarczy do uruchomienia wysyłki. Do otrzymania
   potwierdzenia z webhooka interfejs nie pokazuje kanału jako włączonego.
   Jednorazowy token jest ważny 10 minut. Nazwa Telegram jest pobierana
   automatycznie z potwierdzającego konta; sam nick nie wystarcza do
   dostarczenia wiadomości przez Bot API. Dla grupy użyj linku grupowego;
   łączący użytkownik musi być administratorem grupy.
   Połączenie grupy pozostaje opcjonalną akcją w rozwijanej konfiguracji.
   Potwierdzenie połączenia włącza preferencję Telegram bez zmiany innych
   kanałów i głównego przełącznika. **Wyłącz** wstrzymuje wysyłkę,
   **Włącz** ją wznawia, a **Rozłącz** usuwa połączenie.
4. **Wyślij test** weryfikuje przyjęcie wiadomości przez Telegram. Jeśli
   odbiorca zablokuje bota, błąd dostawy zostanie zapisany; po odłączeniu
   niedostępnego czatu należy połączyć go ponownie.

## SMTP i weryfikacja adresu email

Skonfiguruj kompletną grupę `SMTP_*`. Użytkownik włącza kanał bez wpisywania
ustawień SMTP; aplikacja automatycznie używa adresu przypisanego do konta i
wysyła na niego jednorazowy kod weryfikacyjny. Adres odbiorczy nie jest
ustawiany osobno w preferencjach powiadomień. Po zmianie adresu konta wymagana
jest ponowna weryfikacja. Kod wygasa po 15 minutach, a endpointy mają
ograniczenie liczby prób. Test wysyła rzeczywisty email przez centralny serwer.

## API i baza danych

Migrację `20261029190000_notification_center` wdrażaj razem ze standardowym
poleceniem `npm run db:migrate` z katalogu `app`.
Oczekujące dostawy są trwałe w `NotificationDeliveryLog`; proces backendu
sprawdza je cyklicznie i używa warunkowego przejęcia rekordu, ograniczonej
liczby prób oraz wykładniczego opóźnienia.

Uwierzytelnione endpointy:

- `GET /api/notifications/settings` — statusy, preferencje, urządzenia i
  ostatnie dostawy bieżącego użytkownika.
- `POST /api/notifications/push-subscriptions`,
  `DELETE /api/notifications/push-subscriptions/:subscriptionId` i
  `DELETE /api/notifications/push-subscriptions/current` — rejestracja i
  usuwanie subskrypcji należących do użytkownika.
- `PATCH /api/notifications/preferences` — kanały, kategorie i przełącznik
  globalny.
- `POST /api/notifications/:channel/test` — test kanału.
- `POST /api/notifications/email/enable`,
  `PUT /api/notifications/email/address`,
  `POST /api/notifications/email/verify`,
  `DELETE /api/notifications/email` — włączenie, weryfikacja i wyłączenie email.
  Odbiorcą jest wyłącznie adres z profilu konta.
- `POST /api/notifications/discord/connect`,
  `GET /api/notifications/discord/callback`,
  `GET /api/notifications/discord/guilds`,
  `GET /api/notifications/discord/guilds/:guildId/channels`,
  `PUT /api/notifications/discord/channel` i
  `DELETE /api/notifications/discord` — OAuth2 i konfiguracja kanału.
- `POST /api/notifications/telegram/connect` i
  `DELETE /api/notifications/telegram` — linkowanie i rozłączenie.
- `POST /api/webhooks/telegram` — publiczny webhook Telegram chroniony
  nagłówkiem `X-Telegram-Bot-Api-Secret-Token`.

## Testowanie

Backend: `npm test` z obsługiwanej wersji Node.js oraz
`npx prisma validate` w katalogu `app`. Testy testowe kanałów wykonują
rzeczywistą próbę wysłania; używaj ich tylko na kontach testowych.

Na komputerze sprawdź wdrożenie przez HTTPS w przeglądarce obsługującej Push:
zezwól na powiadomienia, odśwież status, wyślij test, zamknij kartę i kliknij
powiadomienie. Na Androidzie wykonaj te same kroki w obsługiwanej przeglądarce;
sprawdź również instalację PWA i dostawę po zamknięciu aplikacji. Na iOS/iPadOS
w zgodnej wersji systemu (16.4 lub nowszej) dodaj aplikację do ekranu
początkowego, uruchom ją z ikony, a następnie udziel zgody i wyślij test.
Jeżeli system lub przeglądarka nie obsługuje Web Push, interfejs pokazuje
instrukcję zamiast oznaczać kanał jako włączony.

Testy lokalne nie potwierdzają konfiguracji rzeczywistych dostawców. Działanie
Discord, Telegram, VAPID i SMTP wymaga poprawnych sekretów, publicznego HTTPS,
zarejestrowanych callbacków/webhooków oraz uprawnień po stronie dostawcy.
