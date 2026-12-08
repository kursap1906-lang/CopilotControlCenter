---
id: flutter
version: 1.0.0
---

# Flutter — wiedza operacyjna

## Workflow zadania
Używaj `StatelessWidget` dla UI bez wewnętrznego zmiennego stanu, a `StatefulWidget` + `State` tam, gdzie widget musi reagować na zmiany (animacje, lokalny input). Dla stanu ephemeral/lokalnego wystarczy `setState`; dla stanu dzielonego między wieloma widgetami wybierz jedno podejście warstwy aplikacji (Provider, Riverpod lub Bloc, zbudowane na fundamencie `InheritedWidget`/`InheritedModel`) i trzymaj się go konsekwentnie w całym projekcie — mieszanie kilku wzorców zarządzania stanem utrudnia utrzymanie kodu.

Buduj drzewo widgetów płytko i kompozycyjnie — wydzielaj małe, reużywalne widgety zamiast rozbudowanych metod `build()`. Biblioteka `widgets` jest stylistycznie neutralna; `material` i `cupertino` to osobne pakiety zbudowane na niej.

Dart wymusza sound null safety: typy są domyślnie nienullowalne, `?` oznacza dopuszczalność null, a analizator wykrywa błędy już na etapie kompilacji. Komunikację z kodem natywnym (Android/Kotlin-Java, iOS/Swift-ObjC, Windows/C++, macOS/ObjC, Linux/C) prowadź asynchronicznie przez `MethodChannel` (platform channels), by nie blokować UI, lub przez generator typowany Pigeon.

## Pułapki i wersje
Stary kod sprzed null-safety (Dart <2.12) wymaga migracji (`dart migrate` lub ręczna adnotacja `?`/`!`) — nie zakładaj automatycznej kompatybilności. Platform channels wymagają osobnej implementacji na każdą platformę docelową — nie ma uniwersalnego kodu natywnego. Częsty błąd: trzymanie stanu zbyt głęboko w drzewie zamiast podniesienia go wyżej (lifting state up).

## Bezpieczne granice
Nie migruj automatycznie całego dużego projektu do null-safety ani nie zmieniaj biblioteki zarządzania stanem w istniejącym projekcie bez wyraźnej zgody — to zmiana architektoniczna o szerokim wpływie. Nie dodawaj kodu natywnego (platform channel) modyfikującego pliki projektów Android/iOS bez przeglądu przez człowieka.

## Weryfikacja
- Uruchom `flutter analyze` i potwierdź brak nowych błędów/ostrzeżeń null-safety po zmianie.
- Uruchom `flutter test` oraz podgląd na emulatorze, sprawdzając poprawne odświeżanie widgetu po zmianie stanu.

## Źródła
- [Flutter Docs — Widget Catalog](https://docs.flutter.dev/ui/widgets)
- [Flutter Docs — State Management Options](https://docs.flutter.dev/data-and-backend/state-mgmt/options)
- [Dart Docs — Sound Null Safety](https://dart.dev/null-safety)
- [Flutter Docs — Platform Channels](https://docs.flutter.dev/platform-integration/platform-channels)
