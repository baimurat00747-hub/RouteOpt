import 'dart:math' as math;
import 'dart:convert';

import 'junction.dart';
import 'lane_guidance.dart';
import 'map_contract.dart';


class _RoadEdge {
  _RoadEdge(
    this.id,
    this.from,
    this.to,
    this.way,
    this.length,
    this.heading,
    this.forward,
  );
  final int id, from, to, way;
  final double length, heading;
  final bool forward;
}

class _Turn {
  _Turn(this.from, this.to, this.via, this.kind);
  final int from, to, via;
  final String kind;
  bool get only => kind.startsWith('only_');
}

class _Heap {
  final values = <(double, int)>[];
  void add((double, int) entry) {
    values.add(entry);
    var i = values.length - 1;
    while (i > 0) {
      final p = (i - 1) ~/ 2;
      if (values[p].$1 <= entry.$1) break;
      values[i] = values[p];
      i = p;
    }
    values[i] = entry;
  }

  (double, int) pop() {
    final first = values.first, last = values.removeLast();
    if (values.isEmpty) return first;
    var i = 0;
    while (i * 2 + 1 < values.length) {
      var c = i * 2 + 1;
      if (c + 1 < values.length && values[c + 1].$1 < values[c].$1) c++;
      if (last.$1 <= values[c].$1) break;
      values[i] = values[c];
      i = c;
    }
    values[i] = last;
    return first;
  }
}

double _angle(double a, double b) => (b - a + 180) % 360 - 180;
(double, GeoPoint, double) _snap(GeoPoint p, GeoPoint a, GeoPoint b) {
  final scale = math.cos(p.lat * math.pi / 180);
  final dx = (b.lon - a.lon) * scale, dy = b.lat - a.lat;
  final f =
      (((p.lon - a.lon) * scale * dx + (p.lat - a.lat) * dy) /
              (dx * dx + dy * dy))
          .clamp(0.0, 1.0);
  final q = GeoPoint(lat: a.lat + f * dy, lon: a.lon + f * (b.lon - a.lon));
  return (f, q, p.distanceTo(q));
}

enum PreviewSnapStatus { snapped, offNetwork, headingMismatch }

class PreviewResult {
  const PreviewResult({
    required this.snapStatus,
    required this.junctions,
    required this.ruleWarnings,
    required this.sourceFetchedAt,
    required this.sourceTimestamp,
  });
  final PreviewSnapStatus snapStatus;
  final List<Junction> junctions;


  final List<String> ruleWarnings;
  final DateTime sourceFetchedAt;
  final DateTime? sourceTimestamp;
  String get ruleProfile => 'osm_motorcar_preview_v1';
  String get sourceLimitation => 'bounded_osm_coverage_unknown';
  bool get hasIncompleteRuleContext => ruleWarnings.any(
    (w) => w.startsWith('incomplete_') || w == 'ambiguous_only_restriction',
  );
  bool get hasUnsupportedRules => ruleWarnings.any(
    (w) => w.startsWith('unsupported_') || w == 'ambiguous_only_restriction',
  );
}

