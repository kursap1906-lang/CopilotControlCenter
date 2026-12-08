import 'dart:convert';
import 'dart:js_interop';

@JS('cccNotificationBridge.availability')
external JSPromise<JSAny?> _availability();

@JS('cccNotificationBridge.enable')
external JSPromise<JSAny?> _enable(JSString vapidPublicKey);

@JS('cccNotificationBridge.disable')
external JSPromise<JSAny?> _disable();

@JS('cccNotificationBridge.install')
external JSPromise<JSAny?> _install();

@JS('JSON.stringify')
external JSString _stringify(JSAny? value);

Map<String, dynamic> _map(JSAny? value) {
  if (value == null) {
    throw StateError('Przeglądarka zwróciła nieprawidłowy stan powiadomień.');
  }
  final converted = jsonDecode(_stringify(value).toDart);
  if (converted is! Map<String, dynamic>) {
    throw StateError('Przeglądarka zwróciła nieprawidłowy stan powiadomień.');
  }
  return converted;
}

Future<Map<String, dynamic>> availability() async {
  return _map(await _availability().toDart);
}

Future<Map<String, dynamic>> enable(String vapidPublicKey) async {
  return _map(await _enable(vapidPublicKey.toJS).toDart);
}

Future<Map<String, dynamic>> disable() async {
  return _map(await _disable().toDart);
}

Future<Map<String, dynamic>> install() async {
  return _map(await _install().toDart);
}
