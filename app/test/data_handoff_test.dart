import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real OSM package reaches lane export without network or lost provenance',
    () async {
      final directory = await Directory.systemTemp.createTemp('b-handoff-');
      addTearDown(() => directory.delete(recursive: true));
      final bytes = await File(
        'assets/offline/almaty-pilot.roads.json',
      ).readAsBytes();
      final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final store = RoadPackageStore(
        directory: () async => directory,
        bundle: () async => bytes,
      );
      addTearDown(store.dispose);
      var requests = 0;
      final services = HttpMapServices(
        roadStore: store,
        client: MockClient((_) async {
          requests++;
          throw StateError('Network is forbidden in this scenario');
        }),
      );
      addTearDown(services.close);
      final junctions = await services.intersections(almatyCenter, null, 250);
      expect(junctions, isNotEmpty);
      var approaches = 0;
      for (final junction in junctions) {
        final exported = jsonDecode(jsonEncode(junction.lanesToJson())) as Map;
        expect(exported['source'], 'OpenStreetMap');
        expect(exported['license'], envelope['license']);
        expect(exported['verified_legal_permissions'], isFalse);
        expect(exported['source_timestamp_utc'], isNotNull);
        expect(
          DateTime.parse(exported['source_timestamp_utc'] as String),
          DateTime.parse(envelope['source_timestamp_utc'] as String),
        );
        expect(
          DateTime.parse(exported['source_fetched_at_utc'] as String),
          DateTime.parse(envelope['fetched_at_utc'] as String),
        );
        expect(exported['location'], junction.location.toJson());
        approaches += (exported['approaches'] as List).length;
      }
      expect(approaches, greaterThan(0));
      expect(requests, 0);
    },
  );
}
