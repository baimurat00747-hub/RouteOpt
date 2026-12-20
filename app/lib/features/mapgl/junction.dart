import 'map_contract.dart';
import 'lane_guidance.dart';

enum JunctionApproachStatus {
  reachable,
  unreachable,
  insufficientRuleContext,
  snapUnavailable,
  unknown,
}

extension on JunctionApproachStatus {
  String get wireName => switch (this) {
    JunctionApproachStatus.insufficientRuleContext =>
      'insufficient_rule_context',
    JunctionApproachStatus.snapUnavailable => 'snap_unavailable',
    _ => name,
  };
}

class Junction {
  const Junction({
    required this.id,
    required this.location,
    required this.names,
    required this.distanceM,
    required this.approach,
    required this.angles,
    required this.signs,
    this.laneApproaches = const [],
    this.laneGuidance,
    this.approachStatus = JunctionApproachStatus.unknown,
    this.ruleWarnings = const [],
    this.sourceFetchedAt,
    this.sourceTimestamp,
  });
  final String id;
  final GeoPoint location;
  final String names;
  final double? distanceM;
  final List<GeoPoint> approach;
  final List<double> angles;
  final List<String> signs;
  final List<LaneApproach> laneApproaches;
  final List<LaneGuidance>? laneGuidance;
  final JunctionApproachStatus approachStatus;
  final List<String> ruleWarnings;
  final DateTime? sourceFetchedAt;
  final DateTime? sourceTimestamp;

  Junction withLaneDetails() => laneGuidance != null
      ? this
      : Junction(
          id: id,
          location: location,
          names: names,
          distanceM: distanceM,
          approach: approach,
          angles: angles,
          signs: signs,
          laneApproaches: laneApproaches,
          laneGuidance: laneApproaches.map((a) => a.parse()).toList(),
          approachStatus: approachStatus,
          ruleWarnings: ruleWarnings,
          sourceFetchedAt: sourceFetchedAt,
          sourceTimestamp: sourceTimestamp,
        );

  Map<String, Object?> lanesToJson() {
    final details = withLaneDetails();
    return {
      'schema_version': 1,
      'junction_id': id,
      'approach_status': approachStatus.wireName,
      'rule_warnings': ruleWarnings,
      'source_limitation': 'bounded_osm_coverage_unknown',
      'location': location.toJson(),
      'source': 'OpenStreetMap',
      'source_fetched_at_utc': sourceFetchedAt?.toUtc().toIso8601String(),
      'source_timestamp_utc': sourceTimestamp?.toUtc().toIso8601String(),
      'license': 'ODbL-1.0',
      'attribution': '© OpenStreetMap contributors',
      'verified_legal_permissions': false,
      'lane_order': 'left_to_right_in_travel_direction',
      'approaches': [
        for (var i = 0; i < laneApproaches.length; i++)
          laneApproaches[i].toJson(details.laneGuidance![i]),
      ],
    };
  }
}
