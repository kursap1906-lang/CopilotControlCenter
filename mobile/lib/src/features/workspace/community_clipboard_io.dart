import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';

import 'community_clipboard.dart';

CommunityClipboardImages createClipboardImages() =>
    const _NativeClipboardImages();

/// Reads clipboard images through the system pasteboard (Windows, macOS,
/// Linux, Android, iOS). Windows returns BMP data, which is re-encoded as PNG.
class _NativeClipboardImages implements CommunityClipboardImages {
  const _NativeClipboardImages();

  @override
  VoidCallback listen(ValueChanged<Future<CommunityPastedImage>> onPaste) {
    bool handler(KeyEvent event) {
      if (event is! KeyDownEvent ||
          event.logicalKey != LogicalKeyboardKey.keyV) {
        return false;
      }
      final keyboard = HardwareKeyboard.instance;
      if (!keyboard.isControlPressed && !keyboard.isMetaPressed) return false;
      read().then((image) {
        if (image != null) onPaste(Future.value(image));
      }, onError: (_) {});
      return false;
    }

    HardwareKeyboard.instance.addHandler(handler);
    return () => HardwareKeyboard.instance.removeHandler(handler);
  }

  @override
  Future<CommunityPastedImage?> read() async {
    final Uint8List? bytes;
    try {
      bytes = await Pasteboard.image;
    } on Object {
      return null;
    }
    if (bytes == null || bytes.isEmpty) return null;
    final mimeType = communityImageMimeType(bytes);
    if (mimeType != null) {
      return CommunityPastedImage(mimeType: mimeType, bytes: bytes);
    }
    final png = await _encodePng(bytes);
    return png == null
        ? null
        : CommunityPastedImage(mimeType: 'image/png', bytes: png);
  }

  static Future<Uint8List?> _encodePng(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      return data?.buffer.asUint8List();
    } on Object {
      return null;
    }
  }
}
