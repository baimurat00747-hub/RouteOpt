import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/lane_guidance.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/osm_intersections.dart';
import 'osm_intersections_test.dart' show n, w;

LaneApproach source(
  Map<String, String> tags, {
  bool forward = true,
  bool oneWay = false,
  bool incoming = true,
  bool terminal = true,
}) => LaneApproach(
  id: '1:2:3',
  wayId: 1,
  name: 'Fixture',
  bearing: 270,
  forward: forward,
  oneWay: oneWay,
  incoming: incoming,
  terminal: terminal,
  current: true,
  tags: tags,
);

List<Map<String, Object?>> cross({bool tee = false, bool exit = false}) => [
  n(1, 0, 0),
  n(2, 10, 0),
  n(3, 20, 0),
  n(4, 10, 10),
  n(5, 10, -10),
  w(
    10,
    [1, 2],
    tags: {
      'lanes': '4',
      'lanes:forward': '2',
      'lanes:backward': '2',
      'turn:lanes:forward': 'left|through;right',
    },
  ),
  w(
    11,
    [2, 3],
    tags: {
      'lanes': '4',
      'lanes:forward': '2',
      'lanes:backward': '2',
      'turn:lanes:backward': 'reverse;left|through;right',
    },
  ),
  w(
    20,
    [4, 2],
    tags: {'oneway': 'yes', 'lanes': '2', 'turn:lanes': 'through|right'},
  ),
  if (!tee)
    w(
      30,
      [2, 5],
      tags: exit
          ? {'oneway': 'yes'}
          : {'lanes:backward': '2', 'turn:lanes:backward': 'left|through'},
    ),
];

