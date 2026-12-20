import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/junction.dart';
import 'package:traffic_router/features/mapgl/osm_intersections.dart';

Map<String, Object?> n(
  int id,
  double x,
  double y, {
  Map<String, String> tags = const {},
}) => {
  'type': 'node',
  'id': id,
  'lat': 43 + y * .0001,
  'lon': 76 + x * .0001,
  'tags': tags,
};
Map<String, Object?> w(
  int id,
  List<int> nodes, {
  Map<String, String> tags = const {},
}) => {
  'type': 'way',
  'id': id,
  'nodes': nodes,
  'tags': {'highway': 'residential', 'name': 'Synthetic road', ...tags},
};
Map<String, Object?> relation() => {
  'type': 'relation',
  'id': 99,
  'tags': {'type': 'restriction', 'restriction': 'no_left_turn'},
  'members': [
    {'type': 'way', 'ref': 10, 'role': 'from'},
    {'type': 'way', 'ref': 20, 'role': 'to'},
    {'type': 'node', 'ref': 2, 'role': 'via'},
  ],
};
List<Map<String, Object?>> fixture() => [
  n(1, 0, 0),
  n(2, 10, 0),
  n(3, 20, 0),
  n(4, 10, 10),
  n(5, 10, -10),
  w(10, [1, 2, 3]),
  w(20, [2, 4]),
  w(30, [2, 5]),
];
const start = GeoPoint(lat: 43, lon: 76);
void main() {
  test('preview reports snap and approach independently of list facade', () {
    final index = OsmRoadIndex({'elements': fixture()});
    final good = index.preview(start, 90, 1000);
    expect(good.snapStatus, PreviewSnapStatus.snapped);
    expect(
      good.junctions.single.approachStatus,
      JunctionApproachStatus.reachable,
    );
    expect(
      findOsmJunctions((index, start, 90, 1000)).single.distanceM,
      good.junctions.single.distanceM,
    );
    final mismatch = index.preview(start, 0, 1000);
    expect(mismatch.snapStatus, PreviewSnapStatus.headingMismatch);
    expect(
      mismatch.junctions.single.approachStatus,
      JunctionApproachStatus.snapUnavailable,
    );
    final far = index.preview(const GeoPoint(lat: 43.002, lon: 76), null, 1000);
    expect(far.snapStatus, PreviewSnapStatus.offNetwork);
    expect(
      far.junctions.single.approachStatus,
      JunctionApproachStatus.snapUnavailable,
    );
    expect(
      OsmRoadIndex({'elements': []}).preview(start, null, 50).snapStatus,
      PreviewSnapStatus.offNetwork,
    );
  });

  test(
    'unreachable and unknown rules remain distinct and survive lane export',
    () {
      final disconnected = [
        n(10, 0, 0),
        n(11, 1, 0),
        w(100, [10, 11]),
        ...fixture().skip(1),
      ];

      disconnected.removeWhere((e) => e['type'] == 'way' && e['id'] == 10);
      disconnected.add(w(10, [2, 3]));
      final clean = OsmRoadIndex({
        'elements': disconnected,
      }).preview(start, 90, 1000);
      expect(
        clean.junctions.single.approachStatus,
        JunctionApproachStatus.unreachable,
      );
      final uncertain = OsmRoadIndex({
        'elements': [
          ...disconnected,
          w(101, [10, 999]),
        ],
      }).preview(start, 90, 1000);
      final junction = uncertain.junctions.single;
      expect(
        junction.approachStatus,
        JunctionApproachStatus.insufficientRuleContext,
      );
      expect(uncertain.ruleWarnings, ['incomplete_way_references']);
      expect(
        junction.withLaneDetails().lanesToJson()['approach_status'],
        'insufficient_rule_context',
      );
      expect(junction.lanesToJson()['rule_warnings'], [
        'incomplete_way_references',
      ]);
      expect(uncertain.sourceLimitation, 'bounded_osm_coverage_unknown');
    },
  );

  test(
    'unsupported and incomplete reasons are independent of a reachable approach',
    () {
      final unsupported = relation();
      unsupported['tags'] = {
        'type': 'restriction',
        'restriction': 'no_left_turn',
        'restriction:conditional': 'no_left_turn @ (wet)',
      };
      final preview = OsmRoadIndex({
        'elements': [...fixture(), unsupported],
      }).preview(start, 90, 1000);
      expect(
        preview.junctions.single.approachStatus,
        JunctionApproachStatus.reachable,
      );
      expect(preview.hasUnsupportedRules, isTrue);
      expect(preview.hasIncompleteRuleContext, isFalse);
      expect(preview.ruleWarnings, ['unsupported_restriction_rules']);
      expect(
        preview.junctions.single.withLaneDetails().ruleWarnings,
        preview.ruleWarnings,
      );
      expect(preview.ruleProfile, 'osm_motorcar_preview_v1');
    },
  );

  test('source identities are unique within each OSM namespace', () {
    for (final element in [
      n(1, 0, 0),
      w(10, [1, 2]),
      relation(),
    ]) {
      for (final elements in [
        [...fixture(), relation(), element],
        [element, ...fixture(), relation()],
      ]) {
        expect(
          () => OsmRoadIndex({'elements': elements}),
          throwsFormatException,
        );
      }
    }
    expect(
      () => OsmRoadIndex({
        'elements': [
          n(1, 0, 0),
          w(1, [1, 2]),
          {'type': 'relation', 'id': 1, 'members': []},
        ],
      }),
      returnsNormally,
    );
  });

  test(
    'malformed source identities, references, tags and coordinates fail',
    () {
      final invalid = <Map<String, Object?>>[
        {'type': 'area', 'id': 1},
        {'type': 'node', 'id': 0, 'lat': 43, 'lon': 76},
        {'type': 'node', 'id': 1.0, 'lat': 43, 'lon': 76},
        {'type': 'node', 'id': 1, 'lat': double.nan, 'lon': 76},
        {'type': 'node', 'id': 1, 'lat': 43, 'lon': double.infinity},
        {
          'type': 'node',
          'id': 1,
          'lat': 43,
          'lon': 76,
          'tags': {'x': 1},
        },
        {
          'type': 'way',
          'id': 1,
          'nodes': [0],
        },
        {
          'type': 'way',
          'id': 1,
          'nodes': [1.0],
        },
        {
          'type': 'way',
          'id': 1,
          'nodes': [],
          'tags': {1: 'x'},
        },
        {
          'type': 'relation',
          'id': 1,
          'members': [null],
        },
        {
          'type': 'relation',
          'id': 1,
          'members': [
            {'type': 'area', 'ref': 1, 'role': ''},
          ],
        },
        {
          'type': 'relation',
          'id': 1,
          'members': [
            {'type': 'node', 'ref': -1, 'role': ''},
          ],
        },
        {
          'type': 'relation',
          'id': 1,
          'members': [
            {'type': 'node', 'ref': 1, 'role': 1},
          ],
        },
      ];
      for (final element in invalid) {
        expect(
          () => OsmRoadIndex({
            'elements': [element],
          }),
          throwsFormatException,
          reason: '$element',
        );
      }
      expect(
        () => OsmRoadIndex({
          'elements': [
            w(10, [1, 999]),
          ],
        }),
        returnsNormally,
      );
    },
  );

  test('extra and wrongly typed restriction members never compile', () {
    for (final extra in [
      {'type': 'way', 'ref': 30, 'role': 'via'},
      {'type': 'node', 'ref': 3, 'role': 'from'},
      {'type': 'node', 'ref': 4, 'role': 'to'},
      {'type': 'way', 'ref': 30, 'role': 'unexpected'},
    ]) {
      final r = relation();
      (r['members'] as List).add(extra);
      final index = OsmRoadIndex({
        'elements': [...fixture(), r],
      });
      final result = index.preview(start, 90, 1000);
      expect(index.turns, isEmpty, reason: '$extra');
      expect(index.blockedWays, contains(10), reason: '$extra');
      expect(result.hasUnsupportedRules, isTrue, reason: '$extra');
      expect(result.hasIncompleteRuleContext, isTrue, reason: '$extra');
    }
  });

  test('restriction modes and unsupported relations remain conservative', () {
    OsmRoadIndex index(
      Map<String, String> tags, {
      List<Map<String, Object>>? members,
    }) {
      final r = relation();
      r['tags'] = tags;
      if (members != null) r['members'] = members;
      return OsmRoadIndex({
        'elements': [...fixture(), r],
      });
    }

    final normal = index({
      'type': 'restriction:vehicle',
      'restriction:vehicle': 'no_left_turn',
    });
    expect(normal.turns.length, 1);
    expect(normal.blockedWays, isEmpty);
    expect(
      index({
        'type': 'restriction:bicycle',
        'restriction': 'no_left_turn',
      }).turns,
      isEmpty,
    );
    expect(
      index({
        'type': 'restriction',
        'restriction:bicycle': 'no_left_turn',
      }).blockedWays,
      isEmpty,
    );
    expect(
      index({
        'type': 'restriction',
        'restriction': 'no_left_turn',
        'restriction:vehicle': 'no_made_up',
      }).blockedWays,
      contains(10),
    );
    expect(
      index({
        'type': 'restriction',
        'restriction': 'no_left_turn',
        'restriction:vehicle:conditional': 'no_left_turn @ (Mo-Fr)',
      }).blockedWays,
      contains(10),
    );
    expect(
      index({
        'type': 'restriction',
        'restriction': 'no_left_turn',
        'except': 'vehicle',
      }).turns,
      isEmpty,
    );
    expect(
      index(
        {'type': 'restriction', 'restriction': 'no_left_turn'},
        members: [
          {'type': 'way', 'ref': 10, 'role': 'from'},
          {'type': 'way', 'ref': 20, 'role': 'to'},
          {'type': 'way', 'ref': 30, 'role': 'via'},
        ],
      ).blockedWays,
      contains(10),
    );
    expect(
      index(
        {'type': 'restriction', 'restriction': 'only_left_turn'},
        members: [
          {'type': 'way', 'ref': 10, 'role': 'from'},
          {'type': 'way', 'ref': 999, 'role': 'to'},
          {'type': 'node', 'ref': 2, 'role': 'via'},
        ],
      ).blockedWays,
      contains(10),
    );
    expect(
      () => index({
        'type': 'restriction',
        'restriction': 'no_left_turn',
      }, members: []),
      throwsFormatException,
    );
  });
  test(
    'geographic radius, partial-edge shortest approach and incoming orientation',
    () {
      final index = OsmRoadIndex({'elements': fixture()});
      expect(index.nearby(start, 90, 50), isEmpty);
      final result = index
          .nearby(const GeoPoint(lat: 43, lon: 76.0005), 90, 250)
          .single;
      expect(result.distanceM, closeTo(40.66, 1));
      expect(result.approach.length, 2);
      expect(result.approach.first.lon, closeTo(76.0005, .000001));
      expect(
        result.angles.map((a) => a.abs()).toList()..sort(),
        orderedEquals([0, 90, 90, 180].map((e) => closeTo(e, .01))),
      );
      expect(result.signs, isEmpty);
    },
  );
  test(
    'oneway respects GPS direction, unknown direction does not require manual input',
    () {
      final items = fixture();
      items[5] = w(10, [1, 2, 3], tags: {'oneway': 'yes'});
      final index = OsmRoadIndex({'elements': items});
      expect(index.nearby(start, 270, 250).single.approach, isEmpty);
      expect(index.nearby(start, null, 250).single.approach, isNotEmpty);
    },
  );
  test(
    'car direction precedence controls reachability and lane approaches',
    () {
      for (final (tags, east, west, oneWay) in [
        ({'oneway:motorcar': 'yes'}, true, false, true),
        ({'oneway': 'yes', 'oneway:motorcar': 'no'}, true, true, false),
        (
          {'oneway': 'yes', 'oneway:motor_vehicle': 'reverse'},
          false,
          true,
          true,
        ),
        (
          {'oneway:motor_vehicle': 'yes', 'oneway:motorcar': '-1'},
          false,
          true,
          true,
        ),
        ({'highway': 'motorway'}, true, false, true),
        ({'junction': 'roundabout'}, true, false, true),
        ({'junction': 'circular'}, true, false, true),
        ({'junction': 'circular', 'oneway': 'no'}, true, true, false),
      ]) {
        final items = fixture();
        items[5] = w(10, [1, 2, 3], tags: tags);
        final index = OsmRoadIndex({'elements': items});
        for (final (origin, heading, expected, incomingForward) in [
          (const GeoPoint(lat: 43, lon: 76.0005), 90.0, east, true),
          (const GeoPoint(lat: 43, lon: 76.0015), 270.0, west, false),
        ]) {
          final junction = index.nearby(origin, heading, 250).single;
          expect(
            junction.approach.isNotEmpty,
            expected,
            reason: '$tags / $heading',
          );
          final side = junction.laneApproaches.singleWhere(
            (a) => a.wayId == 10 && a.forward == incomingForward,
          );
          expect(side.incoming, expected, reason: '$tags / $heading');
          expect(side.oneWay, oneWay, reason: '$tags / $heading');
        }
      }
    },
  );
  test('unsupported directional or conditional car rules exclude the way', () {
    for (final tags in [
      {'motorcar:backward': 'no'},
      {'motor_vehicle:forward': 'yes'},
      {'oneway:conditional': 'yes @ (Mo-Fr)'},
      {'oneway:motorcar:conditional': 'no @ (Mo-Fr)'},
      {'oneway:vehicle': 'yes'},
      {'oneway:motorcar': 'alternating'},
    ]) {
      final items = fixture();
      items[5] = w(10, [1, 2, 3], tags: tags);
      final index = OsmRoadIndex({'elements': items});
      expect(index.nearby(start, null, 250), isEmpty, reason: '$tags');
    }
  });
  test(
    'known incoming turn restriction changes reachability of next intersection',
    () {
      final items = fixture()
        ..addAll([
          n(6, 5, 10),
          n(7, 15, 10),
          w(40, [6, 4, 7]),
          relation(),
        ]);
      final index = OsmRoadIndex({'elements': items});
      final later = index.nearby(start, 90, 250).firstWhere((j) => j.id == '4');
      expect(later.approach, isEmpty);
    },
  );
  test('same-way no_u_turn allows straight travel in both directions', () {
    final index = OsmRoadIndex({
      'elements': [
        n(1, 0, 0),
        n(2, 10, 0),
        n(3, 20, 0),
        n(4, 0, 10),
        n(5, 0, -10),
        n(6, 10, 10),
        n(7, 20, 10),
        n(8, 20, -10),
        w(10, [1, 2, 3]),
        w(20, [4, 1, 5]),
        w(30, [2, 6]),
        w(40, [7, 3, 8]),
        {
          'type': 'relation',
          'id': 99,
          'tags': {'type': 'restriction', 'restriction': 'no_u_turn'},
          'members': [
            {'type': 'way', 'ref': 10, 'role': 'from'},
            {'type': 'way', 'ref': 10, 'role': 'to'},
            {'type': 'node', 'ref': 2, 'role': 'via'},
          ],
        },
      ],
    });
    for (final (origin, heading, forward, backward) in [
      (const GeoPoint(lat: 43, lon: 76.0005), 90.0, '3', '1'),
      (const GeoPoint(lat: 43, lon: 76.0015), 270.0, '1', '3'),
    ]) {
      final junctions = index.nearby(origin, heading, 250);
      expect(junctions.firstWhere((j) => j.id == forward).approach, isNotEmpty);
      expect(junctions.firstWhere((j) => j.id == backward).approach, isEmpty);
    }
  });
  test('nearby grade-separated crossing and a bend are not intersections', () {
    final index = OsmRoadIndex({
      'elements': [
        n(1, 0, 0),
        n(2, 10, 0),
        n(3, 10, 10),
        n(4, 5, -5),
        n(5, 5, 5),
        w(10, [1, 2, 3]),
        w(20, [4, 5]),
      ],
    });
    expect(index.nearby(start, null, 250), isEmpty);
  });
  test('private connecting roads do not create a public intersection', () {
    final items = fixture();
    items[6] = w(20, [2, 4], tags: {'access': 'private'});
    items.removeAt(7);
    expect(OsmRoadIndex({'elements': items}).nearby(start, null, 250), isEmpty);
  });
  test('locked barrier prevents an approach beyond it', () {
    final items = fixture()
      ..add(
        n(
          8,
          5,
          0,
          tags: {'barrier': 'gate', 'locked': 'yes', 'motorcar': 'yes'},
        ),
      );
    items[5] = w(10, [1, 8, 2, 3]);
    expect(
      OsmRoadIndex({'elements': items}).nearby(start, 90, 250).single.approach,
      isEmpty,
    );
  });
  test('barrier and lock states conservatively govern traversal', () {
    for (final (tags, allowed) in [
      ({'barrier': 'bollard', 'motorcar': 'yes'}, false),
      (
        {'barrier': 'bollard', 'bollard': 'removable', 'motorcar': 'yes'},
        false,
      ),
      ({'barrier': 'block', 'access': 'yes'}, false),
      ({'barrier': 'entrance', 'motorcar': 'yes'}, false),
      ({'barrier': 'kerb', 'motorcar': 'yes'}, false),
      ({'barrier': 'unknown', 'motorcar': 'yes'}, false),
      ({'barrier': 'no'}, true),
      ({'barrier': 'gate'}, false),
      ({'barrier': 'gate', 'access': 'yes'}, true),
      ({'barrier': 'lift_gate', 'vehicle': 'permissive'}, true),
      ({'barrier': 'swing_gate', 'motor_vehicle': 'designated'}, true),
      ({'barrier': 'toll_booth', 'motorcar': 'yes'}, true),
      ({'barrier': 'gate', 'motorcar': 'yes', 'locked': 'no'}, true),
      ({'barrier': 'gate', 'motorcar': 'yes', 'locked': '0'}, true),
      ({'barrier': 'gate', 'motorcar': 'yes', 'locked': 'false'}, true),
      ({'barrier': 'gate', 'motorcar': 'yes', 'locked': 'unknown'}, false),
      ({'barrier': 'gate', 'motorcar': 'yes', 'locked': '1'}, false),
      ({'locked': 'yes'}, false),
    ]) {
      final items = fixture()..add(n(8, 5, 0, tags: tags));
      items[5] = w(10, [1, 8, 2, 3]);
      final approach = OsmRoadIndex({
        'elements': items,
      }).nearby(start, 90, 250).single.approach;
      expect(approach.isNotEmpty, allowed, reason: '$tags');
    }
  });
  test('node car access uses the most specific rule before traversal', () {
    for (final (tags, allowed) in [
      ({'access': 'no'}, false),
      ({'vehicle': 'private'}, false),
      ({'access': 'no', 'vehicle': 'yes'}, true),
      ({'vehicle': 'no', 'motor_vehicle': 'permissive'}, true),
      ({'motor_vehicle': 'yes', 'motorcar': 'no'}, false),
      ({'access': 'yes', 'motorcar': 'unknown'}, false),
    ]) {
      final items = fixture()..add(n(8, 5, 0, tags: tags));
      items[5] = w(10, [1, 8, 2, 3]);
      final approach = OsmRoadIndex({
        'elements': items,
      }).nearby(start, 90, 250).single.approach;
      expect(approach.isNotEmpty, allowed, reason: '$tags');
    }
  });
  test('unsupported node conditions block traversal conservatively', () {
    for (final (tags, allowed) in [
      ({'access:conditional': 'no @ (Mo-Fr)'}, false),
      ({'motorcar': 'yes', 'motorcar:conditional': 'no @ (Mo-Fr)'}, false),
      ({'vehicle:forward': 'yes'}, false),
      ({'opening_hours': 'Mo-Fr 08:00-18:00'}, false),
      ({'opening_hours': 'unknown'}, false),
      ({'opening_hours': '24/7'}, true),
    ]) {
      final items = fixture()..add(n(8, 5, 0, tags: tags));
      items[5] = w(10, [1, 8, 2, 3]);
      final approach = OsmRoadIndex({
        'elements': items,
      }).nearby(start, 90, 250).single.approach;
      expect(approach.isNotEmpty, allowed, reason: '$tags');
    }
  });
  test(
    'connected small junction nodes group without merging unrelated crossings',
    () {
      final items = fixture()
        ..addAll([
          n(6, 11, 0),
          n(7, 11, -10),
          w(40, [6, 7]),
        ]);
      items[5] = w(10, [1, 2, 6, 3]);
      expect(
        OsmRoadIndex({'elements': items}).nearby(start, null, 250),
        hasLength(1),
      );
    },
  );
  test('radius boundaries and incomplete response are explicit failures', () {
    final index = OsmRoadIndex({'elements': fixture()});
    for (final radius in [49.0, 1001.0, 276.0]) {
      expect(() => index.nearby(start, null, radius), throwsFormatException);
    }
    expect(
      () => OsmRoadIndex({'elements': fixture(), 'remark': 'timeout'}),
      throwsFormatException,
    );
  });
  test(
    'malformed restriction with known via node never silently allows crossing',
    () {
      final items = fixture()
        ..addAll([
          n(6, 5, 10),
          n(7, 15, 10),
          w(40, [6, 4, 7]),
        ]);
      final malformed = relation();
      (malformed['members'] as List).removeWhere((m) => m['role'] == 'from');
      items.add(malformed);
      final itemsFound = OsmRoadIndex({
        'elements': items,
      }).nearby(start, 90, 250);
      expect(itemsFound.firstWhere((j) => j.id == '4').approach, isEmpty);
    },
  );
}
