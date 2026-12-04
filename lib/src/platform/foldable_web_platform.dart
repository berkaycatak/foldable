import 'dart:async';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../model/foldable_capabilities.dart';
import '../model/foldable_data.dart';
import '../model/hinge_status.dart';
import '../model/reserved_region.dart';
import 'foldable_platform.dart';

/// What a browser reports about the fold at one moment.
///
/// Read from the Viewport Segments API (`window.viewport.segments`) and the
/// Device Posture API (`navigator.devicePosture`).
@immutable
class WebFoldReading {
  /// Creates a reading.
  const WebFoldReading({
    required this.hasViewportSegments,
    required this.hasDevicePosture,
    this.segments = const <Rect>[],
    this.posture,
  });

  /// Whether `window.viewport.segments` exists.
  final bool hasViewportSegments;

  /// Whether `navigator.devicePosture` exists.
  final bool hasDevicePosture;

  /// The viewport segments in CSS pixels, one per side of the fold.
  ///
  /// A single segment when the viewport is not split.
  final List<Rect> segments;

  /// `navigator.devicePosture.type`: `continuous` or `folded`.
  final String? posture;
}

/// Where a [WebFoldable] reads the browser's fold from.
///
/// Abstracted so the platform logic runs, and is tested, without a browser.
abstract class WebFoldSource {
  /// Reads the current state.
  WebFoldReading read();

  /// Fires when a segment media query, the window size or the posture
  /// changes.
  Stream<void> get changes;
}

/// The web [FoldablePlatform], built on the Viewport Segments and Device
/// Posture APIs.
///
/// The browser reports the fold as two viewport segments, so the gap between
/// them becomes a [ReservedRegionKind.division]. The hinge angle is not
/// exposed to the web, so [FoldableData.angleDegrees] is always `null`.
///
/// A browser cannot say whether the device has a hinge: a foldable lying flat
/// reports one segment and the `continuous` posture, as a laptop does. The
/// device counts as foldable from the first fold it reports, and the event
/// stream stays open while either API exists. With neither, it closes without
/// emitting.
class WebFoldable extends FoldablePlatform {
  /// Creates a web platform reading from [source].
  WebFoldable(this.source, {this.settleDelay = defaultSettleDelay});

  /// The default for [settleDelay].
  static const Duration defaultSettleDelay = Duration(milliseconds: 250);

  /// The browser state this platform reads.
  final WebFoldSource source;

  /// How long after the last change the state is read once more.
  ///
  /// Each change is read straight away, and again once no further change has
  /// arrived for this long.
  final Duration settleDelay;

  bool _foldSeen = false;
  Stream<FoldableData>? _events;

  @override
  Future<FoldableData> getSnapshot() async =>
      _read() ?? FoldableData.unsupported;

