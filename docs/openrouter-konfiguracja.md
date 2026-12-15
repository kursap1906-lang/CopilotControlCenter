# OpenRouter: konfiguracja i wdrozenie

## Zakres

Lider, chat, dokumentacja/PDF, concept arty, Road Mapa, analiza repozytorium
i testy wiedzy botow korzystaja z OpenRouter. Wykonawcy kodu korzystaja
z oficjalnego BYOK w Copilot SDK i centralnego klucza OpenRouter. Historyczne identyfikatory `OPENAI`,
`OPENAI_TEAM_LEADER`, integracja `openai` i kody bledow sa zachowane dla
kompatybilnosci danych; nie oznaczaja bezposrednich wywolan OpenAI.

## Konfiguracja krok po kroku

1. Zaloz konto na [OpenRouter](https://openrouter.ai/), kup kredyty i utworz
   osobny klucz dla stagingu. Ustaw limit wydatkow klucza. Oplata za zakup
   kredytow jest oddzielna od kosztow inferencji.
2. W [ustawieniach prywatnosci](https://openrouter.ai/settings/privacy)
   wylacz zbieranie danych do trenowania. Zweryfikuj zasady retencji i dostepnosc
   wybranych dostawcow obrazow oraz wyszukiwarki Exa. `data_collection=deny`
   przy routingu tekstu i embeddingow nie jest gwarancja zerowej retencji
   wyszukiwarki ani ustawieniem prywatnosci Images API.
3. Na tym serwerze edytuj prywatny plik
   `/srv/copilotcontrolcenter/app/.env.staging`:

   ```dotenv
   OPENROUTER_API_KEY=TU_WKLEJ_PRYWATNY_KLUCZ
   AI_ENABLED=true
   ```

   Nie wklejaj klucza do czatu ani repozytorium. Nie zmieniaj pozostalych
   sekretow. `OPENAI_API_KEY` nie jest uzywany jako klucz OpenRouter.
   Starszy `OPENAI_ANALYSIS_ENABLED=true` nadal wlacza AI, ale wymaga juz
   `OPENROUTER_API_KEY`. Aby calkowicie wylaczyc AI, ustaw oba przelaczniki
   na `false` i usun klucz z konfiguracji procesu.
   Worker SDK musi otrzymac ten sam klucz przez wlasne prywatne srodowisko
   procesu (`OPENROUTER_API_KEY`). Nie umieszczaj go w bazie, kontenerze
   sandbox, plikach repozytorium ani konfiguracji botow. Konto GitHub projektu
   sluzy wylacznie do odczytu repozytorium i publikacji; nie wymaga subskrypcji
   Copilot.
4. Zweryfikuj kod:

   ```sh
   cd /srv/copilotcontrolcenter/app
   npx tsc --noEmit
   npm test
   npm run test:bots
   python3 scripts/test-vps-control.py
   ```

5. Opcjonalny **platny** test wysyla tylko zapisane w skrypcie dane syntetyczne,
   bez bazy projektow. Nie uruchamiaj go bez salda i zatwierdzonego budzetu:

   ```sh
   npx tsx scripts/test-openrouter.ts --env-file .env.staging \
     --confirm-paid-synthetic-only --search --embeddings --images
   ```

   Flaga `--tier economy|standard|advanced|premium` sprawdza wskazany model.
   Nie powtarzaj automatycznie niepotwierdzonych wywolan. Kazde uruchomienie
   jest osobnym kosztem. Raportuje on `usage.cost`, nie samo przeliczenie tokenow.
6. Wdroz **staging**, nie produkcje:

   ```sh
   /srv/copilotcontrolcenter/Reload
   ```

   Reload przekazuje nowy klucz i przelaczniki do kandydata, buduje web/API,
   sprawdza zdrowie i dopiero potem przelacza ruch. Nie wymaga nowej migracji
   bazy dla samego OpenRouter. Nie uzywaj wymuszonego Restart do przerywania
   aktywnej generacji.
7. Sprawdz `/health/ready`, panel Integracje oraz krotki chat z projektem.
   Potwierdz wycene w interfejsie; test konfiguracji integracji sam w sobie
   nie wykonuje platnego wywolania. Sprawdz wybrane modele i koszty
   w panelu OpenRouter. Koszt wywolan SDK jest zapisywany po potwierdzeniu
   metadanych generacji; brak potwierdzenia pozostaje widoczny jako niepelny.

## Dobor modeli

| Zastosowanie | Model domyslny |
| --- | --- |
| Triage i proste rozdzialy | `google/gemini-3.5-flash-lite` |
| Standardowy chat, analiza i rozdzialy | `google/gemini-3.8-flash` |
| Zlozone zadania, duzy kontekst, przeglady | `google/gemini-4-argon` |
| Najtrudniejsze specyfikacje i naprawy | `anthropic/claude-sonnet-5.5` |
| Concept arty i referencje | `google/gemini-nano-banana-2.1`, 1K, jeden obraz na wywolanie |
| Istniejacy indeks semantyczny | `openai/text-embedding-3-small` przez OpenRouter |

Routing korzysta z rodzaju zadania, rozmiaru kontekstu i zlozonosci rozdzialu.
Nie jest benchmarkiem gwarantujacym najlepsza jakosc. Dla zatwierdzonych
analiz, lidera, chatu i dokumentow aplikacja przechodzi najwyzej raz przez
zgodne modele po bledzie sieci, przeciazeniu, odrzuceniu modelu lub
niepoprawnej odpowiedzi. Kolejna proba musi miescic sie w pozostalej,
juz zatwierdzonej puli tokenow. Wycena moze rezerwowac zapas na przelaczanie;
nie jest to automatyczny zakup dodatkowych tokenow.
OpenRouter moze dobrac alternatywnego dostawce tego samego modelu w ramach
ustawionego maksimum ceny. Images API ma przypiety endpoint Google AI Studio;
zapasowym modelem obrazowym jest `google/gemini-3.1-flash-lite-image`.
Liczbe prob generowania concept artu (1-4) ustawisz w zebatce generatora.
Po odrzuceniu generowania obrazu HTTP 402 aplikacja wykonuje wybrana liczbe prob,
naprzemiennie na zgodnych modelach i lekko dostosowujac prompt. Jesli wszystkie
proby zostana odrzucone, etap zostaje zapisany do wznowienia po sprawdzeniu
salda OpenRouter. Kontrola wygenerowanych grafik odbywa sie w mniejszych
partiach, z limitem liczby zwracanych ustalen.
Nie zastepujemy generowania obrazow modelem tekstowym. Embeddingi zachowuja
rodzine `text-embedding-3-small`; ich modelu nie zmieniamy bez przebudowy indeksu.
JPEG/WebP zwrocone przez dostawce mimo zadania PNG sa konwertowane lokalnie
do PNG, bez kolejnego platnego generowania.

Wyszukiwanie i wymuszenie schematu sa dwiema fazami: najpierw ograniczony
research Exa, potem odpowiedz JSON bez narzedzi. Pelne pierwotne dane i
uzyskane zrodla trafiaja do drugiej fazy; koszt obu faz jest sumowany raz,
a oryginalne cytowania zachowane. Nie uznajemy odpowiedzi opisowej/Markdown
za poprawny JSON i nie maskujemy niezgodnego wyniku.

## Kontekst i koszty

OpenRouter Responses jest bezstanowe. Pamiec projektu zapewnia aplikacja:
brief, kontekst repozytorium, wszystkie zapisane roadmapy i zadania,
ostatnia ukonczona specyfikacja, a przy dokumentach plan i podsumowania
wszystkich poprzednich rozdzialow. Lider i chat otrzymuja kontekst tylko
projektu nalezacego do zalogowanego wlasciciela. Specyfikacja jest odniesieniem
historycznym; aktualne zapisane wymagania maja pierwszenstwo.

To nie jest nieskonczona pamiec wszystkich rozmow. Chat nadal przesyla
ograniczona historie ostatnich wiadomosci, a nie wszystkie logi uzytkownika
z roznych projektow. Wazne ustalenia nalezy zapisac w briefie/roadmapie/zadaniach.
Test wiedzy bota przesyla pelny przygotowany material zamiast samoczynnie
zmniejszac probke. Przekroczenie limitu wejscia zatrzymuje akcje jawnie.

Nie ma udokumentowanego endpointu OpenRouter do dokladnego liczenia wejscia
przed generacja. Wycena jest **konserwatywna rezerwacja**, nie pomiar:
tekst to liczba bajtow serializowanego zadania z narzutem; pliki/obrazy rezerwuja
cale okno aplikacji (272 000 tokenow). Research rezerwuje dwie fazy.
Stawki modeli w kodzie sa pulapami rezerwacji (w tym po wygasnieciu promocji).
Rozliczenie nowych wywolan korzysta z rzeczywistego `usage.cost` OpenRouter,
obejmujacego narzedzia, oraz osobno obrazow i embeddingow.
Raport kategorii researchu jest wlaczony do kosztu tekstu, gdy dostawca
nie podaje jego osobnej kwoty. Zachowujemy historyczne ceny starszych zadan.

Generator rozdziela zgody na dwa etapy. Klikniecie analizy ankiety rezerwuje
wylacznie research i przygotowanie specyfikacji, z identyczna dwufazowa wycena
jak kontrola wykonawcy. Nie rezerwuje rozdzialow ani concept artow. Po analizie
rozliczamy rzeczywisty koszt i zwalniamy niewykorzystana rezerwe.
Okno wyceny odswieza dostepne saldo, pokazuje rozliczona analize i orientacyjny
koszt pozostalej dokumentacji (rzeczywisty moze byc nizszy lub wyzszy).
Nowe analizy obliczaja ten szacunek w kodzie z rzeczywistej liczby modulow
i ilustracji, rozmiaru kontekstu, trybu szczegolowosci i stawek modeli
wybieranych przez routing. Szacunek obejmuje rozdzialy, wizualia, cztery recenzje,
zapas na naprawe kazdego rozdzialu i ponowne recenzje; nie jest kwota zgadywana
przez model. Stare zapisane analizy zachowuja swoja historyczna wycene.
Tokeny aplikacji sa jednostka rozliczenia kosztu, nie liczba tokenow
wejscia/wyjscia dostawcy. Zatwierdzona pula jest maksimum wydatku, nie celem
zuzycia; licznik pokazuje osobno koszt rzeczywisty i te pule.
Uzytkownik wpisuje pule **na dalsze generowanie**, bez ponownego oplacania analizy.
Moze przydzielic mniej niz szacunek AI; wyczerpanie puli zapisuje postep
i wymaga kolejnej zgody. Za duza pula jest odrzucana wzgledem dostepnego salda;
brak potwierdzonego salda blokuje zatwierdzenie, nie zapis analizy.
API otrzymuje limit laczny: wybrana pula plus juz rozliczona analiza.
Anulowanie okna zachowuje specyfikacje i nie rozpoczyna generowania.

Tryby rozszerzony i kompletny nie celuja w ustalona liczbe stron. Nowa analiza
zwraca grupy zakresu z wymaganym wykazem `implementationChapters`: osobnymi
systemami i przeplywami wykonawczymi. Serwer rozwija kazdy wpis do osobnego
rozdzialu przed wycena, zatwierdzeniem i zapisaniem checkpointu. Siedem grup
nie oznacza wiec siedmiu rozdzialow; liczba wynika z calego wykazu mechanik,
bez stalego minimum ani maksimum. Identyfikatory i zaleznosci sa walidowane,
a zaleznosci od grup rozwijane do ich rozdzialow. Analiza tych trybow korzysta
z `reasoning=medium`; podstawowy pozostaje planem MVP. Nie przepisujemy
wstecz zatwierdzonych planow ani aktywnego generowania.
Rozdzialy opisuja reguly, parametry, stany,
obsluge bledow i sprawdzalne testy dla wszystkich punktow zakresu. Dluzsze
odpowiedzi sa dozwolone, ale nie wymagamy sztucznego minimum slow ani stron.
Recenzje wskazuja braki zakresu; jeden przebieg napraw obejmuje wszystkie
wskazane rozdzialy, nie tylko pierwsze trzy. Nierozstrzygniete decyzje wlasciciela
moga nadal pozostawic status `needs_review`. Istniejacy PDF nie jest samoczynnie
rozszerzany ani generowany ponownie.

Zwykly dobor modelu odbywa sie w tle. Osobne okno z faktycznym modelem
i numerem proby pojawia sie tylko podczas odzyskiwania po bledzie dostawcy
i zamyka po udanej odpowiedzi modelu zastepczego. Status pochodzi z serwera,
takze dla zadan dzialajacych w tle. Sam brak zatwierdzonych tokenow nie
otwiera okna przelaczania.
Po jednym przejsciu dostepnych modeli lub wyczerpaniu zatwierdzonej puli
zachowujemy postep i pokazujemy wznowienie. Wznowienie wymaga swiadomej
akcji i ewentualnego ponownego potwierdzenia wyceny.

Niepewne wywolanie otrzymuje osobna, trwala rezerwacje w portfelu. Sukces
kolejnego modelu nie zwalnia tej rezerwacji i nie zamienia jej w potwierdzony
koszt. Oplacona, ale niezgodna ze schematem odpowiedz jest rozliczana raz
przed ponowieniem. Oddzielne wpisy prob widac w historii tokenow.
Awaria wykonawcy przed zapisaniem takiego wpisu zachowuje pozostala
rezerwacje zadania zamiast zwracac potencjalnie zuzyte tokeny.

Rozdzialy, diagramy, makiety, wykresy i tabele maja osobne trwale checkpointy.
Ilustracje sa zapisywane w checkpointach w postaci zaszyfrowanej. Przerwanie
generacji lub blad zapisu koncowego PDF-a nie usuwa ukonczonych elementow;
wznowienie wczytuje zgodne checkpointy zamiast generowac je ponownie.
Limit 10 MB dotyczy zwyklych zalacznikow przesylanych przez uzytkownika,
nie wygenerowanych dokumentow PDF przechowywanych w WorkspaceFile.
Pobieranie zapisanych plikow ma, podobnie jak podglad dokumentacji,
limit czasu 3 minut zamiast domyslnych 45 sekund dla zwyklych zapytan API.

## Ilustracje i edycja dokumentu

Nie ma stalego limitu liczby ilustracji. Nowe specyfikacje dobieraja je wedlug
pokrycia najwazniejszych mechanik, ekranow i zasobow. Ten sam bot, ktory ocenia
zlozonosc rozdzialow, sprawdza pokrycie i planuje wszystkie brakujace concept
arty, bez duplikatow. Dla gier obejmuja m.in. logowanie, mape
i wysylanie rozkazow, o ile sa czescia wymagan. Mniejsze projekty dostaja
mniej obrazow. Podobne budynki sa grupowane; budynki i obiekty 3D otrzymuja
plansze wielowidokowe tej samej bryly, nie osobny platny obraz na kazdy widok.
Dotyczy to KAZDEGO przedstawianego modelu/zasobu 3D, niezaleznie od kategorii:
przod, tyl, oba boki i izometria.
Sa to concept arty 2D dla modelowania 3D, nie gotowe modele/siatki 3D.
Zapisane i oplacone checkpointy starszych dokumentow zachowuja swoje indeksy;
nowe zasady nie uruchamiaja ich ponownej generacji. Generowanie pozostaje
ograniczone zatwierdzona pula tokenow; nie zwiekszamy jej automatycznie.

Przycisk edycji PDF otwiera teraz zapisany dokument wewnatrz generatora.
Zaznacz tekst, aby zmienic font, rozmiar, pogrubienie, kursywe, podkreslenie,
kolor i wyrownanie albo dodac link http/https. Link jest zapisywany jako
klikalna adnotacja PDF. Dostepne sa cofanie, ponawianie i zapis PDF.
Zdjecia PNG/JPEG mozna wybrac z pliku lub wkleic przyciskiem "Wklej zdjecie"
albo Ctrl/Cmd+V poza polem tekstowym; przegladarka musi udostepnic schowek.
Nastepnie kliknij miejsce na stronie i zapisz PDF. Te reczne zmiany nie
wywoluja AI ani nie zuzywaja tokenow. Ograniczenia zewnetrznych PDF/ONLYOFFICE
pozostaja bez zmian.

Zapis PDF i przeslanie zdjecia powiadamiaja otwarte listy zalacznikow danego
projektu, ktore pobieraja aktualne metadane bez przeladowania strony.
Status aktywnego zadania w tle jest sprawdzany co 3 sekundy; ukonczenie
generacji takze odswieza zalaczniki. Samo sprawdzanie statusu nie wywoluje AI.

Brak salda dostawcy (402), brak zatwierdzonych tokenow, uwierzytelnienia,
anulowanie, nieprawidlowe dane i odmowa polityki zatrzymuja akcje;
przelaczanie modelu nie obchodzi tych ograniczen. Zewnetrzne limity
dostawcow nadal istnieja. Skrypty administracyjne bez zatwierdzonej
rezerwacji nie dostaja prawa do dodatkowych platnych prob.

## Wycofanie

Reload zapisuje katalog wydania i automatycznie wycofuje nieudanego kandydata.
Reczny rollback wykonuje administrator po ocenie aktywnych generacji:

```sh
sudo python3 /srv/copilotcontrolcenter/app/scripts/vps-control.py rollback \
  --release /srv/copilotcontrolcenter/backups/releases/KONKRETNE_WYDANIE
```

Wskaz faktyczny katalog podany przez lifecycle; nie usuwaj wolumenow ani danych.
Rollback odtwarza poprzednia wersje aplikacji i jej konfiguracje, zatem moze
przywrocic starszego dostawce AI. Produkcja wymaga osobnego zatwierdzenia.
