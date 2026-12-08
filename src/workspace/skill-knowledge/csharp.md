---
id: csharp
version: 1.0.0
---

# C# — wiedza operacyjna

## Workflow zadania
Preferuj `async`/`await` dla operacji I/O; metody asynchroniczne zwracaj jako `Task`/`Task<T>`, nigdy `async void` poza event handlerami — `async void` utrudnia obsługę wyjątków i testowanie. Włączaj Nullable Reference Types (`<Nullable>enable</Nullable>` w `.csproj`) — kompilator dzięki analizie stanu null (adnotacje `?`/`!`) ostrzega przed potencjalnym `NullReferenceException`, ale to tylko analiza statyczna, nie twarda gwarancja runtime.

Korzystaj z nowości C# 12, gdy projekt celuje w .NET 8+: primary constructors, collection expressions (`[1, 2, 3]`), `ref readonly` parametry, aliasy dowolnego typu (`using Point = (int X, int Y)`). Preferuj LINQ do operacji na kolekcjach zamiast ręcznych pętli, gdy poprawia to czytelność kodu.

Pamiętaj, że od .NET 5 istnieje „jedna platforma” zastępująca wcześniejszy podział na .NET Framework/.NET Core/Xamarin — nowe projekty powinny celować w aktualny LTS .NET, nie w .NET Framework (ograniczony do Windows, w fazie utrzymaniowej).

## Pułapki i wersje
.NET Framework 4.x i .NET (Core) 5+ to odrębne platformy o różnych możliwościach — nie zakładaj automatycznej kompatybilności kodu między nimi. Collection expressions i primary constructors wymagają C# 12/.NET 8 SDK — starszy toolchain je odrzuci. NRT nie eliminuje `NullReferenceException` w runtime — to ostrzeżenie kompilacyjne, które programista może zignorować.

## Bezpieczne granice
Nie wyłączaj `<Nullable>` ani nie tłum ostrzeżeń NRT (`#pragma warning disable`) bez zgody użytkownika. Nie zmieniaj target framework projektu (np. z `net8.0` na `net48`) bez potwierdzenia — to decyzja architektoniczna o szerokim wpływie. Nie publikuj pakietów NuGet ani nie wykonuj `dotnet nuget push` automatycznie. Nie commituj plików `appsettings.*.json` zawierających connection stringi lub sekrety.

## Weryfikacja
- Uruchom `dotnet build` i potwierdź brak nowych ostrzeżeń nullable (CS860x) względem stanu bazowego.
- Uruchom `dotnet test` i sprawdź, że wszystkie istniejące testy nadal przechodzą po zmianie.

## Źródła
- [Microsoft Learn — What's New in C# 12](https://learn.microsoft.com/en-us/dotnet/csharp/whats-new/csharp-12)
- [Microsoft Learn — Nullable Reference Types](https://learn.microsoft.com/en-us/dotnet/csharp/fundamentals/null-safety/nullable-reference-types)
- [Microsoft Learn — Introduction to .NET](https://learn.microsoft.com/en-us/dotnet/core/introduction)
- [Microsoft Learn — Async Scenarios in C#](https://learn.microsoft.com/en-us/dotnet/csharp/asynchronous-programming/async-scenarios)
