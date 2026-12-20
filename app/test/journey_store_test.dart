import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';

void main() {
  test(
    'local favorites, profile and history survive reopening without GPS traces',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navigator-store-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/journeys.json');
      final store = JourneyStore(file: () async => file);
      const home = SavedPlace('Дом', GeoPoint(lat: 43, lon: 76), kind: 'home');
      await Future.wait([
        store.savePlace(home),
        store.preferences(driverName: 'Алия', circle: false),
      ]);
      await store.finish(
        JourneyRecord(home, DateTime.utc(2026, 10, 15), 300, 60),
      );
      await store.savePlace(
        const SavedPlace(
          'Новый дом',
          GeoPoint(lat: 43.1, lon: 76),
          kind: 'home',
        ),
      );
      store.dispose();
      final restored = JourneyStore(file: () async => file);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.name, 'Алия');
      expect(restored.showSearchCircle, false);
      expect(restored.favorites, hasLength(1));
      expect(restored.special('home')!.name, 'Новый дом');
      expect(restored.history.single.estimateS, 60);
      expect(restored.history.single.finishedAt.isUtc, true);
      expect(await file.readAsString(), isNot(contains('origin')));
      await restored.removePlace(restored.favorites.single);
      expect(restored.special('home'), isNull);
    },
  );

  test(
    'unreadable storage keeps usable in-memory state with an explicit error',
    () async {
      final store = JourneyStore(
        file: () async => throw const FileSystemException('fixture'),
      );
      addTearDown(store.dispose);
      await store.load();
      expect(store.storageError, isNotNull);
      await store.preferences(driverName: 'Водитель 2');
      expect(store.name, 'Водитель 2');
      expect(store.storageError, contains('сохранение не удалось'));
      expect(
        SavedPlace.parse({
          'name': 'bad',
          'point': {'lat': 200, 'lon': 2},
        }),
        isNull,
      );
    },
  );
}