class OsmRoadIndex {
  final DateTime sourceFetchedAt;
  final DateTime? sourceTimestamp;
  OsmRoadIndex(Object? data, {DateTime? sourceFetchedAt, this.sourceTimestamp})
    : sourceFetchedAt = (sourceFetchedAt ?? DateTime.now()).toUtc() {
    if (data is! Map ||
        data['elements'] is! List ||
        data.containsKey('remark')) {
      throw const FormatException('Incomplete road data');
    }
    final elements = data['elements'] as List;
    if (elements.length > 100000) {
      throw const FormatException('Road data too large');
    }


    final identities = <String, Set<int>>{
      'node': {},
      'way': {},
      'relation': {},
    };
    for (final e in elements) {
      if (e is! Map || !identities.containsKey(e['type'])) {
        throw const FormatException('Invalid element');
      }
      final id = e['id'];
      if (id is! int || id <= 0) {
        throw const FormatException('Invalid element');
      }
      if (!identities[e['type']]!.add(id)) {
        throw const FormatException('Duplicate element');
      }
      if (e.containsKey('tags') &&
          (e['tags'] is! Map ||
              (e['tags'] as Map).entries.any(
                (entry) => entry.key is! String || entry.value is! String,
              ))) {
        throw const FormatException('Invalid tags');
      }
      if (e['type'] == 'node') {
        final point = GeoPoint.parse(e);
        if (point == null) throw const FormatException('Invalid node');
        nodes[id] = point;
        nodeTags[id] = e['tags'] is Map ? e['tags'] : {};
        final tags = nodeTags[id]!;
        if (tags.keys.any((key) {
              final parts = key.toString().split(':');
              return parts.length > 1 &&
                  const {
                    'access',
                    'motorcar',
                    'motor_vehicle',
                    'vehicle',
                    'turn',
                    'oneway',
                  }.contains(parts.first);
            }) ||
            (tags.containsKey('opening_hours') &&
                tags['opening_hours'] != '24/7') ||
            (tags.containsKey('locked') &&
                !const {'no', '0', 'false'}.contains(tags['locked']))) {
          _ruleWarnings.add('unsupported_node_rules');
        }
      } else if (e['type'] == 'way') {
        if (e['nodes'] is! List ||
            (e['nodes'] as List).any((n) => n is! int || n <= 0)) {
          throw const FormatException('Invalid way');
        }
        ways[id] = e;
      } else if (e['members'] is! List ||
          (e['members'] as List).any(
            (m) =>
                m is! Map ||
                !identities.containsKey(m['type']) ||
                m['ref'] is! int ||
                m['ref'] <= 0 ||
                m['role'] is! String,
          )) {
        throw const FormatException('Invalid relation members');
      }
    }
    for (final entry in ways.entries) {
      final way = entry.value, tags = way['tags'];
      if (tags is! Map || !_driveable(tags)) continue;
      final refs = (way['nodes'] as List).cast<int>();
      if (refs.any((n) => !nodes.containsKey(n))) {
        _ruleWarnings.add('incomplete_way_references');
        continue;
      }
      final direction = _carDirection(tags);
      if (direction == null) {
        _ruleWarnings.add('unsupported_way_rules');
        continue;
      }
      for (var i = 1; i < refs.length; i++) {
        final a = refs[i - 1], b = refs[i];
        if (a == b || nodes[a]!.distanceTo(nodes[b]!) < .01) continue;
        neighbors.putIfAbsent(a, () => {}).add(b);
        neighbors.putIfAbsent(b, () => {}).add(a);
        if (direction >= 0) _edge(a, b, entry.key, true);
        if (direction <= 0) _edge(b, a, entry.key, false);
      }
    }
    for (final e in elements.whereType<Map>().where(
      (e) => e['type'] == 'relation',
    )) {
      final tags = e['tags'];
      if (tags is! Map || tags['type'] is! String) continue;
      final type = tags['type'] as String;
      if (type != 'restriction' && !type.startsWith('restriction:')) continue;
      if (type.startsWith('restriction:') &&
          !const {
            'motorcar',
            'motor_vehicle',
            'vehicle',
          }.contains(type.substring(12))) {
        continue;
      }
      final except = (tags['except'] ?? '')
          .toString()
          .split(';')
          .map((s) => s.trim());
      if (except.any(const {'motorcar', 'motor_vehicle', 'vehicle'}.contains)) {
        continue;
      }
      final members = e['members'];
      if (members is! List) {
        throw const FormatException('Unlocalized road restriction');
      }
      final from = members
          .whereType<Map>()
          .where((m) => m['role'] == 'from' && m['type'] == 'way')
          .toList();
      final to = members
          .whereType<Map>()
          .where((m) => m['role'] == 'to' && m['type'] == 'way')
          .toList();
      final via = members
          .whereType<Map>()
          .where((m) => m['role'] == 'via' && m['type'] == 'node')
          .toList();


      final validMembers =
          members.length == 3 &&
          from.length == 1 &&
          to.length == 1 &&
          via.length == 1;
      final rule =
          tags['restriction:motorcar'] ??
          tags['restriction:motor_vehicle'] ??
          tags['restriction:vehicle'] ??
          tags['restriction'];
      const noncar = {
        'bus',
        'bicycle',
        'foot',
        'hgv',
        'taxi',
        'psv',
        'motorcycle',
        'moped',
        'agricultural',
        'emergency',
        'hazmat',
      };
      final qualified = tags.keys
          .map((k) => k.toString())
          .where((k) => k.startsWith('restriction:'))
          .toList();
      if (type == 'restriction' &&
          rule == null &&
          qualified.isNotEmpty &&
          qualified.every((k) => noncar.contains(k.split(':')[1]))) {
        continue;
      }
      if (!validMembers ||
          rule is! String ||
          from.single['ref'] is! int ||
          to.single['ref'] is! int ||
          via.single['ref'] is! int ||
          !nodes.containsKey(via.single['ref']) ||
          !ways.containsKey(to.single['ref']) ||
          tags.keys.any(
            (k) =>
                k.toString().contains(':conditional') ||
                const {'day_on', 'day_off', 'hour_on', 'hour_off'}.contains(k),
          ) ||
          !const {
            'no_left_turn',
            'no_right_turn',
            'no_straight_on',
            'no_u_turn',
            'only_left_turn',
            'only_right_turn',
            'only_straight_on',
            'only_u_turn',
          }.contains(rule)) {
        if (!validMembers ||
            (via.length == 1 && !nodes.containsKey(via.single['ref'])) ||
            (to.length == 1 && !ways.containsKey(to.single['ref']))) {
          _ruleWarnings.add('incomplete_restriction_context');
        }
        if (!validMembers ||
            rule is! String ||
            !const {
              'no_left_turn',
              'no_right_turn',
              'no_straight_on',
              'no_u_turn',
              'only_left_turn',
              'only_right_turn',
              'only_straight_on',
              'only_u_turn',
            }.contains(rule) ||
            tags.keys.any(
              (k) =>
                  k.toString().contains(':conditional') ||
                  const {
                    'day_on',
                    'day_off',
                    'hour_on',
                    'hour_off',
                  }.contains(k),
            ) ||
            members.any((m) => m['role'] == 'via' && m['type'] == 'way')) {
          _ruleWarnings.add('unsupported_restriction_rules');
        }
        for (final f in from) {
          if (f['ref'] is int) blockedWays.add(f['ref']);
        }

        for (final member in members.where(
          (m) => m['role'] == 'from' && m['type'] == 'node',
        )) {
          blockedNodes.add(member['ref']);
        }
        if (!from.any((f) => f['ref'] is int)) {
          for (final v in via) {
            if (v['ref'] is int) blockedNodes.add(v['ref']);
          }
          if (!via.any((v) => v['ref'] is int)) {
            throw const FormatException('Unlocalized road restriction');
          }
        }
        continue;
      }
      if (rule.startsWith('only_')) {
        final incoming = edges
            .where(
              (edge) =>
                  edge.way == from.single['ref'] &&
                  edge.to == via.single['ref'],
            )
            .toList();
        final outgoingTargets = edges
            .where(
              (edge) =>
                  edge.way == to.single['ref'] &&
                  edge.from == via.single['ref'],
            )
            .toList();
        if (incoming.length != 1 ||
            outgoingTargets
                    .where(
                      (edge) => rule.endsWith('u_turn')
                          ? edge.to == incoming.single.from
                          : edge.to != incoming.single.from,
                    )
                    .length !=
                1) {
          _ruleWarnings.add('ambiguous_only_restriction');
          blockedWays.add(from.single['ref']);
          continue;
        }
      }
      turns.add(
        _Turn(from.single['ref'], to.single['ref'], via.single['ref'], rule),
      );
    }
  }
  final nodes = <int, GeoPoint>{}, ways = <int, Map>{};
  final nodeTags = <int, Map>{};
  final neighbors = <int, Set<int>>{}, outgoing = <int, List<int>>{};
  final edges = <_RoadEdge>[], turns = <_Turn>[];
  final blockedWays = <int>{};
  final blockedNodes = <int>{};
  final _ruleWarnings = <String>{};
  static bool _driveable(Map tags) {
    if (!const {
      'motorway',
      'motorway_link',
      'trunk',
      'trunk_link',
      'primary',
      'primary_link',
      'secondary',
      'secondary_link',
      'tertiary',
      'tertiary_link',
      'unclassified',
      'residential',
      'living_street',
      'road',
    }.contains(tags['highway'])) {
      return false;
    }
    for (final key in ['motorcar', 'motor_vehicle', 'vehicle', 'access']) {
      if (tags[key] != null) {
        if (!const {'yes', 'permissive', 'designated'}.contains(tags[key])) {
          return false;
        }
        break;
      }
    }
    return true;
  }





