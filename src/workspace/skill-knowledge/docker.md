---
id: docker
version: 1.0.0
---

# Docker — wiedza operacyjna

## Workflow zadania
Stosuj multi-stage builds: wiele instrukcji `FROM` w jednym Dockerfile, nazywanie etapów (`FROM ... AS build`), kopiowanie wyłącznie potrzebnych artefaktów (`COPY --from=build`) do finalnego, odchudzonego obrazu (np. `FROM scratch` lub obraz distroless). Możesz zatrzymać budowę na konkretnym etapie poleceniem `docker build --target <stage>`, co jest przydatne przy rozdzieleniu etapu debug od produkcyjnego.

Wybieraj zaufane, minimalne obrazy bazowe (Docker Official Images, Verified Publisher) — mniejszy obraz oznacza mniejszą powierzchnię ataku i szybsze pobieranie. Oddzielaj etap budowania (z kompilatorami i toolchainem) od etapu runtime — produkcyjny obraz nie powinien zawierać narzędzi budowania. Pamiętaj, że kontekst budowy (`docker build PATH`) jest rekurencyjnie przesyłany do demona — używaj `.dockerignore`, by wykluczyć zbędne lub wrażliwe pliki (`.git`, `node_modules`, sekrety) i przyspieszyć build. Układaj instrukcje tak, by mniej zmienne kroki (instalacja zależności) poprzedzały częściej zmieniany kod źródłowy, maksymalizując trafienia cache warstw.

## Pułapki i wersje
Instrukcja `MAINTAINER` jest oficjalnie oznaczona jako przestarzała w referencji Dockerfile — używaj `LABEL` zamiast niej. Obrazy Docker są niemutowalne — wymagają regularnego przebudowania, by otrzymywać poprawki bezpieczeństwa z warstw bazowych; stary, niezaktualizowany obraz bazowy to realne ryzyko podatności.

## Bezpieczne granice
Nie uruchamiaj kontenerów jako `root` bez wyraźnej potrzeby — definiuj dedykowanego użytkownika instrukcją `USER` w Dockerfile, gdy aplikacja tego nie wymaga. Nie publikuj (`docker push`) obrazów do rejestru (Docker Hub, prywatny registry) bez wyraźnej zgody użytkownika. Nie umieszczaj sekretów (klucze API, hasła) w warstwach obrazu ani zmiennych `ENV`/`ARG` — używaj build secrets (`--mount=type=secret`) dla danych wrażliwych.

## Weryfikacja
- Uruchom `docker build` i potwierdź pomyślne zakończenie wszystkich etapów multi-stage bez błędów.
- Sprawdź `docker run --rm <obraz> whoami`, że kontener nie działa jako `root`, chyba że jawnie wymagane.

## Źródła
- [Docker Docs — Multi-stage Builds](https://docs.docker.com/build/building/multi-stage/)
- [Docker Docs — Dockerfile Best Practices](https://docs.docker.com/build/building/best-practices/)
- [Docker Docs — Dockerfile Reference](https://docs.docker.com/reference/dockerfile/)
- [Docker Docs — Build Context and .dockerignore](https://docs.docker.com/build/concepts/context/#dockerignore-files)
