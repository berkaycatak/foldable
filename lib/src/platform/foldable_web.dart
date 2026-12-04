import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' show Rect;

import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:web/web.dart' as web;

import 'foldable_platform.dart';
import 'foldable_web_platform.dart';

/// Registers [WebFoldable] as the platform on the web.
class FoldableWebPlugin {
  /// Called by the generated web plugin registrant.
  static void registerWith(Registrar registrar) {
    FoldablePlatform.instance = WebFoldable(BrowserFoldSource());
  }
}

/// Reads the fold from the browser's Viewport Segments and Device Posture
/// APIs.
///
/// Segments are in CSS pixels, which match Flutter's logical pixels when the
/// Flutter view fills the window.
class BrowserFoldSource implements WebFoldSource {
  static const List<String> _segmentQueries = <String>[
    '(horizontal-viewport-segments: 2)',
    '(vertical-viewport-segments: 2)',
  ];

  @override
  WebFoldReading read() {
    final _Viewport? viewport = _viewport;
    final JSArray<web.DOMRect>? segments = viewport?.segments;
    final _DevicePosture? posture = _devicePosture;

    return WebFoldReading(
      hasViewportSegments: viewport != null && viewport.has('segments'),
      hasDevicePosture: posture != null,
      segments: <Rect>[
        if (segments != null)
          for (final web.DOMRect s in segments.toDart)
            Rect.fromLTWH(s.left, s.top, s.width, s.height),
      ],
      posture: posture?.type,
    );
  }

  @override
  Stream<void> get changes {
    late final StreamController<void> controller;
    final JSFunction onChange = ((web.Event _) => controller.add(null)).toJS;
    final List<web.MediaQueryList> queries = <web.MediaQueryList>[
      for (final String query in _segmentQueries) web.window.matchMedia(query),
    ];
    final _DevicePosture? posture = _devicePosture;

    controller = StreamController<void>(
      onListen: () {
        for (final web.MediaQueryList query in queries) {
          query.addEventListener('change', onChange);
        }
        web.window.addEventListener('resize', onChange);
        posture?.addEventListener('change', onChange);
      },
      onCancel: () {
        for (final web.MediaQueryList query in queries) {
          query.removeEventListener('change', onChange);
        }
        web.window.removeEventListener('resize', onChange);
        posture?.removeEventListener('change', onChange);
        return controller.close();
      },
    );
    return controller.stream;
  }

  static _Viewport? get _viewport =>
      web.window.getProperty<JSObject?>('viewport'.toJS) as _Viewport?;

  static _DevicePosture? get _devicePosture =>
      web.window.navigator.getProperty<JSObject?>('devicePosture'.toJS)
          as _DevicePosture?;
}

/// The `window.viewport` object of the Viewport Segments API.
extension type _Viewport(JSObject _) implements JSObject {
  external JSArray<web.DOMRect>? get segments;
}

/// The `navigator.devicePosture` object of the Device Posture API.
extension type _DevicePosture(JSObject _) implements web.EventTarget {
  external String get type;
}
