import 'dart:async';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';
import 'package:foldable/src/platform/foldable_web_platform.dart';

/// Safari's viewport on the iPhone Duo inner display, in CSS pixels.
const Size kViewport = Size(951, 669);

/// Book pose: two segments side by side, split at 476 with no gap.
const List<Rect> kBook = <Rect>[
  Rect.fromLTWH(0, 0, 476, 669),
  Rect.fromLTWH(476, 0, 475, 669),
];

/// Tabletop: two segments one above the other, split at 334 with no gap.
const List<Rect> kTabletop = <Rect>[
  Rect.fromLTWH(0, 0, 951, 334),
  Rect.fromLTWH(0, 334, 951, 335),
];

const List<Rect> kFlat = <Rect>[Rect.fromLTWH(0, 0, 951, 669)];

WebFoldReading reading({
  List<Rect> segments = kFlat,
  String? posture = 'continuous',
  bool hasViewportSegments = true,
  bool? hasDevicePosture,
}) => WebFoldReading(
  hasViewportSegments: hasViewportSegments,
  hasDevicePosture: hasDevicePosture ?? posture != null,
  segments: segments,
  posture: posture,
);

/// A browser that reports [current], with one listener set per [changes]
/// subscription, as the real source has.
class FakeFoldSource implements WebFoldSource {
  FakeFoldSource(this.current);

  WebFoldReading current;
  Object? throwOnRead;
  final List<StreamController<void>> _active = <StreamController<void>>[];
  int listens = 0;
  int cancels = 0;

  /// How many sets of browser listeners are attached.
  int get attached => _active.length;

  bool get hasListener => attached > 0;

  void change([WebFoldReading? next]) {
    if (next != null) current = next;
    for (final StreamController<void> controller in _active) {
      controller.add(null);
    }
  }

  @override
  WebFoldReading read() {
    if (throwOnRead != null) throw throwOnRead!;
    return current;
  }

  @override
  Stream<void> get changes {
    late final StreamController<void> controller;
    controller = StreamController<void>(
      onListen: () {
        listens++;
        _active.add(controller);
      },
      onCancel: () {
        cancels++;
        _active.remove(controller);
      },
    );
    return controller.stream;
  }
}

