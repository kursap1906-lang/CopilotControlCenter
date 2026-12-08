import 'package:flutter/foundation.dart';

import 'community_clipboard_io.dart'
    if (dart.library.js_interop) 'community_clipboard_web.dart'
    as platform;

const communityPastedImageExtensions = <String, String>{
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/gif': 'gif',
  'image/webp': 'webp',
};

const communityDroppedMediaExtensions = <String, String>{
  ...communityPastedImageExtensions,
  'video/mp4': 'mp4',
  'video/webm': 'webm',
};

/// An image or video pasted from the clipboard or dropped from the desktop.
class CommunityPastedImage {
  CommunityPastedImage({
    required this.mimeType,
    required this.bytes,
    String? name,
  }) : name =
           name ??
           'wklejony-obraz-${DateTime.now().millisecondsSinceEpoch}'
               '.${communityDroppedMediaExtensions[mimeType]}';

  final String name;
  final String mimeType;
  final Uint8List bytes;

  bool get isGif => mimeType == 'image/gif';
  bool get isVideo => mimeType.startsWith('video/');
}

/// Detects a supported image or video type of a dropped file, preferring the
/// file content over its extension. Returns null for unsupported files.
String? communityMediaMimeType(String name, List<int> bytes) {
  final image = communityImageMimeType(bytes);
  if (image != null) return image;
  bool at(List<int> signature, int offset) =>
      bytes.length >= offset + signature.length &&
      [
        for (var index = 0; index < signature.length; index++)
          bytes[offset + index] == signature[index],
      ].every((match) => match);
  final extension = name.contains('.')
      ? name.split('.').last.toLowerCase()
      : '';
  if (at([0x66, 0x74, 0x79, 0x70], 4) &&
      const {'mp4', 'm4v'}.contains(extension)) {
    return 'video/mp4';
  }
  if (at([0x1a, 0x45, 0xdf, 0xa3], 0)) return 'video/webm';
  return null;
}

/// Detects a supported image type from its leading bytes.
String? communityImageMimeType(List<int> bytes) {
  bool at(List<int> signature, [int offset = 0]) =>
      bytes.length >= offset + signature.length &&
      [
        for (var index = 0; index < signature.length; index++)
          bytes[offset + index] == signature[index],
      ].every((match) => match);
  if (at([0x89, 0x50, 0x4e, 0x47])) return 'image/png';
  if (at([0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (at([0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (at([0x52, 0x49, 0x46, 0x46]) && at([0x57, 0x45, 0x42, 0x50], 8)) {
    return 'image/webp';
  }
  return null;
}

abstract interface class CommunityClipboardImages {
  /// Calls [onPaste] for every Ctrl+V / Cmd+V containing an image; returns a
  /// function removing the listener.
  VoidCallback listen(ValueChanged<Future<CommunityPastedImage>> onPaste);

  /// Reads an image from the system clipboard, or null when there is none.
  Future<CommunityPastedImage?> read();
}

CommunityClipboardImages platformCommunityClipboardImages() =>
    platform.createClipboardImages();
