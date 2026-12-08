# Powiadomienia z adapterów

Ten dokument opisuje istniejące kanały przypisywane do botów. Ustawienia
powiadomień konta, Web Push/PWA oraz OAuth i centralne dostawy SMTP opisuje
[centrum powiadomień](./notification-center.md); są to odrębne przepływy.

W panelu **Ustawienia i integracje** można skonfigurować kanały Slack,
Discord, Telegram, SMTP oraz webhook HTTPS. Backend szyfruje konfigurację
kluczem `APP_ENCRYPTION_KEY`; API nie zwraca zapisanych sekretów.

## Konfiguracja i użycie

1. Zapisz dane kanału w panelu. Test adaptera wysyła rzeczywistą wiadomość.
2. Zaznacz boty, których powiadomienia mają trafiać do tego kanału.
   Przypisanie dotyczy dostarczania powiadomień i nie udostępnia sekretu ani
   narzędzi wykonawczych botowi.
3. Powiadomienia bez przypisanego bota są wysyłane do wszystkich aktywnych
   kanałów użytkownika. Zdarzenia bota (start/zakończenie zadania i gotowy etap)
   trafiają tylko do kanałów przypisanych do tego bota.
4. Panel pokazuje ostatnią dostawę; nieudane dostawy można ponowić.

Slack i Discord wymagają webhooka HTTPS właściwego dostawcy. Telegram wymaga
tokena bota i `chat_id`. SMTP obsługuje port 465 lub 587 z wymaganym TLS.
Webhooki wymagają publicznej domeny HTTPS; opcjonalny sekret dodaje podpis
`x-ccc-signature: sha256=...`.

Migrację tabel konfiguracji, przypisań i dostaw uruchamia standardowe
`npm run db:migrate` w katalogu `app`.

## Granice obsługi

Pozostałe pozycje katalogu ustawień nie stają się działającymi adapterami po
samym zapisaniu klucza ani instalacji pakietu. MCP, narzędzia serwerowe i
integracje DevOps/CAD wymagają osobnych, ograniczonych uprawnień i wykonawców.
Nie są udostępniane botom, dopóki taki wykonawca nie zostanie wdrożony.
Zadania wykonawców obsługuje izolowany Copilot SDK; lider pozostaje na OpenAI API.
Wyniki i zatwierdzenia zapisują wiadomości oraz powiadomienia w aplikacji.
Konfiguracja: [Copilot SDK](copilot-sdk-konfiguracja.md).
