---
id: photoshop
version: 1.0.0
---

# Adobe Photoshop — wiedza operacyjna

## Workflow zadania
Dla nowych projektów automatyzacji preferuj UXP (Unified Extensibility Platform, nowoczesny silnik JS) zamiast starego ExtendScript/CEP, które Adobe stopniowo wycofuje jako główną platformę pluginów i skryptów. Dostęp do DOM Photoshopa uzyskuj przez `const app = require('photoshop').app;`, a do aktywnego dokumentu przez `app.activeDocument`, do listy otwartych dokumentów przez `app.documents`.

Kluczowa różnica modelu działania: w ExtendScript/CEP wywołania były synchroniczne i blokowały UI; w UXP wywołania **metod** są asynchroniczne i nie blokują wątku UI, natomiast właściwości (gettery/settery) są celowo zaprojektowane jako synchroniczne (dla ułatwienia migracji z ExtendScript), mimo że wewnętrznie są asynchroniczne. Operacje takie jak zapisywanie plików czy eksport wymagają `await`; proste odczyty/zapisy atrybutów są synchroniczne.

Klasyczne Actions Photoshopa nadal istnieją i mogą być nagrywane/wywoływane do batch processingu, ale UXP to kierunek rozwoju dla nowych integracji API-first.

## Pułapki i wersje
Częsty błąd: mylenie modelu synchroniczności — zakładanie, że wszystko w UXP jest asynchroniczne, podczas gdy właściwości pozostają synchroniczne. Korzystanie z przestarzałych tutoriali ExtendScript jako jedynego źródła przy budowie nowego pluginu prowadzi do błędów, bo API i manifest (`manifest-v4`) różnią się istotnie od UXP. Dokumentacja jest wersjonowana (np. prefiks roku w URL) — sprawdzaj zgodność API z zainstalowaną wersją Photoshopa.

## Bezpieczne granice
Nie nadpisuj oryginalnych plików PSD podczas eksportu lub przetwarzania wsadowego bez zachowania kopii — pracuj na duplikatach lub nowych plikach wyjściowych. Nie spłaszczaj (flatten) ani nie niszcz oryginalnych warstw/smart objects bez potwierdzenia, zwłaszcza gdy plik może być jeszcze edytowany. Nie uruchamiaj destrukcyjnych Actions na oryginalnych plikach bez wcześniejszego testu na kopii.

## Weryfikacja
- Po uruchomieniu skryptu UXP sprawdź w panelu Layers, że oryginalne warstwy/smart objects pozostały nienaruszone.
- Otwórz wyeksportowany plik i porównaj wymiary/rozdzielczość z oczekiwanymi parametrami zadania.

## Źródła
- [Adobe Developer — Photoshop UXP](https://developer.adobe.com/photoshop/uxp/2022/)
- [Adobe Developer — Photoshop UXP Guides](https://developer.adobe.com/photoshop/uxp/2022/guides/)
- [Adobe Developer — Photoshop DOM API Reference](https://developer.adobe.com/photoshop/uxp/2022/ps-reference/)