  static int? _carDirection(Map tags) {
    for (final key in tags.keys) {
      final parts = key.toString().split(':');
      if (parts.length < 2) continue;
      if (const {
        'access',
        'motorcar',
        'motor_vehicle',
        'vehicle',
      }.contains(parts.first)) {
        return null;
      }
      if (parts.first == 'oneway' &&
          const {
            'conditional',
            'motorcar',
            'motor_vehicle',
            'vehicle',
          }.contains(parts[1]) &&
          key != 'oneway:motorcar' &&
          key != 'oneway:motor_vehicle') {
        return null;
      }
    }
    final value =
        tags['oneway:motorcar'] ??
        tags['oneway:motor_vehicle'] ??
        tags['oneway'] ??
        (tags['highway'] == 'motorway' ||
                const {'roundabout', 'circular'}.contains(tags['junction'])
            ? 'yes'
            : 'no');
    if (const {'yes', '1', 'true'}.contains(value)) return 1;
    if (const {'-1', 'reverse'}.contains(value)) return -1;
    if (const {'no', '0', 'false'}.contains(value)) return 0;
    return null;
  }

  void _edge(int a, int b, int way, bool forward) {
    final id = edges.length;
    edges.add(
      _RoadEdge(
        id,
        a,
        b,
        way,
        nodes[a]!.distanceTo(nodes[b]!),
        nodes[a]!.bearingTo(nodes[b]!),
        forward,
      ),
    );
    outgoing.putIfAbsent(a, () => []).add(id);
  }

