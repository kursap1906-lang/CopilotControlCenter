import 'package:flutter/material.dart';

import 'token_amount.dart';

final tokenQuoteNavigatorKey = GlobalKey<NavigatorState>();

Future<bool> confirmAiTokenQuote(Map<String, dynamic> quote) async {
  final context = tokenQuoteNavigatorKey.currentContext;
  if (context == null) {
    throw StateError('Brak widoku do potwierdzenia kosztu AI.');
  }
  final maximum = (quote['maximumTokens'] as num).toDouble();
  final available = (quote['availableTokens'] as num).toDouble();
  final estimate = (quote['estimatedTokens'] as num).toDouble();
  final enough = available >= maximum;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Koszt akcji AI'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Szacowany koszt: ${formatTokenAmount(estimate)} tokenów'),
                Text(
                  'Maksymalna rezerwacja: ${formatTokenAmount(maximum)} tokenów',
                ),
                Text('Dostępne saldo: ${formatTokenAmount(available)} tokenów'),
                const SizedBox(height: 12),
                Text(
                  'Wycena uwzględnia opis, pliki i kontekst rozmowy '
                  '(${quote['inputTokens']} tokenów wejścia modelu). '
                  'Końcowy koszt zależy od odpowiedzi, cache i użytych narzędzi. '
                  'Niewykorzystana rezerwacja wróci na saldo. '
                  'Modele mogą być przełączane automatycznie w ramach tej puli. '
                  'Rezerwacje niepewnych wywołań pozostają zablokowane do wyjaśnienia.',
                ),
                const Text('Tokeny aplikacji nie są tokenami modelu.'),
                if (quote['automaticContinuation'] == true)
                  Text(
                    'Zgoda dotyczy tylko tej partii. Przed kolejną płatną partią '
                    'zobaczysz nową wycenę i potwierdzisz dodatkowe tokeny. '
                    'Nie przekroczymy dostępnego salda.',
                  ),
                if (!enough)
                  const Text(
                    'Za mało tokenów na rezerwację. Wybierz subskrypcję lub '
                    'doładuj konto w panelu konta po lewej stronie.',
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: enough ? () => Navigator.pop(context, true) : null,
              child: const Text('Potwierdź i uruchom'),
            ),
          ],
        ),
      ) ==
      true;
}
