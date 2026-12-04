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

  /// Treats anything that is not shaped like the specified APIs, such as a
  /// page global named `viewport`, as the API being absent.
  @override
  WebFoldReading read() {
    final JSArray<JSAny?>? segments = _segments;
    final web.EventTarget? posture = _devicePosture;
    final JSAny? type = posture?.getProperty<JSAny?>('type'.toJS);

    return WebFoldReading(
      hasViewportSegments: segments != null,
      hasDevicePosture: posture != null,
      segments: <Rect>[
        if (segments != null)
          for (final JSAny? segment in segments.toDart)
            if (segment.isA<web.DOMRectReadOnly>())
              _rect(segment as web.DOMRectReadOnly),
      ],
      posture: type.isA<JSString>() ? (type as JSString).toDart : null,
    );
  }

  static Rect _rect(web.DOMRectReadOnly r) =>
      Rect.fromLTWH(r.left, r.top, r.width, r.height);

  @override
  Stream<void> get changes {
    late final StreamController<void> controller;
    final JSFunction onChange = ((web.Event _) => controller.add(null)).toJS;
    final List<web.MediaQueryList> queries = <web.MediaQueryList>[
      for (final String query in _segmentQueries) web.window.matchMedia(query),
    ];
    final web.EventTarget? posture = _devicePosture;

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

  /// `window.viewport.segments`, or `null` when it is not an array. It is
  /// `null` when the browser has no Viewport Segments API, and may be `null`
  /// inside an iframe.
  static JSArray<JSAny?>? get _segments {
    final JSAny? viewport = web.window.getProperty<JSAny?>('viewport'.toJS);
    if (!viewport.isA<JSObject>()) return null;
    final JSAny? segments = (viewport as JSObject).getProperty<JSAny?>(
      'segments'.toJS,
    );
    if (!segments.isA<JSArray>()) return null;
    return segments as JSArray<JSAny?>;
  }

  /// `navigator.devicePosture`, or `null` when it is not an event target.
  static web.EventTarget? get _devicePosture {
    final JSAny? posture = web.window.navigator.getProperty<JSAny?>(
      'devicePosture'.toJS,
    );
    if (!posture.isA<web.EventTarget>()) return null;
    return posture as web.EventTarget;
  }
}