  bool _blockedNode(int id) {
    if (blockedNodes.contains(id)) return true;
    final tags = nodeTags[id] ?? {};
    const accessKeys = ['motorcar', 'motor_vehicle', 'vehicle', 'access'];
    for (final key in accessKeys) {
      if (tags.containsKey(key)) {
        if (!const {'yes', 'permissive', 'designated'}.contains(tags[key])) {
          return true;
        }
        break;
      }
    }

    for (final key in tags.keys) {
      final parts = key.toString().split(':');
      if (parts.length > 1 &&
          (accessKeys.contains(parts.first) ||
              parts.first == 'turn' ||
              (parts.first == 'oneway' &&
                  const {
                    'conditional',
                    'motorcar',
                    'motor_vehicle',
                    'vehicle',
                  }.contains(parts[1]) &&
                  key != 'oneway:motorcar' &&
                  key != 'oneway:motor_vehicle'))) {
        return true;
      }
    }
    if (tags.containsKey('opening_hours') && tags['opening_hours'] != '24/7') {
      return true;
    }
    if (tags.containsKey('locked') &&
        !const {'no', '0', 'false'}.contains(tags['locked'])) {
      return true;
    }
    final barrier = tags['barrier'];
    if (barrier == null || barrier == 'no') return false;


    if (!const {
      'gate',
      'lift_gate',
      'swing_gate',
      'toll_booth',
    }.contains(barrier)) {
      return true;
    }
    return !accessKeys.any(
      (key) => const {'yes', 'permissive', 'designated'}.contains(tags[key]),
    );
  }

  bool _allowed(_RoadEdge before, _RoadEdge after) {
    if (_blockedNode(before.to) ||
        before.from == after.to ||
        blockedWays.contains(before.way)) {
      return false;
    }
    final rules = turns.where(
      (r) => r.from == before.way && r.via == before.to,
    );


    if (rules.any(
      (r) =>
          !r.only &&
          r.to == after.way &&
          !(r.kind == 'no_u_turn' && r.from == r.to),
    )) {
      return false;
    }
    final only = rules.where((r) => r.only);
    return only.isEmpty || only.any((r) => r.to == after.way);
  }

  List<Junction> nearby(GeoPoint origin, double? heading, double radius) =>
      preview(origin, heading, radius).junctions;

