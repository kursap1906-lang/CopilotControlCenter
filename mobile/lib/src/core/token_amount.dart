String formatTokenAmount(num amount) {
  if (!amount.isFinite) throw ArgumentError.value(amount, 'amount');
  final rounded = amount < 0 ? -(-amount).ceil() : amount.ceil();
  return rounded.toString();
}

String formatTokenMicros(int micros) {
  final magnitude = micros.abs();
  final tokens = (magnitude + 999) ~/ 1000;
  return (micros < 0 ? -tokens : tokens).toString();
}