void main() {
  test('closed ways retain edge direction but cannot bind terminal signs', () {
    final j = OsmRoadIndex({
      'elements': [
        n(1, 0, 0),
        n(2, 5, 0),
        n(3, 5, 5),
        n(4, 0, 5),
        n(5, -5, 0),
        w(
          10,
          [1, 2, 3, 4, 1],
          tags: {
            'junction': 'roundabout',
            'turn:lanes:forward': 'through|right',
          },
        ),
        w(20, [5, 1]),
      ],
    }).nearby(const GeoPoint(lat: 43, lon: 75.9995), 90, 250).single;
    final a = j.laneApproaches.singleWhere((a) => a.wayId == 10 && a.incoming);
    expect(a.forward, isTrue);
    expect(a.terminal, isFalse);
    expect(a.parse().status, LaneStatus.unsupported);
  });
  test(
    'cross exports four driver-oriented approaches and one preview arrival',
    () {
      final junction = OsmRoadIndex({
        'elements': cross(),
      }).nearby(const GeoPoint(lat: 43, lon: 76), 90, 250).single;
      expect(junction.laneApproaches, hasLength(4));
      expect(junction.laneApproaches.where((a) => a.current).single.wayId, 10);
      expect(
        junction.laneGuidance!.every((g) => g.status == LaneStatus.mapped),
        isTrue,
      );
      final east = junction.laneApproaches.indexWhere((a) => a.wayId == 11);
      expect(junction.laneGuidance![east].lanes.first.indications, [
        'reverse',
        'left',
      ]);
      final json = jsonDecode(jsonEncode(junction.lanesToJson())) as Map;
      expect(json['approaches'], hasLength(4));
      expect(json['verified_legal_permissions'], isFalse);
      expect(json['source_fetched_at_utc'], endsWith('Z'));
      expect(json.containsKey('origin'), isFalse);
      expect(json['lane_order'], 'left_to_right_in_travel_direction');
    },
  );
  test('T junction has three approaches and outgoing-only arm is explicit', () {
    final tee = OsmRoadIndex({
      'elements': cross(tee: true),
    }).nearby(const GeoPoint(lat: 43, lon: 76), null, 250).single;
    expect(tee.laneApproaches, hasLength(3));
    final exit = OsmRoadIndex({
      'elements': cross(exit: true),
    }).nearby(const GeoPoint(lat: 43, lon: 76), null, 250).single;
    expect(
      exit.laneGuidance!.where((g) => g.status == LaneStatus.exitOnly),
      hasLength(1),
    );
  });
  test('nearest three parsed, remaining detail is local and deferred', () {
    final index = OsmRoadIndex({
      'elements': [
        n(100, -5, 0),
        n(101, 35, 0),
        for (var i = 1; i <= 5; i++) ...[
          n(i, i * 6, 0),
          n(i + 10, i * 6, 3),
          w(i, [i, i + 10]),
        ],
        w(100, [100, 1, 2, 3, 4, 5, 101]),
      ],
    });
    final items = index.nearby(const GeoPoint(lat: 43, lon: 75.9995), 90, 500);
    expect(items, hasLength(5));
    expect(items.take(3).every((j) => j.laneGuidance != null), isTrue);
    expect(items.skip(3).every((j) => j.laneGuidance == null), isTrue);
    expect(items[4].withLaneDetails().laneGuidance, hasLength(3));
  });
  test(
    'backward arrays already ordered for driver; never reverse or borrow opposite',
    () {
      final tags = {
        'lanes': '4',
        'turn:lanes:forward': 'through|right',
        'turn:lanes:backward': 'left|through;right',
      };
      final g = source(tags, forward: false).parse();
      expect(g.lanes.map((l) => l.indications), [
        ['left'],
        ['through', 'right'],
      ]);
      expect(
        source({
          'turn:lanes:forward': 'left|right',
        }, forward: false).parse().status,
        LaneStatus.missing,
      );
      expect(
        source({
          'lanes': '6',
          'turn:lanes': 'left|through|right',
        }).parse().lanes,
        isEmpty,
      );
    },
  );
  test('reverse one-way uses unqualified values in driver order', () {
    final g = source(
      {'oneway': '-1', 'lanes': '2', 'turn:lanes': 'left|through'},
      forward: false,
      oneWay: true,
    ).parse();
    expect(g.status, LaneStatus.mapped);
    expect(g.lanes.first.indications, ['left']);
  });
  test('none, empty and unknown tokens never become a straight permission', () {
    final g = source({'turn:lanes:forward': 'none||left;experimental'}).parse();
    expect(g.status, LaneStatus.partial);
    expect(g.lanes[0].indications, isEmpty);
    expect(g.lanes[1].indications, isEmpty);
    expect(g.lanes[2].complete, isFalse);
    expect(g.lanes[2].raw, 'left;experimental');
  });
  test('merge is not a turn; unrestricted access is never inferred', () {
    final g = source({
      'turn:lanes:forward': 'merge_to_left|slight_right|sharp_left',
    }).parse();
    expect(g.lanes.first.indications, ['merge_to_left']);
    expect(g.lanes.every((l) => l.access == null), isTrue);
  });
  test('counts and conflicting scoped tags reject entire panel', () {
    for (final tags in [
      {'lanes:forward': '3', 'turn:lanes:forward': 'left|through'},
      {
        'lanes': '4',
        'lanes:forward': '4',
        'lanes:backward': '2',
        'turn:lanes:forward': 'left|through|through|right',
      },
      {
        'lanes': '4',
        'lanes:forward': '3',
        'turn:lanes:forward': 'left|through|right',
      },
      {'turn:lanes': 'left', 'turn:lanes:forward': 'through'},
    ]) {
      final g = source(
        tags,
        oneWay:
            tags.containsKey('turn:lanes') ||
            !tags.containsKey('lanes:backward'),
      ).parse();
      expect(g.status, LaneStatus.conflicting, reason: '$tags');
      expect(g.lanes, isEmpty);
    }
  });
  test('conditional, shared center and oversized counts are unsupported', () {
    for (final tags in [
      {
        'turn:lanes:forward': 'left',
        'turn:lanes:forward:conditional': 'right @ (08:00-10:00)',
      },
      {'turn:lanes:forward': 'left', 'lanes:both_ways': '1'},
      {'lanes:forward': '9999'},
    ]) {
      expect(source(tags).parse().status, LaneStatus.unsupported);
    }
  });
  test(
    'way continuing past junction does not assign terminal lane signs here',
    () {
      expect(
        source({
          'turn:lanes:forward': 'left|through',
        }, terminal: false).parse().status,
        LaneStatus.unsupported,
      );
    },
  );
  test(
    'known count without arrows draws unknown lanes without inventing directions',
    () {
      final g = source({'lanes:forward': '2', 'lanes': '4'}).parse();
      expect(g.status, LaneStatus.missing);
      expect(g.lanes, hasLength(2));
      expect(g.lanes.every((l) => l.indications.isEmpty), isTrue);
    },
  );
  test(
    'bus and restricted lanes remain visible, explicit car access takes precedence',
    () {
      final g = source({
        'turn:lanes:forward': 'left|through|right',
        'bus:lanes:forward': 'designated||designated',
        'motorcar:lanes:forward': '|no|yes',
      }).parse();
      expect(g.lanes.map((l) => l.access), [
        'public_transport',
        'restricted',
        'explicit_yes',
      ]);
      expect(
        source({
          'turn:lanes:forward': 'left|right',
          'access:lanes:forward': 'yes',
        }).parse().status,
        LaneStatus.conflicting,
      );
    },
  );
}
