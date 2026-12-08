import 'dart:js_interop';

import 'package:flutter/foundation.dart';

import 'community_clipboard.dart';

@JS('document')
external _EventTarget get _document;

@JS('navigator.clipboard')
external _Clipboard? get _clipboard;

extension type _EventTarget._(JSObject _) implements JSObject {
  external void addEventListener(String type, JSFunction listener);
  external void removeEventListener(String type, JSFunction listener);
}

extension type _ClipboardEvent._(JSObject _) implements JSObject {
  external _DataTransfer? get clipboardData;
  external void preventDefault();
}

extension type _DataTransfer._(JSObject _) implements JSObject {
  external _FileList get files;
}

extension type _FileList._(JSObject _) implements JSObject {
  external int get length;
  external _Blob? item(int index);
}

extension type _Blob._(JSObject _) implements JSObject {
  external String get type;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

extension type _Clipboard._(JSObject _) implements JSObject {
  external JSPromise<JSArray<_ClipboardItem>> read();
}

extension type _ClipboardItem._(JSObject _) implements JSObject {
  external JSArray<JSString> get types;
  external JSPromise<_Blob> getType(String type);
}

CommunityClipboardImages createClipboardImages() => const _WebClipboardImages();

Future<CommunityPastedImage> _readBlob(_Blob blob, String mimeType) async {
  final buffer = await blob.arrayBuffer().toDart;
  return CommunityPastedImage(
    mimeType: mimeType,
    bytes: buffer.toDart.asUint8List(),
  );
}

class _WebClipboardImages implements CommunityClipboardImages {
  const _WebClipboardImages();

  @override
  VoidCallback listen(ValueChanged<Future<CommunityPastedImage>> onPaste) {
    final listener = ((_ClipboardEvent event) {
      final files = event.clipboardData?.files;
      if (files == null) return;
      for (var index = 0; index < files.length; index++) {
        final file = files.item(index);
        if (file == null) continue;
        final type = file.type.toLowerCase();
        if (!communityPastedImageExtensions.containsKey(type)) continue;
        event.preventDefault();
        onPaste(_readBlob(file, type));
        return;
      }
    }).toJS;
    _document.addEventListener('paste', listener);
    return () => _document.removeEventListener('paste', listener);
  }

  @override
  Future<CommunityPastedImage?> read() async {
    final clipboard = _clipboard;
    if (clipboard == null) return null;
    final items = await clipboard.read().toDart;
    for (final item in items.toDart) {
      for (final type in item.types.toDart) {
        final mimeType = type.toDart.toLowerCase();
        if (!communityPastedImageExtensions.containsKey(mimeType)) continue;
        return _readBlob(await item.getType(mimeType).toDart, mimeType);
      }
    }
    return null;
  }
}
