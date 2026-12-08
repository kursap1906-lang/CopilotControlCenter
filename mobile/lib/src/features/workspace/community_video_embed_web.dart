import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

@JS('document')
external _Document get _document;

extension type _Document._(JSObject _) implements JSObject {
  external _Element createElement(String tag);
}

extension type _Element._(JSObject _) implements JSObject {
  external void setAttribute(String name, String value);
}

final _registeredViews = <String>{};

/// Embeds a YouTube/Vimeo player in an iframe on the web build.
Widget? communityVideoEmbed(String embedUrl) {
  final viewType = 'community-video-${embedUrl.hashCode.toUnsigned(32)}';
  if (_registeredViews.add(viewType)) {
    ui_web.platformViewRegistry.registerViewFactory(viewType, (int _) {
      final frame = _document.createElement('iframe')
        ..setAttribute('src', embedUrl)
        ..setAttribute(
          'allow',
          'autoplay; encrypted-media; picture-in-picture; fullscreen',
        )
        ..setAttribute('allowfullscreen', 'true')
        ..setAttribute('referrerpolicy', 'strict-origin-when-cross-origin')
        ..setAttribute('style', 'border:0;width:100%;height:100%;');
      return frame;
    });
  }
  return HtmlElementView(viewType: viewType);
}
