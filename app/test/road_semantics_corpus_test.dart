import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/osm_intersections.dart';

void main() {
  final corpusPath = File('../fixtures/road_semantics_v1.json').existsSync()
      ? '../fixtures/road_semantics_v1.json'
      : 'fixtures/road_semantics_v1.json';
  final corpus =
      jsonDecode(File(corpusPath).readAsStringSync()) as Map<String, dynamic>;
  for (final rawCase in corpus['cases'] as List<dynamic>) {
    final c = rawCase as Map<String, dynamic>;
    test('shared road semantics: ${c['id']}', () {
      final index = OsmRoadIndex({'elements': c['elements']});
      final junctions = index.nearby(
        const GeoPoint(lat: 43.235, lon: 76.9435),
        90,
        250,
      );
      final target = junctions.firstWhere((junction) => junction.id == '3');
      expect(
        target.approach.isNotEmpty,
        c['expected']['preview_forward_reachable'],
      );
      final backward = index
          .nearby(const GeoPoint(lat: 43.235, lon: 76.9445), 270, 250)
          .firstWhere((junction) => junction.id == '1');
      expect(
        backward.approach.isNotEmpty,
        c['expected']['backward_transition'],
      );
      if (c['expected']['reverse_transition'] != null) {
        final behind = junctions.firstWhere((junction) => junction.id == '1');
        expect(behind.approach.isNotEmpty, c['expected']['reverse_transition']);
      }
    });
  }
  for (final rawCase in corpus['identity_cases'] as List<dynamic>) {
    final c = rawCase as Map<String, dynamic>;
    test('shared identity: ${c['id']}', () {
      if (c['accepted'] as bool) {
        final index = OsmRoadIndex({'elements': c['elements']});
        expect(
          index
              .nearby(const GeoPoint(lat: 43.235, lon: 76.9435), 90, 250)
              .firstWhere((junction) => junction.id == '3')
              .approach,
          isNotEmpty,
        );
      } else {
        expect(
          () => OsmRoadIndex({'elements': c['elements']}),
          throwsFormatException,
        );
      }
    });
  }
}
