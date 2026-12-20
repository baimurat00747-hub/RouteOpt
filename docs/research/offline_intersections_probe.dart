


import 'dart:convert';
import 'dart:io';

import '../../app/lib/features/mapgl/map_contract.dart';
import '../../app/lib/features/mapgl/osm_intersections.dart';

Map<String, Object?> inspect(Map<String, dynamic> osm, GeoPoint origin) {
  final watch = Stopwatch()..start();
  final index = OsmRoadIndex(osm);
  final buildUs = watch.elapsedMicroseconds;
  final counts = <String, int>{};
  final signatures = <String, Object?>{};
  final laneStatuses = <String, int>{};
  for (final radius in [50.0, 250.0, 1000.0]) {
    final results = index.nearby(origin, null, radius);
    counts['${radius.toInt()}m'] = results.length;
    signatures['${radius.toInt()}m'] = [
      for (final junction in results)
        {
          'id': junction.id,
          'location': junction.location.toJson(),
          'distance_m': junction.distanceM,
          'approach': junction.approach.map((p) => p.toJson()).toList(),
          'lanes': junction
              .withLaneDetails()
              .laneGuidance!
              .map((lane) => lane.toJson())
              .toList(),
        },
    ];
    if (radius == 1000) {
      for (final junction in results) {
        for (final lane in junction.withLaneDetails().laneGuidance!) {
          laneStatuses.update(
            lane.status.name,
            (n) => n + 1,
            ifAbsent: () => 1,
          );
        }
      }
    }
  }
  return {
    'build_us': buildUs,
    'build_and_three_queries_us': watch.elapsedMicroseconds,
    'junction_counts': counts,
    'lane_approach_statuses_1000m': laneStatuses,
    'signature': jsonEncode(signatures),
  };
}

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(
      'Usage: dart offline_intersections_probe.dart <local-source>',
    );
    exitCode = 64;
    return;
  }
  final file = File(args.single);
  if (file.lengthSync() > 16 * 1024 * 1024) {
    throw const FormatException('Research probe source exceeds 16 MiB');
  }
  final firstBytes = file.readAsBytesSync();
  final first = jsonDecode(utf8.decode(firstBytes)) as Map<String, dynamic>;
  final manifest = first['manifest'] as Map<String, dynamic>;
  if (manifest['license'] != 'ODbL-1.0') {
    throw const FormatException('Expected the local OSM pilot wrapper');
  }

  final pilot =
      jsonDecode(File('config/routing-pilot.json').readAsStringSync())
          as Map<String, dynamic>;
  final core = pilot['core'] as Map<String, dynamic>;
  final origin = GeoPoint(
    lat: ((core['south'] as num) + (core['north'] as num)) / 2,
    lon: ((core['west'] as num) + (core['east'] as num)) / 2,
  );
  final osm = first['osm'] as Map<String, dynamic>;
  final resultA = inspect(osm, origin);

  final second = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final resultB = inspect(second['osm'] as Map<String, dynamic>, origin);
  final equal = resultA.remove('signature') == resultB.remove('signature');
  if (!equal) throw StateError('Local reload changed query results');
  final types = <String, int>{};
  for (final element in osm['elements'] as List) {
    final type = (element as Map)['type'] as String;
    types.update(type, (n) => n + 1, ifAbsent: () => 1);
  }
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'network_operations': 0,
      'source_timestamp_utc': manifest['source_timestamp'],
      'retrieved_at_utc': manifest['retrieved_at'],
      'wrapper_bytes': firstBytes.length,
      'wrapper_gzip_bytes': gzip.encode(firstBytes).length,
      'elements_by_type': types,
      'first_pass': resultA,
      'fresh_index_after_disk_reread': resultB,
      'same_results_after_reread': equal,
      'scope':
          'Candidate geometry feasibility only; not coverage or legal validation',
    }),
  );
}
