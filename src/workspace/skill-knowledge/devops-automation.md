---
id: devops-automation
version: 1.0.0
---
# DevOps Automation — przewodnik praktyczny

## Workflow zadania
1. Modeluj pipeline CI/CD jako etapy (build → test → lint/security scan → deploy) w pliku workflow (np. `.github/workflows/*.yml`).
2. Przypinaj wersje akcji/obrazów do konkretnego tagu lub SHA commitu zamiast `@latest`/`@main`, aby uniknąć niekontrolowanych zmian w pipeline.
3. Buduj obrazy kontenerowe wielostopniowo (multi-stage build): etap budowania oddzielny od finalnego, minimalnego obrazu uruchomieniowego.
4. Ustaw minimalny kontekst budowania (`.dockerignore`) i porządkuj warstwy tak, by rzadziej zmieniane instrukcje były wcześniej — poprawia cache.
5. Przechowuj sekrety w menedżerze sekretów platformy CI, nigdy w plikach repozytorium czy logach.
6. Automatyzuj bramki jakości: pipeline nie powinien pozwolić na deploy przy niepowodzeniu testów lub skanu bezpieczeństwa zależności.

## Weryfikacja
- Workflow uruchamia się automatycznie na pull request i blokuje merge przy czerwonym statusie (sprawdzone ustawieniem branch protection).
- Obraz Dockera buduje się wielostopniowo i uruchamia proces jako użytkownik bez uprawnień root (`USER` w Dockerfile).
- Żadne sekrety nie pojawiają się w logach pipeline — zweryfikowane przeglądem konfiguracji maskowania.

## Pułapki i wersje
- Używanie tagu `latest` dla obrazów bazowych powoduje niedeterministyczne buildy między środowiskami.
- Zła kolejność instrukcji COPY/RUN niszczy cache warstw Dockera i wielokrotnie wydłuża czas budowania.
- Uruchamianie workflow z `pull_request_target` na niezaufanym kodzie z forków, z dostępem do sekretów, grozi ich wyciekiem.
- Zbyt szerokie uprawnienia tokena CI (np. pełny zapis `GITHUB_TOKEN`) zwiększają powierzchnię ataku.

## Bezpieczne granice
Nie uruchamiaj nieznanego/niezweryfikowanego kodu z forków z dostępem do sekretów repozytorium; skanuj obrazy i zależności pod kątem podatności przed wdrożeniem na produkcję.

## Źródła
- [GitHub Docs — GitHub Actions](https://docs.github.com/en/actions)
- [Docker Docs — Building best practices](https://docs.docker.com/build/building/best-practices/)
