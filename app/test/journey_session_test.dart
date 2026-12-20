import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/journey_session.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/route_plan.dart';

void main() {
  const origin = GeoPoint(lat: 43.25, lon: 76.95);
  const far = GeoPoint(lat: 43.26, lon: 76.95);
  final now = DateTime.utc(2026, 11, 5);
  final points = [origin, far];
  RoutePlan plan() => RoutePlan.fromProvider(
    CarRoute(points, 100, 30),
    origin: origin,
    destination: far,
    receivedAt: now,
  );

  test('request identity and immutable preview reject stale responses', () {
    final session = JourneySession();
    final stale = session.request(origin);
    session.clear();
    final current = session.request(origin);
    expect(session.accept(stale, plan(), now), isFalse);
    expect(session.accept(current, plan(), now), isTrue);
    points[0] = far;
    expect(session.snapshot.plan!.route.geometry, [origin, far]);
    points[0] = origin;
    expect(
      () => session.snapshot.plan!.route.geometry.clear(),
      throwsUnsupportedError,
    );
    session.dispose();
    expect(session.accept(current, plan(), now), isFalse);
  });

  test('start requires the current fresh preview near its origin', () {
    final session = JourneySession();
    var generation = session.request(origin);
    session.accept(generation, plan(), now);
    final oldPlan = session.snapshot.plan!;
    expect(session.start(oldPlan, far, now), isFalse);
    expect(session.snapshot.offerReplan, isTrue);
    expect(
      session.start(oldPlan, origin, now.add(const Duration(minutes: 11))),
      isFalse,
    );
    session.clear();
    generation = session.request(origin);
    session.accept(generation, plan(), now);
    expect(session.start(oldPlan, origin, now), isFalse);
    expect(session.start(session.snapshot.plan!, origin, now), isTrue);
  });

  test(
    'GPS request invalidation does not replace the selected trip identity',
    () {
      final session = JourneySession();
      final generation = session.request(origin);
      session.accept(generation, plan(), now);
      final selected = session.snapshot.plan!;
      session.start(selected, origin, now);
      session.invalidateRequest();
      final token = session.beginFinish()!;
      expect(session.finishIsCurrent(token), isTrue);
      session.invalidateRequest();
      expect(session.finishIsCurrent(token), isTrue);
      session.clear();
      expect(session.finishIsCurrent(token), isFalse);
    },
  );

  test(
    'old completion cannot alter a replacement trip or disposed session',
    () {
      final session = JourneySession();
      var generation = session.request(origin);
      session.accept(generation, plan(), now);
      session.start(session.snapshot.plan!, origin, now);
      final token = session.beginFinish()!;
      session.clear();
      generation = session.request(origin);
      session.accept(generation, plan(), now);
      session.start(session.snapshot.plan!, origin, now);
      expect(session.finishIsCurrent(token), isFalse);
      session.finishFailed(token);
      expect(session.snapshot.tripStarted, isTrue);
      session.dispose();
      expect(session.finishIsCurrent(token), isFalse);
    },
  );
}