void main() {
  group('divisionBetween', () {
    test('side by side', () {
      expect(
        WebFoldable.divisionBetween(kBook)!.bounds,
        const Rect.fromLTRB(476, 0, 476, 669),
      );
    });

    test('stacked', () {
      expect(
        WebFoldable.divisionBetween(kTabletop)!.bounds,
        const Rect.fromLTRB(0, 334, 951, 334),
      );
    });

    test('a hinge gap becomes the width', () {
      expect(
        WebFoldable.divisionBetween(const <Rect>[
          Rect.fromLTWH(0, 0, 400, 669),
          Rect.fromLTWH(440, 0, 400, 669),
        ])!.bounds,
        const Rect.fromLTRB(400, 0, 440, 669),
      );
    });

    test('one segment has no division', () {
      expect(WebFoldable.divisionBetween(kFlat), isNull);
    });

    test('overlapping segments have no division', () {
      expect(
        WebFoldable.divisionBetween(const <Rect>[
          Rect.fromLTWH(0, 0, 500, 669),
          Rect.fromLTWH(450, 0, 501, 669),
        ]),
        isNull,
      );
    });
  });

  group('decode', () {
    test('without either API the platform is unsupported', () {
      expect(
        WebFoldable.decode(
          reading(hasViewportSegments: false, posture: null, segments: []),
        ),
        FoldableData.unsupported,
      );
    });

    test('a single segment reports no fold yet', () {
      final FoldableData data = WebFoldable.decode(reading());

      expect(
        data.capabilities.supportLevel,
        FoldableSupportLevel.availableNoHinge,
      );
      expect(data.isFoldable, isFalse);
      expect(data.status, HingeStatus.fullyOpen);
      expect(data.regions, isEmpty);
      expect(data.angleDegrees, isNull);
      expect(
        data.capabilities.strategy,
        FoldableCapabilities.viewportSegmentsStrategy,
      );
      expect(data.capabilities.hingeApiPresent, isTrue);
      expect(data.capabilities.regionApiPresent, isTrue);
    });

    test('book pose reports a zero-width vertical division', () {
      final FoldableData data = WebFoldable.decode(
        reading(segments: kBook, posture: 'folded'),
      );

      expect(data.capabilities.supportLevel, FoldableSupportLevel.available);
      expect(data.isFoldable, isTrue);
      expect(data.status, HingeStatus.partiallyOpen);
      expect(data.angleDegrees, isNull);
      expect(data.regions, const <ReservedRegion>[
        ReservedRegion(
          kind: ReservedRegionKind.division,
          bounds: Rect.fromLTRB(476, 0, 476, 669),
          isActive: true,
        ),
      ]);
    });

    test('tabletop reports a zero-height horizontal division', () {
      final FoldableData data = WebFoldable.decode(
        reading(segments: kTabletop, posture: 'folded'),
      );

      expect(data.regions.single.bounds, const Rect.fromLTRB(0, 334, 951, 334));
    });

    test('a gap between the segments becomes the division width', () {
      final FoldableData data = WebFoldable.decode(
        reading(
          segments: const <Rect>[
            Rect.fromLTWH(0, 0, 400, 669),
            Rect.fromLTWH(440, 0, 400, 669),
          ],
          posture: 'folded',
        ),
      );

      expect(data.regions.single.bounds, const Rect.fromLTRB(400, 0, 440, 669));
    });

    test('a split viewport without the posture API reads as folded', () {
      final FoldableData data = WebFoldable.decode(
        reading(segments: kBook, posture: null),
      );

      expect(data.status, HingeStatus.partiallyOpen);
      expect(data.capabilities.hingeApiPresent, isFalse);
    });

    test('the folded posture before the segments update has no region', () {
      // Safari announces the posture before it splits the viewport.
      final FoldableData data = WebFoldable.decode(reading(posture: 'folded'));

      expect(data.status, HingeStatus.partiallyOpen);
      expect(data.isFoldable, isTrue);
      expect(data.regions, isEmpty);
    });

    test('more than two segments report no division', () {
      final FoldableData data = WebFoldable.decode(
        reading(
          segments: const <Rect>[
            Rect.fromLTWH(0, 0, 300, 669),
            Rect.fromLTWH(300, 0, 300, 669),
            Rect.fromLTWH(600, 0, 351, 669),
          ],
          posture: 'folded',
        ),
      );

      expect(data.regions, isEmpty);
    });

    test('two segments with the continuous posture read as flat', () {
      final FoldableData data = WebFoldable.decode(
        reading(segments: kBook, posture: 'continuous'),
      );

      expect(data.status, HingeStatus.fullyOpen);
      expect(data.regions, hasLength(1));
      expect(
        DisplayFeatureBridge.build(
          mode: DisplayFeatureBridgeMode.full,
          regions: data.regions,
          status: data.status,
          allowZeroWidthDivisions: true,
        ),
        isEmpty,
      );
    });

    test('only the Viewport Segments API is needed', () {
      final FoldableData data = WebFoldable.decode(
        reading(segments: kBook, posture: null),
      );

      expect(data.capabilities.supportLevel, FoldableSupportLevel.available);
      expect(data.status, HingeStatus.partiallyOpen);
    });

    test('an unknown posture is unknown', () {
      expect(
        WebFoldable.decode(reading(posture: 'bent')).status,
        HingeStatus.unknown,
      );
    });

    test('a device stays foldable after it has folded once', () {
      final FoldableData data = WebFoldable.decode(reading(), foldSeen: true);

      expect(data.isFoldable, isTrue);
      expect(data.capabilities.supportLevel, FoldableSupportLevel.available);
      expect(data.status, HingeStatus.fullyOpen);
    });
  });

  group('WebFoldable', () {
    test('getSnapshot remembers a fold it has seen', () async {
      final FakeFoldSource source = FakeFoldSource(
        reading(segments: kBook, posture: 'folded'),
      );
      final WebFoldable platform = WebFoldable(source);

      expect((await platform.getSnapshot()).isFoldable, isTrue);
      source.current = reading();
      expect((await platform.getSnapshot()).isFoldable, isTrue);

      platform.debugReset();
      expect((await platform.getSnapshot()).isFoldable, isFalse);
    });

    test('events closes without emitting when unsupported', () async {
      final WebFoldable platform = WebFoldable(
        FakeFoldSource(
          reading(hasViewportSegments: false, posture: null, segments: []),
        ),
      );

      expect(await platform.events.toList(), isEmpty);
    });

    test('events replays the current state, then each change', () {
      fakeAsync((FakeAsync async) {
        final FakeFoldSource source = FakeFoldSource(reading());
        final WebFoldable platform = WebFoldable(source);
        final List<FoldableData> seen = <FoldableData>[];
        final StreamSubscription<FoldableData> sub = platform.events.listen(
          seen.add,
        );
        async.flushMicrotasks();

        expect(seen.map((FoldableData d) => d.status), <HingeStatus>[
          HingeStatus.fullyOpen,
        ]);

        source.change(reading(segments: kBook, posture: 'folded'));
        async.flushMicrotasks();
        expect(seen.last.regions, hasLength(1));

        sub.cancel();
        async.flushMicrotasks();
        expect(source.hasListener, isFalse);
        expect(async.pendingTimers, isEmpty);
      });
    });

    test(
      'listening again during a cancel keeps one set of listeners',
      () async {
        // Real async: under fakeAsync, an await on a completed cancel future
        // resumes outside the fake zone and the leak goes unseen.
        final FakeFoldSource source = FakeFoldSource(reading());
        final WebFoldable platform = WebFoldable(source);

        final StreamSubscription<FoldableData> first = platform.events.listen(
          (_) {},
        );
        await pumpEventQueue();
        unawaited(first.cancel());
        // A new provider subscribes before the cancel has finished.
        final StreamSubscription<FoldableData> second = platform.events.listen(
          (_) {},
        );
        await pumpEventQueue();
        expect(source.attached, 1);

        await second.cancel();
        await pumpEventQueue();
        expect(source.attached, 0);
        expect(source.listens, source.cancels);
      },
    );

    test('folding upgrades the support level and unfolding keeps it', () {
      fakeAsync((FakeAsync async) {
        final FakeFoldSource source = FakeFoldSource(reading());
        final WebFoldable platform = WebFoldable(source);
        final List<FoldableData> seen = <FoldableData>[];
        bool done = false;
        platform.events.listen(seen.add, onDone: () => done = true);
        async.flushMicrotasks();

        source.change(reading(segments: kBook, posture: 'folded'));
        async.flushMicrotasks();
        source.change(reading());
        async.elapse(WebFoldable.defaultSettleDelay);

        expect(
          seen.map((FoldableData d) => d.capabilities.supportLevel),
          <FoldableSupportLevel>[
            FoldableSupportLevel.availableNoHinge,
            FoldableSupportLevel.available,
            FoldableSupportLevel.available,
          ],
        );
        expect(seen.last.isFoldable, isTrue);
        expect(seen.last.status, HingeStatus.fullyOpen);
        expect(done, isFalse);
      });
    });

    test('a further change restarts the settle delay', () {
      fakeAsync((FakeAsync async) {
        final FakeFoldSource source = FakeFoldSource(reading());
        final WebFoldable platform = WebFoldable(source);
        final List<FoldableData> seen = <FoldableData>[];
        platform.events.listen(seen.add);
        async.flushMicrotasks();

        source.change();
        async.elapse(const Duration(milliseconds: 200));
        source.change();
        async.flushMicrotasks();
        source.current = reading(segments: kBook, posture: 'folded');
        async.elapse(const Duration(milliseconds: 200));
        expect(seen, hasLength(1));

        async.elapse(const Duration(milliseconds: 50));
        expect(seen, hasLength(2));
      });
    });

    group('when reading the browser throws', () {
      late List<FlutterErrorDetails> errors;
      late FlutterExceptionHandler? previous;

      setUp(() {
        errors = <FlutterErrorDetails>[];
        previous = FlutterError.onError;
        FlutterError.onError = errors.add;
      });
      tearDown(() => FlutterError.onError = previous);

      test('getSnapshot reports unsupported', () async {
        final FakeFoldSource source = FakeFoldSource(reading())
          ..throwOnRead = StateError('viewport is a string');

        expect(
          await WebFoldable(source).getSnapshot(),
          FoldableData.unsupported,
        );
        expect(errors, hasLength(1));
      });

      test('events closes without emitting', () async {
        final FakeFoldSource source = FakeFoldSource(reading())
          ..throwOnRead = StateError('viewport is a string');

        expect(await WebFoldable(source).events.toList(), isEmpty);
      });

      test('a failed re-read keeps the last state', () {
        fakeAsync((FakeAsync async) {
          final FakeFoldSource source = FakeFoldSource(reading());
          final List<FoldableData> seen = <FoldableData>[];
          WebFoldable(source).events.listen(seen.add);
          async.flushMicrotasks();

          source.throwOnRead = StateError('segments is not an array');
          source.change();
          async.elapse(WebFoldable.defaultSettleDelay);

          expect(seen, hasLength(1));
          expect(errors, hasLength(2));
        });
      });
    });

    test('hingeAngleStream completes without emitting', () async {
      final FoldablePlatform previous = FoldablePlatform.instance;
      addTearDown(() => FoldablePlatform.instance = previous);
      FoldablePlatform.instance = WebFoldable(
        FakeFoldSource(reading(segments: kBook, posture: 'folded')),
      );

      expect(await Foldable.hingeAngleStream.toList(), isEmpty);
    });

    test('a change is read again once the browser settles', () {
      fakeAsync((FakeAsync async) {
        final FakeFoldSource source = FakeFoldSource(reading());
        final WebFoldable platform = WebFoldable(source);
        final List<FoldableData> seen = <FoldableData>[];
        platform.events.listen(seen.add);
        async.flushMicrotasks();

        // The posture flips first; the segments still describe a flat screen.
        source.change(reading(posture: 'folded'));
        async.flushMicrotasks();
        expect(seen, hasLength(2));
        expect(seen.last.regions, isEmpty);

        // The segments update without a further event.
        source.current = reading(segments: kBook, posture: 'folded');
        async.elapse(
          WebFoldable.defaultSettleDelay - const Duration(milliseconds: 1),
        );
        expect(seen, hasLength(2));

        async.elapse(const Duration(milliseconds: 1));
        expect(seen, hasLength(3));
        expect(seen.last.regions, hasLength(1));
      });
    });

    test('an unchanged reading is not emitted again', () {
      fakeAsync((FakeAsync async) {
        final FakeFoldSource source = FakeFoldSource(reading());
        final WebFoldable platform = WebFoldable(source);
        final List<FoldableData> seen = <FoldableData>[];
        platform.events.listen(seen.add);
        async.flushMicrotasks();

        source.change();
        source.change();
        async.elapse(WebFoldable.defaultSettleDelay);

        expect(seen, hasLength(1));
      });
    });

    test('debugDumpNativeApi describes the browser state', () async {
      final WebFoldable platform = WebFoldable(
        FakeFoldSource(reading(segments: kBook, posture: 'folded')),
      );

      final Map<String, Object?> dump = await platform.debugDumpNativeApi();
      expect(dump['viewportSegments'], isTrue);
      expect(dump['devicePosture'], isTrue);
      expect(dump['posture'], 'folded');
      expect(dump['segments'], hasLength(2));
    });
  });

  group('bridge', () {
    final List<ReservedRegion> zeroWidth = WebFoldable.decode(
      reading(segments: kBook, posture: 'folded'),
    ).regions;

    test('publishes a zero-width division when allowed', () {
      final List<DisplayFeature> features = DisplayFeatureBridge.build(
        mode: DisplayFeatureBridgeMode.full,
        regions: zeroWidth,
        status: HingeStatus.partiallyOpen,
        allowZeroWidthDivisions: true,
      );

      expect(features, const <DisplayFeature>[
        DisplayFeature(
          bounds: Rect.fromLTRB(476, 0, 476, 669),
          type: DisplayFeatureType.fold,
          state: DisplayFeatureState.postureHalfOpened,
        ),
      ]);
    });

    test('still drops a zero-width division by default', () {
      expect(
        DisplayFeatureBridge.build(
          mode: DisplayFeatureBridgeMode.full,
          regions: zeroWidth,
          status: HingeStatus.partiallyOpen,
        ),
        isEmpty,
      );
    });

    test('publishes no division while flat or in cutoutsOnly', () {
      expect(
        DisplayFeatureBridge.build(
          mode: DisplayFeatureBridgeMode.full,
          regions: zeroWidth,
          status: HingeStatus.fullyOpen,
          allowZeroWidthDivisions: true,
        ),
        isEmpty,
      );
      expect(
        DisplayFeatureBridge.build(
          mode: DisplayFeatureBridgeMode.cutoutsOnly,
          regions: zeroWidth,
          status: HingeStatus.partiallyOpen,
          allowZeroWidthDivisions: true,
        ),
        isEmpty,
      );
    });
  });

  testWidgets('outside the web a zero-width division stays unpublished', (
    WidgetTester tester,
  ) async {
    final FoldableData native =
        WebFoldable.decode(reading(segments: kBook, posture: 'folded'))
            .copyWith(
              capabilities: const FoldableCapabilities(
                supportLevel: FoldableSupportLevel.available,
                isFoldable: true,
                hingeApiPresent: true,
                regionApiPresent: true,
                angleUnitVerified: true,
                strategy: 'native',
              ),
            );
    late List<DisplayFeature> features;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: kViewport),
        child: FoldableProvider(
          bridgeMode: DisplayFeatureBridgeMode.full,
          debugData: Stream<FoldableData>.value(native),
          child: Builder(
            builder: (BuildContext context) {
              features = MediaQuery.of(context).displayFeatures;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      DuoMediaQuery.of(tester.element(find.byType(SizedBox))).regions,
      hasLength(1),
    );
    expect(features, isEmpty);
  });

  group('FoldableProvider on the web', () {
    Future<List<DisplayFeature>> pumpProvider(
      WidgetTester tester, {
      required WebFoldable platform,
      required DisplayFeatureBridgeMode mode,
    }) async {
      late List<DisplayFeature> features;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: kViewport),
          child: FoldableProvider(
            platform: platform,
            bridgeMode: mode,
            child: Builder(
              builder: (BuildContext context) {
                features = MediaQuery.of(context).displayFeatures;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      return features;
    }

    testWidgets('full mode splits the screen at the fold', (
      WidgetTester tester,
    ) async {
      final WebFoldable platform = WebFoldable(
        FakeFoldSource(reading(segments: kBook, posture: 'folded')),
      );

      final List<DisplayFeature> features = await pumpProvider(
        tester,
        platform: platform,
        mode: DisplayFeatureBridgeMode.full,
      );

      expect(features.single.bounds, const Rect.fromLTRB(476, 0, 476, 669));
      expect(
        DisplayFeatureSubScreen.avoidBounds(
          MediaQueryData(size: kViewport, displayFeatures: features),
        ),
        hasLength(1),
      );
    });

    testWidgets('the default mode publishes nothing', (
      WidgetTester tester,
    ) async {
      final WebFoldable platform = WebFoldable(
        FakeFoldSource(reading(segments: kBook, posture: 'folded')),
      );

      final List<DisplayFeature> features = await pumpProvider(
        tester,
        platform: platform,
        mode: DisplayFeatureBridgeMode.none,
      );

      expect(features, isEmpty);
    });

    testWidgets('unfolding withdraws the fold', (WidgetTester tester) async {
      final FakeFoldSource source = FakeFoldSource(
        reading(segments: kBook, posture: 'folded'),
      );
      final WebFoldable platform = WebFoldable(source);
      expect(
        await pumpProvider(
          tester,
          platform: platform,
          mode: DisplayFeatureBridgeMode.full,
        ),
        hasLength(1),
      );

      source.change(reading());
      await tester.pump(WebFoldable.defaultSettleDelay);

      final BuildContext context = tester.element(find.byType(SizedBox));
      expect(MediaQuery.of(context).displayFeatures, isEmpty);
      expect(DuoMediaQuery.statusOf(context), HingeStatus.fullyOpen);
    });
  });
}