  /// Reads the browser state, or `null` when reading it throws.
  FoldableData? _read() {
    final WebFoldReading reading;
    try {
      reading = source.read();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'foldable',
          context: ErrorDescription('while reading the browser fold state'),
        ),
      );
      return null;
    }
    final FoldableData data = decode(reading, foldSeen: _foldSeen);
    _foldSeen = data.isFoldable;
    return data;
  }

  /// Builds a snapshot from [reading].
  ///
  /// [foldSeen] keeps [FoldableData.isFoldable] true once a fold has been
  /// reported, while the device lies flat.
  @visibleForTesting
  static FoldableData decode(WebFoldReading reading, {bool foldSeen = false}) {
    if (!reading.hasViewportSegments && !reading.hasDevicePosture) {
      return FoldableData.unsupported;
    }

    final ReservedRegion? division = divisionBetween(reading.segments);
    final HingeStatus status = switch (reading.posture) {
      'folded' => HingeStatus.partiallyOpen,
      'continuous' => HingeStatus.fullyOpen,
      // Without the Device Posture API, a split viewport means folded.
      null when division != null => HingeStatus.partiallyOpen,
      _ => HingeStatus.unknown,
    };
    final bool isFoldable =
        foldSeen || division != null || status == HingeStatus.partiallyOpen;

    return FoldableData(
      capabilities: FoldableCapabilities(
        supportLevel: isFoldable
            ? FoldableSupportLevel.available
            : FoldableSupportLevel.availableNoHinge,
        isFoldable: isFoldable,
        hingeApiPresent: reading.hasDevicePosture,
        regionApiPresent: reading.hasViewportSegments,
        angleUnitVerified: false,
        strategy: FoldableCapabilities.viewportSegmentsStrategy,
      ),
      status: status,
      angleDegrees: null,
      regions: division == null
          ? const <ReservedRegion>[]
          : List<ReservedRegion>.unmodifiable(<ReservedRegion>[division]),
      displayFeatures: const [],
    );
  }

  /// The fold between two segments, or `null` unless there are exactly two
  /// with the second right of or below the first.
  ///
  /// The segments are side by side when the second starts at or right of the
  /// first's right edge, and stacked when it starts at or below the first's
  /// bottom edge. The gap between them becomes the division's width when they
  /// are side by side and its height when they are stacked; it is zero for a
  /// fold in a flexible screen.
  @visibleForTesting
  static ReservedRegion? divisionBetween(List<Rect> segments) {
    if (segments.length != 2) return null;
    final Rect first = segments[0];
    final Rect second = segments[1];

    final Rect bounds;
    if (second.left >= first.right) {
      // Side by side.
      bounds = Rect.fromLTRB(
        first.right,
        first.top < second.top ? first.top : second.top,
        second.left,
        first.bottom > second.bottom ? first.bottom : second.bottom,
      );
    } else if (second.top >= first.bottom) {
      // One above the other.
      bounds = Rect.fromLTRB(
        first.left < second.left ? first.left : second.left,
        first.bottom,
        first.right > second.right ? first.right : second.right,
        second.top,
      );
    } else {
      debugPrint(
        'foldable: ignoring viewport segments that overlap or are out of '
        'order: $segments',
      );
      return null;
    }

    return ReservedRegion(
      kind: ReservedRegionKind.division,
      bounds: bounds,
      isActive: true,
    );
  }

  @override
  Stream<FoldableData> get events => _events ??= _createEventStream();

  Stream<FoldableData> _createEventStream() {
    late final StreamController<FoldableData> controller;
    StreamSubscription<void>? subscription;
    Timer? settle;
    FoldableData? last;

    void emit() {
      if (controller.isClosed) return;
      final FoldableData? data = _read();
      if (data == null || data == last) return;
      last = data;
      controller.add(data);
    }

    controller = StreamController<FoldableData>.broadcast(
      onListen: () {
        final FoldableData? first = _read();
        if (first == null ||
            first.capabilities.supportLevel ==
                FoldableSupportLevel.unsupported) {
          controller.close();
          return;
        }
        last = first;
        controller.add(first);

        subscription = source.changes.listen((_) {
          emit();
          settle?.cancel();
          settle = Timer(settleDelay, emit);
        });
      },
      onCancel: () async {
        settle?.cancel();
        settle = null;
        last = null;
        // Cleared before awaiting, so a listener arriving during the await
        // keeps its own subscription.
        final StreamSubscription<void>? cancelled = subscription;
        subscription = null;
        await cancelled?.cancel();
      },
    );

    return controller.stream;
  }

  /// Drops the cached stream and the remembered fold, so a test can start
  /// clean.
  void debugReset() {
    _events = null;
    _foldSeen = false;
  }

  @override
  Future<Map<String, Object?>> debugDumpNativeApi() async {
    final WebFoldReading reading;
    try {
      reading = source.read();
    } catch (error) {
      return <String, Object?>{'error': error.toString()};
    }
    return <String, Object?>{
      'viewportSegments': reading.hasViewportSegments,
      'devicePosture': reading.hasDevicePosture,
      'segments': <String>[
        for (final Rect segment in reading.segments) segment.toString(),
      ],
      'posture': reading.posture,
    };
  }
}