  PreviewResult preview(GeoPoint origin, double? heading, double radius) {
    if (radius < 50 || radius > 1000 || radius % 25 != 0) {
      throw const FormatException('Invalid radius');
    }
    final targets = neighbors.keys
        .where(
          (n) =>
              neighbors[n]!.length >= 3 &&
              nodes[n]!.distanceTo(origin) <= radius,
        )
        .toSet();
    final projections = {
      for (final e in edges) e.id: _snap(origin, nodes[e.from]!, nodes[e.to]!),
    };
    final warnings = _ruleWarnings.toList()..sort();
    PreviewResult emptyResult(
      PreviewSnapStatus status,
      List<Junction> junctions,
    ) => PreviewResult(
      snapStatus: status,
      junctions: junctions,
      ruleWarnings: List.unmodifiable(warnings),
      sourceFetchedAt: sourceFetchedAt,
      sourceTimestamp: sourceTimestamp,
    );
    if (edges.isEmpty) return emptyResult(PreviewSnapStatus.offNetwork, []);
    final closest = edges.reduce(
      (a, b) => projections[a.id]!.$3 <= projections[b.id]!.$3 ? a : b,
    );
    final separation = projections[closest.id]!.$3;
    final aligned = edges.where((e) {
      final p = projections[e.id]!;
      final same =
          (e.from == closest.from && e.to == closest.to) ||
          (e.from == closest.to && e.to == closest.from);
      final tiedIncoming = p.$1 == 1 && (p.$3 - separation).abs() < 1e-6;
      return separation <= 75 &&
          (same || tiedIncoming) &&
          (heading == null || _angle(heading, e.heading).abs() <= 60);
    }).toList();
    if (heading != null && aligned.any((e) => projections[e.id]!.$1 == 1)) {
      aligned.removeWhere((e) => projections[e.id]!.$1 != 1);
    }
    final snapStatus = separation > 75
        ? PreviewSnapStatus.offNetwork
        : aligned.isEmpty
        ? PreviewSnapStatus.headingMismatch
        : PreviewSnapStatus.snapped;
    final queue = _Heap(),
        best = <int, double>{},
        previous = <int, int?>{},
        roots = <int, int>{};
    for (final e in aligned) {
      final cost = e.length * (1 - projections[e.id]!.$1);
      best[e.id] = cost;
      previous[e.id] = null;
      roots[e.id] = e.id;
      queue.add((cost, e.id));
    }
    final arrivals = <int, int>{};
    while (queue.values.isNotEmpty) {
      final (cost, id) = queue.pop();
      if (cost != best[id]) continue;
      final incoming = edges[id];
      if (targets.contains(incoming.to)) {
        arrivals.putIfAbsent(incoming.to, () => id);
      }
      for (final next in outgoing[incoming.to] ?? <int>[]) {
        final edge = edges[next];
        if (!_allowed(incoming, edge)) continue;
        final length = cost + edge.length;
        if (length < (best[next] ?? double.infinity)) {
          best[next] = length;
          previous[next] = id;
          roots[next] = roots[id]!;
          queue.add((length, next));
        }
      }
    }
    final result = <Junction>[];
    final unseen = Set<int>.of(targets.toList()..sort());
    while (unseen.isNotEmpty) {
      final seed = unseen.first, group = <int>{seed}, pending = <int>[seed];
      unseen.remove(seed);
      while (pending.isNotEmpty) {
        final n = pending.removeLast();
        for (final other in neighbors[n]!) {
          if (unseen.contains(other) &&
              nodes[n]!.distanceTo(nodes[other]!) <= 20 &&
              nodes[seed]!.distanceTo(nodes[other]!) <= 30) {
            unseen.remove(other);
            group.add(other);
            pending.add(other);
          }
        }
      }
      final reached = group.where(arrivals.containsKey).toList()
        ..sort((a, b) => best[arrivals[a]]!.compareTo(best[arrivals[b]]!));
      final chosen = reached.isEmpty ? seed : reached.first,
          arrival = arrivals[chosen];
      final geometry = <GeoPoint>[];
      double? approachHeading;
      int? entryEdgeId;
      if (arrival != null) {
        var path = <int>[];
        int? cursor = arrival;
        while (cursor != null) {
          path.add(cursor);
          cursor = previous[cursor];
        }
        path = path.reversed.toList();
        geometry.add(projections[roots[arrival]]!.$2);
        for (final id in path) {
          final p = nodes[edges[id].to]!;
          if (geometry.last.distanceTo(p) > .01) {
            geometry.add(p);
          }
        }
        if (geometry.length == 1) {
          geometry.insert(0, nodes[edges[arrival].from]!);
        }
        final entry = path.firstWhere(
          (id) => group.contains(edges[id].to),
          orElse: () => arrival,
        );
        approachHeading = edges[entry].heading;
        entryEdgeId = entry;
      }
      final names = <String>{}, angles = <double>[];
      for (final n in group) {
        for (final other in neighbors[n]!) {
          if (group.contains(other)) continue;
          final b = nodes[n]!.bearingTo(nodes[other]!);
          final relative = approachHeading == null
              ? b
              : _angle(approachHeading, b);
          if (!angles.any((a) => _angle(a, relative).abs() < 15)) {
            angles.add(relative);
          }
        }
        for (final e in edges.where((e) => e.from == n || e.to == n)) {
          final name = ways[e.way]?['tags']?['name'];
          if (name is String && name.isNotEmpty && name.length <= 200) {
            names.add(name);
          }
        }
      }
      result.add(
        Junction(
          id: (group.toList()..sort()).join('-'),
          location: nodes[chosen]!,
          names: names.isEmpty
              ? 'Перекрёсток'
              : (names.toList()..sort()).join(' / '),
          distanceM: arrival == null ? null : best[arrival],
          approachStatus: arrival != null
              ? JunctionApproachStatus.reachable
              : snapStatus != PreviewSnapStatus.snapped
              ? JunctionApproachStatus.snapUnavailable
              : warnings.isNotEmpty
              ? JunctionApproachStatus.insufficientRuleContext
              : JunctionApproachStatus.unreachable,
          ruleWarnings: List.unmodifiable(warnings),
          approach: geometry,
          angles: angles,
          signs: const [],
          sourceFetchedAt: sourceFetchedAt,
          sourceTimestamp: sourceTimestamp,
          laneApproaches: _laneApproaches(group, entryEdgeId),
        ),
      );
    }
    result.sort((a, b) {
      if (a.distanceM == null && b.distanceM != null) return 1;
      if (b.distanceM == null && a.distanceM != null) return -1;
      return (a.distanceM ?? a.location.distanceTo(origin)).compareTo(
        b.distanceM ?? b.location.distanceTo(origin),
      );
    });

    return PreviewResult(
      snapStatus: snapStatus,
      junctions: [
        for (final (i, j) in result.indexed) i < 3 ? j.withLaneDetails() : j,
      ],
      ruleWarnings: List.unmodifiable(warnings),
      sourceFetchedAt: sourceFetchedAt,
      sourceTimestamp: sourceTimestamp,
    );
  }

