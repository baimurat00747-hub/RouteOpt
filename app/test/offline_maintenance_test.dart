import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/offline_areas_sheet.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

void main() {
  testWidgets(
    'maintenance exposes corrupt files and only deletes the selected file',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'road-maintenance-',
      );
      final corrupt = File('${directory.path}/corrupt.json')
        ..writeAsStringSync('broken');
      final staging = File('${directory.path}/retained.tmp')
        ..writeAsStringSync('interrupted');
      final store = RoadPackageStore(
        directory: () async => directory,
        bundle: () async => null,
      );
      addTearDown(store.dispose);
      addTearDown(() => directory.deleteSync(recursive: true));
      await tester.runAsync(store.load);
      expect(corrupt.existsSync(), isTrue);
      expect(staging.existsSync(), isTrue);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineAreasSheet(
              store: store,
              onShow: (_) {},
              onSave: () async {},
              radiusM: 250,
            ),
          ),
        ),
      );
      expect(find.text('corrupt.json'), findsOneWidget);
      final row = find.ancestor(
        of: find.text('corrupt.json'),
        matching: find.byType(ListTile),
      );
      final remove = find.descendant(
        of: row,
        matching: find.text('Удалить файл'),
      );
      await tester.ensureVisible(remove);

      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.text('Удалить файл?'), findsOneWidget);
      expect(find.textContaining('«corrupt.json»'), findsOneWidget);
      await tester.tap(find.text('Оставить'));
      await tester.pumpAndSettle();
      expect(corrupt.existsSync(), isTrue);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-removal')));


      for (
        var i = 0;
        i < 100 && find.text('Выбранный файл удалён.').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Выбранный файл удалён.'), findsOneWidget);
      expect(corrupt.existsSync(), isFalse);
      expect(staging.existsSync(), isTrue);
      expect(find.text('corrupt.json'), findsNothing);
    },
  );
}
