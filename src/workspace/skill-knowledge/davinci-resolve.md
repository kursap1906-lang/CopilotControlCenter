---
id: davinci-resolve
version: 1.0.0
---

# DaVinci Resolve — wiedza operacyjna

## Workflow zadania
Dokumentacja Developer Scripting API jest dystrybuowana jako plik `README.txt` wewnątrz instalacji Resolve (ścieżka zależna od systemu: Windows `...\Support\Developer\Scripting\README.txt`, macOS `/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/Scripting/README.txt`, Linux `/opt/resolve/Developer/Scripting/`), dostępna też z poziomu aplikacji: Help > Documentation > Developer. API wspiera Python (≥3.6, wymagane 64-bit) i Lua; punktem wejścia jest `resolve = DaVinciResolveScript.scriptapp("Resolve")`, a do scriptingu zewnętrznego potrzebne są zmienne środowiskowe `PYTHONPATH`, `RESOLVE_SCRIPT_API`, `RESOLVE_SCRIPT_LIB`.

Hierarchia obiektów: `Resolve` → `ProjectManager` → `Project` → `MediaPool`/`Timeline` → `TimelineItem`/`MediaPoolItem`. Typowy workflow automatyzacji: otwarcie/utworzenie projektu, import mediów do Media Pool, budowa/edycja Timeline, operacje na klipach (w tym dodawanie node'ów koloru przez `TimelineItem.GetNodeGraph`). Color grading przez API jest z natury non-destructive — korekcje to „grades” node-based przypięte do klipu, oryginalne pliki źródłowe nigdy nie są modyfikowane przez silnik. Finalny eksport odbywa się osobnym procesem Render (`Project.AddRenderJob`, Deliver page).

## Pułapki i wersje
DaVinci Resolve Free vs Studio różnią się dostępnością funkcji API — podstawowe operacje Project/Timeline/MediaPool działają w obu wersjach, ale część funkcji audio/Fairlight, formatów eksportu i narzędzi koloru jest zarezerwowana dla Studio; sprawdzaj dostępność w czasie wykonania (try/except) zamiast zakładać pełną funkcjonalność. API i nazwy metod zmieniają się między kolejnymi wersjami Resolve, a README.txt jest nadpisywane z każdą nową instalacją — czytaj README z aktualnie zainstalowanej wersji, nie polegaj na starych kopiach z internetu.

## Bezpieczne granice
Nigdy nie wykonuj operacji systemu plików (rename/move/delete) na oryginalnych plikach źródłowych mediów — `MediaPoolItem` tylko wskazuje na plik na dysku. Eksport (Render/Deliver) zawsze kieruj do nowego pliku w osobnym katalogu wyjściowym — nigdy nie nadpisuj pliku źródłowego nazwą wyjściową. Nie zapisuj projektu (`Project.SaveProject`) nadpisując istniejący projekt bez wcześniejszego utworzenia kopii/backupu (np. `ProjectManager.ExportProject`) — Resolve nie ma prostego cofania zapisu między sesjami.

## Weryfikacja
- Po operacji na Timeline sprawdź w Media Pool, że liczba klipów i ich długości odpowiadają oczekiwaniom.
- Po renderze (Deliver) zweryfikuj istnienie pliku wyjściowego w osobnym katalogu i porównaj czas trwania z oryginałem.

## Źródła
- [Blackmagic Design — DaVinci Resolve Product Page](https://www.blackmagicdesign.com/products/davinciresolve)
- [Blackmagic Design — DaVinci Resolve/Fusion Support](https://www.blackmagicdesign.com/support/family/davinci-resolve-and-fusion)
- [Blackmagic Design — Developer SDKs Overview](https://www.blackmagicdesign.com/developer/products/capture-and-playback/overview)