  List<LaneApproach> _laneApproaches(Set<int> group, int? arrival) {
    final boundary = <String, _RoadEdge>{};
    for (final e in edges) {
      if (group.contains(e.from) == group.contains(e.to)) continue;
      final inside = group.contains(e.to) ? e.to : e.from;
      final outside = group.contains(e.to) ? e.from : e.to;
      final key = '${e.way}:$outside:$inside';

      if (!boundary.containsKey(key) || group.contains(e.to)) boundary[key] = e;
    }
    final result = <LaneApproach>[];
    for (final entry in boundary.entries) {
      final e = entry.value, incoming = group.contains(e.to);
      final inside = incoming ? e.to : e.from,
          outside = incoming ? e.from : e.to;
      final way = ways[e.way]!, refs = (way['nodes'] as List).cast<int>();
      final tags = way['tags'] as Map;
      final forward = incoming ? e.forward : !e.forward;
      final oneWay = _carDirection(tags) != 0;
      result.add(
        LaneApproach(
          id: entry.key,
          wayId: e.way,
          name: tags['name'] is String ? tags['name'] : 'Дорога без названия',
          bearing: nodes[inside]!.bearingTo(nodes[outside]!),
          forward: forward,
          oneWay: oneWay,
          incoming: incoming,
          terminal:
              refs.toSet().length == refs.length &&
              group.contains(forward ? refs.last : refs.first),
          current: e.id == arrival,
          tags: {
            for (final t in tags.entries)
              if (t.key is String &&
                  t.value is String &&
                  (t.key.toString().contains('lanes') ||
                      t.key.toString().startsWith('turn') ||
                      t.key == 'oneway' ||
                      t.key == 'junction'))
                t.key: t.value,
          },
        ),
      );
    }
    result.sort(
      (a, b) => a.current == b.current
          ? a.bearing.compareTo(b.bearing)
          : a.current
          ? -1
          : 1,
    );
    return result;
  }
}

OsmRoadIndex buildOsmIndex(List<int> bytes) =>
    OsmRoadIndex(jsonDecode(utf8.decode(bytes)));
List<Junction> findOsmJunctions(
  (OsmRoadIndex, GeoPoint, double?, double) request,
) => request.$1.nearby(request.$2, request.$3, request.$4);

PreviewResult findOsmJunctionPreview(
  (OsmRoadIndex, GeoPoint, double?, double) request,
) => request.$1.preview(request.$2, request.$3, request.$4);
