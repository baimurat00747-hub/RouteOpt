import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:traffic_router/app.dart';
import 'package:traffic_router/shared/data/route_repository.dart';
import 'package:traffic_router/shared/models/route_result.dart';

late DemoMapData fixtureMap;

class LoadedDemoRepository extends DemoRouteRepository {
  @override
  Future<DemoMapData> loadMap() async => fixtureMap;
}

void main() {
  setUpAll(() async {
    final body = FontLoader('RouteBody')
      ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    final display = FontLoader('RouteDisplay')
      ..addFont(rootBundle.load('assets/fonts/RobotoCondensed-Bold.ttf'));
    await body.load();
    await display.load();
    final fallback = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    await fallback.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    fixtureMap = await DemoRouteRepository().loadMap();
  });

  testWidgets('complete route selection and demo trip flow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _boot(tester);
    expect(find.text('Where are you\nheading?'), findsOneWidget);
    expect(find.text('Offline demo'), findsOneWidget);
    await _capture(tester, 'plan-mobile');
    await _tap(tester, find.byKey(const Key('find-routes')));
    expect(find.text('Two ways to get there.'), findsOneWidget);
    await _capture(tester, 'routes-mobile');
    await _tap(tester, find.byKey(const ValueKey('route-alternative')));
    await _tap(tester, find.text('Preview this route'));
    expect(find.text('Alternative route'), findsOneWidget);
    expect(find.text('Take a closer look.'), findsOneWidget);
    await _tap(tester, find.text('Start demo trip'));
    expect(find.text('Enjoy the way there.'), findsOneWidget);
    await _capture(tester, 'trip-mobile');
    await _tap(tester, find.text('Mark as arrived'));
    expect(find.text('You’ve arrived. Almost.'), findsOneWidget);
    await _tap(tester, find.text('Plan another route'));
    expect(find.text('Where are you\nheading?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty tabs guide the user back to planning', (tester) async {
    await _boot(tester);
    await _tap(tester, find.text('Routes'));
    expect(find.text('Every route starts somewhere'), findsOneWidget);
    await _tap(tester, find.text('Plan a route'));
    await _tap(tester, find.text('Trip'));
    expect(find.text('Your next journey is waiting'), findsOneWidget);
    await _tap(tester, find.text('Plan a route'));
    expect(find.text('Where are you\nheading?'), findsOneWidget);
  });

  testWidgets('demo trip cancellation requires confirmation', (tester) async {
    await _boot(tester);
    await _tap(tester, find.byKey(const Key('find-routes')));
    await _tap(tester, find.text('Preview this route'));
    await _tap(tester, find.text('Start demo trip'));
    await _tap(tester, find.text('End demo trip'));
    await _tap(tester, find.text('Keep exploring'));
    expect(find.text('Enjoy the way there.'), findsOneWidget);
    await _tap(tester, find.text('End demo trip'));
    await _tap(tester, find.text('End trip'));
    expect(find.text('Take a closer look.'), findsOneWidget);
  });

  testWidgets(
    'small screen with large text has no overflow through all pages',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _boot(tester);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.byKey(const Key('find-routes')));
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('Preview this route'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('wide layout uses side navigation and renders route map', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _boot(tester);
    expect(find.byType(NavigationBar), findsNothing);
    await _capture(tester, 'plan-wide');
    await _tap(tester, find.byKey(const Key('find-routes')));
    expect(find.text('SCHEMATIC MAP'), findsOneWidget);
    await _capture(tester, 'routes-wide');
    expect(tester.takeException(), isNull);
  });
}

Future<void> _boot(WidgetTester tester) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: const Key('app-preview'),
      child: TrafficRouterApp(
        offlineDemo: true,
        repository: LoadedDemoRepository(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}


Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_PREVIEWS')) return;
  await tester.drag(
    find.byType(SingleChildScrollView).first,
    const Offset(0, 2000),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('app-preview')),
    );
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = await Directory(
      '${Directory.systemTemp.path}/traffic-router-preview',
    ).create(recursive: true);
    await File(
      '${directory.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
