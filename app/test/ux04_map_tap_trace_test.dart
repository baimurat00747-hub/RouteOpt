


import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_dashboard.dart';
import 'package:traffic_router/features/mapgl/map_tap_trace.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart'
    show MapGLView, MapHttpPolicy;

import 'map_screen_test.dart' as h;

const denied = LocationFailure('denied_forever');

void main() {
  final buildTrace = MapTapTrace.instance;
  late List<String> lines;
  tearDown(() => MapTapTrace.instance = buildTrace);

  MapTapTrace enable({bool fixture = false}) {
    lines = [];
    return MapTapTrace.instance = MapTapTrace(
      enabled: true,
      fixture: fixture,
      sink: lines.add,
      settle: const Duration(milliseconds: 100),
    );
  }

  test('a normal build has neither the trace nor the fixture', () async {
    expect(buildTrace.enabled, isFalse);
    expect(buildTrace.fixture, isFalse);
    final silent = MapTapTrace(enabled: false, sink: (_) => fail('logged'));
    silent.count('flutter.down');
    silent.attachPage(() async => {'sent.tap': 1});
    silent.scheduleDump('gesture');
    expect(silent.counts, isEmpty);
    expect(await silent.dump('gesture'), isNull);
  });

  testWidgets('a normal screen draws no fixture and counts nothing', (
    tester,
  ) async {
    final harness = await h.launch(tester, failure: denied);
    await tester.pumpAndSettle();
    expect(harness.map!.geometry, isEmpty);
    expect(harness.map!.results, isEmpty);
    expect(harness.map!.intersections, isEmpty);
    expect(harness.map!.fit, isNull);
    harness.tap(h.target);
    await tester.pump();
    expect(MapTapTrace.instance.counts, isEmpty);
  });

  test('only safe names are counted and merged from the page', () async {
    final trace = enable();
    trace
      ..count('flutter.down')
      ..count('flutter.down')
      ..count('43.23825')
      ..count('url.https://x')
      ..count('Upper.case')
      ..count('sent.tap2');
    expect(trace.counts, {'flutter.down': 2});
    expect(
      MapTapTrace.sanitize(<Object, Object>{
        'dom.touchend': 2,
        '76.9455': 1,
        'sdk.click': -1,
        'sdk.key': 'value',
        'sent.tap': 1,
        7: 7,
      }),
      {'dom.touchend': 2, 'sent.tap': 1},
    );
    expect(MapTapTrace.sanitize('not a map'), isEmpty);
    trace.attachPage(() async => {'sent.tap': 1, 'dom.touchend': 2});
    expect(
      await trace.dump('gesture'),
      'MAP_TAP_TRACE #1 gesture dom.touchend=2 flutter.down=2 sent.tap=1',
    );
    Future<Map<String, int>> failing() async => throw StateError('gone');
    trace.attachPage(failing);
    expect(
      await trace.dump('https://x?key=1'),
      'MAP_TAP_TRACE #2 dump flutter.down=2 trace.page_unavailable=1',
    );
    trace.detachPage(failing);
    expect(
      await trace.dump('gesture'),
      'MAP_TAP_TRACE #3 gesture flutter.down=2',
    );
    expect(lines, hasLength(3));
  });

  test('a long dump is logged in whole-counter parts logcat keeps', () async {

    final trace = enable();
    const letters = 'abcdefghij';
    trace.attachPage(
      () async => {
        for (final a in letters.split(''))
          for (final b in letters.split('')) 'dom.counter_$a$b': 12,
      },
    );
    final whole = await trace.dump('gesture');
    expect(whole!.length, greaterThan(MapTapTrace.maxLine));
    expect(lines.length, greaterThan(1));
    final pairs = <String>[];
    for (final (i, line) in lines.indexed) {
      expect(line.length, lessThanOrEqualTo(MapTapTrace.maxLine));
      final head = 'MAP_TAP_TRACE #1 gesture [${i + 1}/${lines.length}] ';
      expect(line, startsWith(head));
      pairs.addAll(line.substring(head.length).split(' '));
    }

    expect(pairs, whole.split(' ').skip(3).toList());
    expect(pairs, hasLength(100));
    expect(
      pairs.every((p) => RegExp(r'^dom\.counter_[a-j]{2}=12$').hasMatch(p)),
      isTrue,
    );

    trace.attachPage(() async => {'sent.tap': 1});
    expect(await trace.dump('gesture'), 'MAP_TAP_TRACE #2 gesture sent.tap=1');
    expect(lines.last, 'MAP_TAP_TRACE #2 gesture sent.tap=1');
  });

  test('only the SDK script ends the map on 401/403/429; other denied '
      'resources explain a later timeout', () {
    final sdk = Uri.parse('https://mapgl.2gis.com/api/js/v1');
    final tile = Uri.parse(
      'https://tile3.maps.2gis.com/tiles/v2?x=1&key=secret',
    );
    expect(MapHttpPolicy.denial(401), 'access');
    expect(MapHttpPolicy.denial(403), 'access');
    expect(MapHttpPolicy.denial(429), 'quota');
    expect(MapHttpPolicy.denial(404), isNull);
    expect(MapHttpPolicy.denial(null), isNull);

    expect(MapHttpPolicy.essential(null), isTrue);
    expect(MapHttpPolicy.essential(sdk), isTrue);
    expect(MapHttpPolicy.essential(tile), isFalse);
    expect(MapHttpPolicy.failure('timeout', 'access'), 'access');
    expect(MapHttpPolicy.failure('timeout', null), 'timeout');
    expect(MapHttpPolicy.failure('style', 'access'), 'style');

    final name = MapHttpPolicy.traceName(403, tile);
    expect(name, 'view.http.forbidden.tile_maps_gis_com.tiles_v');
    expect(MapTapTrace.validName(name), isTrue);
    expect(name, isNot(contains('secret')));
    expect(MapHttpPolicy.traceName(429, null), 'view.http.too_many.none.none');
    final long = Uri.parse(
      'https://averyveryverylonghostname.example-provider.com/'
      'aaaaaaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbb/c',
    );
    for (final status in [401, 403, 404, 429, 500, 418]) {
      expect(
        MapTapTrace.validName(MapHttpPolicy.traceName(status, long)),
        isTrue,
      );
    }
  });

  testWidgets('the view counts every pointer once and stops on dispose', (
    tester,
  ) async {
    final trace = enable();
    final events = <MapEvent>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MapGLView(apiKey: '', styleId: '', onEvent: events.add),
      ),
    );
    await tester.pump();
    expect(events.single.code, 'missing_key');
    await tester.tapAt(const Offset(100, 100));
    final counts = {
      'view.load': 1,
      'view.fail.missing_key': 1,
      'flutter.down': 1,
      'flutter.up': 1,
    };
    expect(trace.counts, counts);

    await tester.pump(const Duration(milliseconds: 150));
    expect(lines, [
      'MAP_TAP_TRACE #1 gesture flutter.down=1 flutter.up=1 '
          'view.fail.missing_key=1 view.load=1',
    ]);
    await tester.pumpWidget(const SizedBox());
    await tester.tapAt(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 150));
    expect(trace.counts, counts);
    expect(lines, hasLength(1));
  });

  testWidgets('the screen counts applied and held map events', (tester) async {
    final trace = enable();
    final harness = h.Harness()..location.failure = denied;
    await tester.pumpWidget(harness.widget);
    addTearDown(harness.location.updates.close);
    addTearDown(harness.store.dispose);

    harness.tap(h.target);
    await tester.pump();
    expect(find.byKey(const Key('place-card')), findsNothing);
    harness.map!.onEvent(const MapEvent('ready'));
    await tester.pumpAndSettle();
    harness.tap(h.target);
    await tester.pump();
    expect(find.byKey(const Key('place-card')), findsOneWidget);

    harness.map!.onEvent(
      const MapEvent('intersection_tap', intersectionId: 'x', generation: 0),
    );
    harness.map!.onEvent(const MapEvent('result_tap', index: 0, generation: 0));
    harness.map!.onEvent(
      const MapEvent('camera', camera: MapCamera(h.start, 15), user: true),
    );
    await tester.pump();
    expect(trace.counts, {
      'screen.tap.ignored': 1,
      'screen.tap.applied': 1,
      'screen.place.opened': 1,
      'screen.intersection_tap.ignored': 1,
      'screen.result_tap.ignored': 1,
      'screen.camera.user': 1,
    });
    expect(harness.services.routes, isEmpty);
    final line = await trace.dump('gesture');
    expect(line, isNot(contains('43.')));
    expect(line, isNot(contains('76.')));
  });

  testWidgets(
    'the fixture draws a synthetic line and markers, fits the line and '
    'its markers neither select nor scan',
    (tester) async {
      enable(fixture: true);
      final harness = await h.launch(tester, failure: denied);
      await tester.pumpAndSettle();
      final map = harness.map!;
      expect(map.geometry, MapTapTrace.fixtureLine);
      expect(map.results, MapTapTrace.fixtureResults);
      expect(map.intersections, MapTapTrace.fixtureIntersections);
      expect(map.intersectionIds, MapTapTrace.fixtureIntersectionIds);

      final dashboard = tester.state<MapDashboardState>(
        find.byType(MapDashboard),
      );
      expect(
        map.fit!.points.map((p) => p.toJson()),
        boundsOf(MapTapTrace.fixtureLine).map((p) => p.toJson()),
      );
      expect(map.fit!.padding, dashboard.coveredInsets());
      expect(map.fit!.padding.top, greaterThan(0));
      expect(map.fit!.padding.bottom, greaterThan(0));
      map.onEvent(
        const MapEvent(
          'intersection_tap',
          intersectionId: 'trace_a',
          generation: 0,
        ),
      );
      map.onEvent(const MapEvent('result_tap', index: 0, generation: 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('place-card')), findsNothing);
      expect(harness.map!.selected, isNull);
      expect(harness.map!.destination, isNull);

      final fit = harness.map!.fit;
      harness.tap(h.target);
      await tester.pump();
      expect(find.byKey(const Key('place-card')), findsOneWidget);
      expect(harness.map!.geometry, MapTapTrace.fixtureLine);
      expect(harness.map!.fit, same(fit));
      expect(harness.services.routes, isEmpty);
      expect(harness.services.finds, isEmpty);
    },
  );
}
