import 'map_contract.dart';
import 'route_plan.dart';


class JourneyPlan {
  JourneyPlan(this.route, this.requestedAt, this.generation);
  final RoutePlan route;
  GeoPoint get origin => route.requestedOrigin;
  final DateTime requestedAt;
  final int generation;
}

class JourneySnapshot {
  const JourneySnapshot({
    this.plan,
    this.tripId,
    this.saving = false,
    this.offerReplan = false,
  });
  final JourneyPlan? plan;
  final int? tripId;
  final bool saving;
  final bool offerReplan;
  bool get tripStarted => tripId != null;
}

class FinishToken {
  const FinishToken._(this.plan, this.tripId);
  final JourneyPlan plan;
  final int tripId;
}


class JourneySession {
  JourneySnapshot _snapshot = const JourneySnapshot();
  JourneySnapshot get snapshot => _snapshot;
  int _generation = 0;
  int _nextTripId = 0;
  bool _disposed = false;
  GeoPoint? _requestOrigin;
  GeoPoint? get requestOrigin => _requestOrigin;

  void invalidateRequest() {
    _generation++;
  }

  bool isCurrent(int generation) => !_disposed && generation == _generation;
  void clear() {
    invalidateRequest();
    _requestOrigin = null;
    _snapshot = const JourneySnapshot();
  }

  int request(GeoPoint origin) {
    _requestOrigin = origin;
    return ++_generation;
  }

  bool accept(int generation, RoutePlan plan, DateTime requestedAt) {
    if (!isCurrent(generation)) return false;
    _snapshot = JourneySnapshot(
      plan: JourneyPlan(plan, requestedAt, generation),
    );
    return true;
  }

  bool canStart(JourneyPlan plan, GeoPoint location, DateTime now) {
    if (_disposed ||
        _snapshot.tripStarted ||
        !identical(plan, _snapshot.plan)) {
      return false;
    }
    final age = now.difference(plan.requestedAt);
    if (age.isNegative ||
        age > const Duration(minutes: 10) ||
        plan.origin.distanceTo(location) > 75) {
      _snapshot = JourneySnapshot(plan: plan, offerReplan: true);
      return false;
    }
    return true;
  }

  bool start(JourneyPlan plan, GeoPoint location, DateTime now) =>
      canStart(plan, location, now) && startAccepted(plan, plan.route);

  bool startAccepted(JourneyPlan plan, RoutePlan route) {
    if (_disposed ||
        _snapshot.tripStarted ||
        !identical(plan, _snapshot.plan)) {
      return false;
    }
    _snapshot = JourneySnapshot(
      plan: identical(route, plan.route)
          ? plan
          : JourneyPlan(route, plan.requestedAt, plan.generation),
      tripId: ++_nextTripId,
    );
    return true;
  }

  FinishToken? beginFinish() {
    final state = _snapshot;
    if (_disposed ||
        state.saving ||
        state.plan == null ||
        state.tripId == null) {
      return null;
    }
    _snapshot = JourneySnapshot(
      plan: state.plan,
      tripId: state.tripId,
      saving: true,
    );
    return FinishToken._(state.plan!, state.tripId!);
  }

  bool finishIsCurrent(FinishToken token) =>
      !_disposed &&
      identical(token.plan, _snapshot.plan) &&
      token.tripId == _snapshot.tripId;
  void finishFailed(FinishToken token) {
    if (!_disposed &&
        identical(token.plan, _snapshot.plan) &&
        token.tripId == _snapshot.tripId) {
      _snapshot = JourneySnapshot(plan: token.plan, tripId: token.tripId);
    }
  }

  void dispose() {
    _disposed = true;
    clear();
  }
}
