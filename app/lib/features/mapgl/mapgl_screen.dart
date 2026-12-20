import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/env.dart';
import 'device_location.dart';
import 'map_contract.dart';
import 'map_services.dart';
import 'map_tap_trace.dart';
import 'osm_intersections.dart' show PreviewResult, PreviewSnapStatus;
import 'mapgl_view.dart';
import 'lane_panel.dart';
import 'journey_store.dart';
import 'journey_session.dart';
import 'route_plan.dart';
import 'journey_pages.dart';
import 'navigator_theme.dart';
import 'optimizer_route_client.dart';
import 'place_search.dart';
import 'map_dashboard.dart';
import 'road_package_store.dart';
import 'offline_areas_sheet.dart';
import 'place_card.dart';
import 'category_results.dart';
import 'saved_area_preview.dart';

class MapGLScreen extends StatefulWidget {
  const MapGLScreen({
    super.key,
    this.services,
    this.optimizerRouteClient,
    this.location,
    this.mapBuilder,
    this.store,
    this.placeSearch,
    this.roadStore,
    this.now,
  });
  final MapServices? services;
  final OptimizerRouteClient? optimizerRouteClient;
  final DeviceLocation? location;
  final Widget Function(MapGLView)? mapBuilder;
  final JourneyStore? store;
  final PlaceSearch? placeSearch;
  final RoadPackageStore? roadStore;
  final DateTime Function()? now;
  @override
  State<MapGLScreen> createState() => _MapGLScreenState();
}

class _MapGLScreenState extends State<MapGLScreen> with WidgetsBindingObserver {
  var _mapKey = GlobalKey<MapGLViewState>();
  late final _roadStore = widget.roadStore ?? RoadPackageStore();
  late final _services =
      widget.services ?? HttpMapServices(roadStore: _roadStore);
  OptimizerRouteClient? _optimizer;
  late final _device = widget.location ?? NativeDeviceLocation();
  late final _store = widget.store ?? JourneyStore();
  late final _places = widget.placeSearch ?? PlaceSearch();
  late final _localPlaces =
      widget.placeSearch == null &&
          (Env.hasConfiguredBackend || Env.localPilotMap)
      ? PlaceSearch(localBaseUrl: Env.backendBaseUrl)
      : null;
  PlaceSearch get _textPlaces => _localPlaces ?? _places;
  int _tab = 0;
  final _journey = JourneySession();
  bool _startingTrip = false;
  JourneyPlan? _pendingStartPlan;
  String? _pendingStartKey;
  String? _serverTripId;
  int? _finishingTripId;
  JourneyRecord? _pendingFinish;
  RoutePlan? get _route => _journey.snapshot.plan?.route;
  String get _estimateLabel => switch (_route?.source) {
    RoutePlanSource.localGraph when _route?.graph?.source == 'fixture' =>
      'тестовый расчёт RouteOpt',
    RoutePlanSource.localGraph => 'расчёт RouteOpt',
    _ => 'оценка 2GIS',
  };
  bool get _tripStarted => _journey.snapshot.tripStarted;
  bool get _savingTrip => _journey.snapshot.saving;
  bool get _offerReplan => _journey.snapshot.offerReplan;
  bool _detailOpen = false;
  bool _routeChangeDialogOpen = false;
  bool _schemesOpen = false;
  final _inspectorRoutes = <ModalRoute<dynamic>>{};
  GeoPoint? _plannedOrigin;
  String _originLabel = 'Моя геопозиция';
  String _destinationLabel = 'Точка на карте';
  ({String mode, int returnTab, String message})? _mapPick;



  PickedPlace? _picked;

  CategorySearch? _category;
  int _categoryEpoch = 0;
  Timer? _categoryRetry;


  MapCamera? _camera;
  bool _mapMoved = false;
  bool _zoomByUser = false;

  bool _awaitingGps = false;

  bool _routeFailed = false;

  MapFit? _cameraFit;
  int _fitId = 0;
  final _dashboard = GlobalKey<MapDashboardState>();
  RoadPackage? _previewArea;
  List<GeoPoint> _previewBounds = const [];
  StreamSubscription<GeoFix>? _positions;
  Future<void>? _locationRequest;
  Timer? _expiry;
  GeoFix? _fix;
  GeoPoint? _destination;
  GeoPoint? _searchOrigin;
  double? _searchHeading;
  double? _course;
  List<Junction> _junctions = [];
  PreviewResult? _previewDiagnostics;
  Junction? _selected;





  static const _hint =
      'Нажмите на карту, чтобы выбрать место, или «Перекрёстки рядом».';
  static const _awaitingGpsMessage = 'Начало маршрута: ожидаем GPS';
  static const _routeReady = 'Маршрут готов.';
  static const _startNeedsGpsMessage =
      'Чтобы начать поездку, нужна точная геопозиция. Маршрут остаётся предпросмотром.';
  String _message = _hint;
  String? _locationNote = 'Определяем геопозицию…';
  String? _scanStatus;
  bool _profileInner = false;
  String? _mapError;
  String? _locationError;
  bool _fresh = false,
      _locating = false,
      _ready = false,
      _routing = false,
      _finding = false;
  bool _follow = true;
  double _radiusM = 250;
  int _locationEpoch = 0, _junctionEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _store.addListener(_storeChanged);
    unawaited(_store.load());
    _roadStore.addListener(_storeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_locate());
    });
  }

  void _storeChanged() {
    if (mounted) setState(() {});
  }

  bool get _usable =>
      _fresh &&
      _fix != null &&
      LocationQualityPolicy.assess(_fix!, DateTime.now()) ==
          LocationQuality.usable;

  void _event(MapEvent event) {
    if (!mounted) return;
    final trace = MapTapTrace.instance;
    if (event.type == 'ready') {
      setState(() {
        _ready = true;
        _mapError = null;
      });
      if (_follow && _fix != null) _followPoint(_fix!.point);
      if (trace.fixture) _fitTraceFixture();
    } else if (event.type == 'user_pan' && _ready && _follow) {
      setState(() => _follow = false);
    } else if (event.type == 'error') {
      setState(() {
        _ready = false;
        _mapError = event.code;
      });
    } else if (event.type == 'intersection_tap' &&
        _ready &&
        _usable &&
        event.generation == _junctionEpoch &&
        !_detailOpen) {
      final junction = _junctions
          .where((j) => j.id == event.intersectionId)
          .firstOrNull;
      trace.count('screen.intersection_tap.applied');
      if (junction != null) unawaited(_showLanes(junction));
    } else if (event.type == 'result_tap' &&
        _ready &&
        _mapPick == null &&
        event.index != null &&
        _category != null &&
        !_category!.loading &&
        event.generation == _category!.generation) {

      trace.count('screen.result_tap.applied');
      _openResult(event.index!);
    } else if (event.type == 'camera' && event.camera != null && _ready) {
      trace.count('screen.camera.${event.user ? 'user' : 'program'}');
      _cameraChanged(event.camera!, user: event.user || _zoomByUser);
    } else if (event.type == 'tap' && event.point != null && _ready) {
      trace.count('screen.tap.applied');
      unawaited(_pickMapPoint(event.point!));
    } else if (const {
      'tap',
      'intersection_tap',
      'result_tap',
    }.contains(event.type)) {

      trace.count('screen.${event.type}.ignored');
    }
  }




  void _fitTraceFixture() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final padding =
          _dashboard.currentState?.coveredInsets() ??
          MapDashboardState.fallbackInsets;
      setState(
        () => _cameraFit = MapFit(
          ++_fitId,
          boundsOf(MapTapTrace.fixtureLine),
          padding,
        ),
      );
    });
  }



  void _cameraChanged(MapCamera camera, {required bool user}) {
    _zoomByUser = false;
    _camera = camera;
    final category = _category;
    if (!user || (_mapMoved && (category == null || category.moved))) return;
    setState(() {
      _mapMoved = true;
      if (category != null) _category = category.copyWith(moved: true);
    });
  }


  Future<bool> _allowRouteChange() async {
    if (_startingTrip || _serverTripId != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _startingTrip
                ? 'Дождитесь запуска поездки.'
                : 'Сначала завершите текущую поездку.',
          ),
        ),
      );
      return false;
    }
    final active = _journey.snapshot;
    if (!active.tripStarted) return true;
    if (active.saving) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Дождитесь сохранения поездки.')),
      );
      return false;
    }
    if (_routeChangeDialogOpen) return false;
    _routeChangeDialogOpen = true;
    bool? replace;
    try {
      replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Заменить текущую поездку?'),
          content: const Text(
            'Текущая поездка будет прекращена без сохранения в историю. '
            'Для сохранения сначала завершите поездку.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Продолжить поездку'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Заменить поездку'),
            ),
          ],
        ),
      );
    } finally {
      _routeChangeDialogOpen = false;
    }
    final current = _journey.snapshot;
    return mounted &&
        replace == true &&
        !current.saving &&
        current.tripId == active.tripId &&
        identical(current.plan, active.plan);
  }

  Future<void> _pickMapPoint(GeoPoint point) async {
    final pick = _mapPick;
    if (pick == null) {
      _selectPlace(point);
      return;
    }
    final mode = pick.mode;
    if ((mode == 'destination' || mode == 'origin') &&
        !await _allowRouteChange()) {
      return;
    }
    if (!mounted || _mapPick != pick) return;
    setState(() {
      _mapPick = null;
      _tab = pick.returnTab;
      _message = pick.message;
    });
    if (mode == 'origin') {
      setState(() {
        _plannedOrigin = point;
        _originLabel = 'Точка на карте';
        _tab = 1;
      });
      if (_destination != null) await _buildRoute(_destination!);
    } else if (mode == 'select') {

      _selectPlace(point);
    } else if (mode == 'home' || mode == 'work') {
      await _confirmSpecial(mode, SavedPlace('Точка на карте', point));
    } else if (mode != 'destination') {
      await _savePlace(SavedPlace('Точка на карте', point, kind: mode));
    } else {
      _destinationLabel = 'Точка на карте';
      await _buildRoute(point);
    }
  }



  void _selectPlace(GeoPoint point) => _openPlace(PickedPlace(point));


  void _openPlace(PickedPlace place) {
    MapTapTrace.instance.count('screen.place.opened');
    setState(() {
      _previewArea = null;
      _previewBounds = const [];
      _picked = place;

      _follow = false;
    });
  }


  void _closePlace() => setState(() => _picked = null);


  Future<void> _routeHere() async {
    final picked = _picked;
    if (picked == null) return;
    if (!await _allowRouteChange()) return;

    if (!mounted || !identical(_picked, picked)) return;
    setState(() {
      _picked = null;
      _dropCategory();
      _destinationLabel = picked.name ?? 'Точка на карте';
    });
    await _buildRoute(picked.point);
  }


  Future<void> _originHere() async {
    final picked = _picked;
    if (picked == null) return;
    if (!await _allowRouteChange()) return;
    if (!mounted || !identical(_picked, picked)) return;
    setState(() {
      _picked = null;
      _dropCategory();
      _plannedOrigin = picked.point;
      _originLabel = picked.name ?? 'Точка на карте';
      _tab = 1;
      if (_destination == null) {
        _message = 'Начало маршрута выбрано. Выберите место назначения.';
      }
    });
    if (_destination != null) await _buildRoute(_destination!);
  }


  String? _straightDistance(GeoPoint point) => _usable
      ? '≈ ${routeDistance(_fix!.point.distanceTo(point))} по прямой от вашей геопозиции'
      : null;



  SearchArea _categoryArea() => categoryArea(
    camera: _camera,
    mapMoved: _mapMoved,
    gps: _usable ? _fix!.point : null,
    shortSidePx: MediaQuery.sizeOf(context).shortestSide,
  );


  void _openCategory(SearchCategory category) {

    if (_mapPick != null) _cancelMapPick(tab: _tab < 2 ? _tab : 0);
    unawaited(_runCategory(category, _categoryArea()));
  }

  Future<void> _runCategory(SearchCategory category, SearchArea area) async {
    final generation = ++_categoryEpoch;
    _categoryRetry?.cancel();
    setState(() {
      _previewArea = null;
      _previewBounds = const [];
      _picked = null;
      _selected = null;
      _category = CategorySearch(
        category: category,
        area: area,
        generation: generation,
      );
    });
    try {
      final places = await _places.search(category.query, area: area);
      if (!_categoryCurrent(generation, category, area)) return;
      setState(
        () => _category = _category!.copyWith(loading: false, results: places),
      );


      if (places.isNotEmpty && area.basis != SearchAreaBasis.visibleMap) {
        _fitResults(generation);
      }
    } catch (e) {
      if (!_categoryCurrent(generation, category, area)) return;
      final code = e is MapFailure ? e.code : 'network';
      setState(
        () => _category = _category!.copyWith(
          loading: false,
          failure: code,
          retryBlocked: code == 'quota',
        ),
      );
      if (code == 'quota') {

        _categoryRetry = Timer(const Duration(minutes: 1), () {
          if (_categoryCurrent(generation, category, area)) {
            setState(
              () => _category = _category!.copyWith(retryBlocked: false),
            );
          }
        });
      }
    }
  }



  bool _categoryCurrent(int generation, SearchCategory c, SearchArea area) {
    final current = _category;
    return mounted &&
        current != null &&
        generation == _categoryEpoch &&
        current.generation == generation &&
        identical(current.category, c) &&
        identical(current.area, area);
  }

  void _fitResults(int generation) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final current = _category;
      if (!mounted ||
          current == null ||
          current.generation != generation ||
          current.points.isEmpty) {
        return;
      }
      final padding =
          _dashboard.currentState?.coveredInsets() ??
          MapDashboardState.fallbackInsets;
      setState(
        () => _cameraFit = MapFit(++_fitId, boundsOf(current.points), padding),
      );
    });
  }

  void _retryCategory() {
    final current = _category;
    if (current == null || current.loading || current.retryBlocked) return;
    unawaited(_runCategory(current.category, current.area));
  }


  void _searchHere() {
    final current = _category, camera = _camera;
    if (current == null || camera == null) return;
    unawaited(
      _runCategory(
        current.category,
        SearchArea.visible(
          camera,
          shortSidePx: MediaQuery.sizeOf(context).shortestSide,
        ),
      ),
    );
  }

  void _searchCity() {
    final current = _category;
    if (current == null) return;
    unawaited(_runCategory(current.category, SearchArea.almaty));
  }

  void _openResult(int index) {
    final current = _category;
    if (current == null || index < 0 || index >= current.results.length) {
      return;
    }
    final place = current.results[index];
    _openPlace(
      PickedPlace(
        place.point,
        name: place.name,
        source:
            'Источник: каталог 2GIS · по запросу «${current.category.query}»',
        resultIndex: index,
      ),
    );
  }



  void _dropCategory() {
    if (_category == null) return;
    _categoryEpoch++;
    _categoryRetry?.cancel();
    _category = null;
    if (_picked?.resultIndex != null) _picked = null;
  }

  void _closeCategory() => setState(_dropCategory);


  bool get _categoryListShown =>
      _category != null &&
      _picked == null &&
      _mapPick == null &&
      _previewArea == null;




  Future<void> _confirmSpecial(String kind, SavedPlace candidate) async {
    final confirmed = await confirmAddress(
      context,
      title: placeSearchTitle(kind),
      candidate: candidate,
      current: _store.special(kind),
    );
    if (!confirmed || !mounted) return;
    await _store.savePlace(
      SavedPlace(candidate.name, candidate.point, kind: kind),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            _store.storageError ??
                (kind == 'home'
                    ? 'Адрес дома сохранён.'
                    : 'Адрес работы сохранён.'),
          ),
        ),
      );
  }


  void _pickOriginOnMap() {
    setState(() {
      _previewArea = null;
      _previewBounds = const [];
      _picked = null;
      _mapPick = (mode: 'origin', returnTab: _tab, message: _message);
      _tab = 0;
    });
  }

  void _clearJunctions() {
    _junctionEpoch++;
    _finding = false;
    _junctions = [];
    _previewDiagnostics = null;
    _selected = null;
    _searchOrigin = null;

    _scanStatus = null;
  }




  void _abandonRouting(String reason) {
    if (_plannedOrigin != null) return;
    _journey.invalidateRequest();
    if (_routing) {
      _routing = false;
      _message = 'Расчёт маршрута прерван: $reason. Выберите место ещё раз.';
    }
  }

  Future<void> _locate() {
    final pending = _locationRequest;
    if (pending != null) return pending;
    if (_positions != null &&
        _fresh &&
        _fix != null &&
        LocationQualityPolicy.assess(_fix!, DateTime.now()) !=
            LocationQuality.invalid) {
      setState(() {
        _follow = true;
        if (!_usable) _locationNote = _poorAccuracyMessage;
      });
      _focusPoint(_fix!.point);
      return Future.value();
    }
    final request = _readLocation();
    _locationRequest = request;
    return request.whenComplete(() {
      if (identical(_locationRequest, request)) _locationRequest = null;
    });
  }

  Future<void> _readLocation() async {
    final epoch = ++_locationEpoch;
    final previous = _positions;
    _positions = null;
    await previous?.cancel();
    if (!mounted || epoch != _locationEpoch) return;
    setState(() {
      _locating = true;
      _fresh = false;
      _locationError = null;
      _course = null;
      _abandonRouting('геопозиция обновляется');
      _clearJunctions();
      _locationNote = 'Определяем геопозицию…';
    });
    try {
      final fix = await _device.current();
      if (!mounted || epoch != _locationEpoch) return;
      _onFix(fix);
      _watchLocation(epoch);
    } catch (e) {
      if (!mounted || epoch != _locationEpoch) return;
      final failure = e is LocationFailure
          ? e
          : const LocationFailure('unavailable');
      setState(() {
        _locating = false;
        _locationError = failure.code;
        _locationNote = failure.message;
      });


      if (failure.code == 'unavailable') _watchLocation(epoch);
    }
  }

  void _watchLocation(int epoch) {
    _positions = _device.watch().listen(
      (fix) {
        if (mounted && epoch == _locationEpoch) _onFix(fix);
      },
      onError: (Object _) {
        if (mounted && epoch == _locationEpoch) {
          _expire(
            'GPS недоступен. Ожидаем геопозицию или нажмите «Моя геопозиция».',
          );
        }
      },
      onDone: () {
        if (mounted && epoch == _locationEpoch) _positions = null;
      },
    );
  }

  void _expire(String message) {
    setState(() {
      _fresh = false;
      _locating = false;
      _abandonRouting('геопозиция устарела или недоступна');
      _clearJunctions();
      _locationNote = message;
    });
  }

  static const _poorAccuracyMessage =
      'Геопозиция приблизительная: точности GPS недостаточно для маршрута и поиска подъезда. Ожидаем уточнения.';

  void _onFix(GeoFix fix) {
    final age = DateTime.now().difference(fix.timestamp);
    final quality = LocationQualityPolicy.assess(fix, DateTime.now());
    if (quality == LocationQuality.invalid) {
      _expire('Геопозиция устарела. Обновите GPS.');
      return;
    }
    final degraded = quality == LocationQuality.degraded;
    final searchMoved =
        _searchOrigin != null && _searchOrigin!.distanceTo(fix.point) > 15;
    final newHeading = _automaticHeading(fix);
    final headingChanged =
        _searchOrigin != null &&
        ((_searchHeading == null) != (newHeading == null) ||
            (_searchHeading != null &&
                newHeading != null &&
                ((_searchHeading! - newHeading + 180) % 360 - 180).abs() > 20));
    _expiry?.cancel();
    _expiry = Timer(LocationQualityPolicy.maxAge - age, () {
      if (mounted && identical(_fix, fix)) {
        _expire('Геопозиция устарела. Обновите GPS.');
      }
    });
    setState(() {
      if (degraded || searchMoved || headingChanged) _clearJunctions();
      if (_routing &&
          _plannedOrigin == null &&
          (degraded ||
              (_journey.requestOrigin != null &&
                  _journey.requestOrigin!.distanceTo(fix.point) > 30))) {
        _abandonRouting(
          degraded ? 'точность GPS снизилась' : 'геопозиция изменилась',
        );
      }
      _fix = fix;
      _fresh = true;
      _locating = false;
      _course = degraded ? null : newHeading;

      _locationNote = degraded ? _poorAccuracyMessage : null;
    });
    if (_follow && _ready) _followPoint(fix.point);

    if (_awaitingGps &&
        _usable &&
        _plannedOrigin == null &&
        _destination != null) {
      unawaited(_buildRoute(_destination!));
    }
  }

  Future<void> _buildRoute(GeoPoint destination) async {
    setState(() {
      _previewArea = null;
      _previewBounds = const [];
      _destination = destination;
      _journey.clear();
      _cameraFit = null;
      _routing = false;
      _awaitingGps = false;
      _routeFailed = false;
      _selected = null;
      _follow = false;
    });
    if (_plannedOrigin == null && !_usable) {


      setState(() {
        _awaitingGps = true;
        _message = _awaitingGpsMessage;
      });


      if (_positions == null) unawaited(_locate());
      return;
    }
    final origin = _plannedOrigin ?? _fix!.point;
    final requestedAt = (widget.now ?? DateTime.now)();
    final epoch = _journey.request(origin);
    setState(() {
      _routing = true;
      _message = 'Строим автомобильный маршрут…';
    });
    try {
      final plan = await _requestRoutePlan(origin, destination);
      if (!mounted ||
          !_journey.isCurrent(epoch) ||
          (_plannedOrigin == null && !_usable)) {
        return;
      }
      setState(() {
        _routing = false;
        _journey.accept(epoch, plan, requestedAt);
        _message = _routeReady;
      });
      _fitRoute(plan);
    } catch (e) {
      if (!mounted || !_journey.isCurrent(epoch)) return;
      setState(() {
        _routing = false;
        _routeFailed = true;
        _message = switch (e) {
          MapFailure(:final message) => message,
          OptimizerRouteException(:final code) => MapFailure(switch (code) {
            'invalid_request' => 'invalid_route_request',
            'network' => 'backend_network',
            _ => code,
          }).message,
          _ => const MapFailure('network').message,
        };
      });
    }
  }

  Future<RoutePlan> _requestRoutePlan(
    GeoPoint origin,
    GeoPoint destination,
  ) async {
    final injected = widget.optimizerRouteClient;
    if (injected != null) return injected.route(origin, destination);
    if (Env.hasConfiguredBackend || Env.localPilotMap) {
      final baseUri = Uri.tryParse(Env.backendBaseUrl);
      if (baseUri == null) {
        throw const OptimizerRouteException('backend_config');
      }
      final optimizer = _optimizer ??= OptimizerRouteClient(baseUri: baseUri);
      return optimizer.route(origin, destination);
    }
    final providerRoute = await _services.route(origin, destination);
    return RoutePlan.fromProvider(
      providerRoute,
      origin: origin,
      destination: destination,
      receivedAt: (widget.now ?? DateTime.now)(),
    );
  }


  Future<void> _retryRoute() async {
    final destination = _destination;
    if (destination == null || !await _allowRouteChange() || !mounted) return;
    if (!identical(destination, _destination) || !_routeFailed) return;
    await _buildRoute(destination);
  }

  Future<void> _nearby() async {
    if (_previewArea != null) _closeAreaPreview();
    if (!_usable) {
      await _locate();
      if (!mounted || !_usable) return;
    }
    final origin = _fix!.point;
    final heading = _automaticHeading(_fix!);
    final radius = _radiusM;
    final epoch = ++_junctionEpoch;
    setState(() {
      _searchOrigin = origin;
      _searchHeading = heading;
      _finding = true;
      _junctions = [];
      _previewDiagnostics = null;
      _selected = null;
      _scanStatus = 'Ищем перекрёстки в радиусе ${_radiusM.round()} м…';
    });
    _focusSearchArea();
    try {
      final services = _services;
      final diagnostics = services is PreviewMapServices
          ? await (services as PreviewMapServices).runPreview(
              origin,
              heading,
              radius,
            )
          : null;
      final items =
          diagnostics?.junctions ??
          await services.intersections(origin, heading, radius);
      if (!mounted || epoch != _junctionEpoch || !_usable) return;
      setState(() {
        _junctions = items;
        _previewDiagnostics = diagnostics;
        _finding = false;
        _scanStatus = diagnostics?.snapStatus == PreviewSnapStatus.offNetwork
            ? 'Не удалось сопоставить позицию с доступной дорожной сетью.'
            : diagnostics?.snapStatus == PreviewSnapStatus.headingMismatch
            ? 'Направление не совпало с доступной дорожной сетью.'
            : items.isEmpty
            ? 'В доступных данных перекрёстки не найдены.'
            : 'Перекрёстков: ${items.length}. Нажмите «Схемы».';
      });


      if (items.isNotEmpty && _mapInFront) _showSchemes();
    } catch (e) {
      if (!mounted || epoch != _junctionEpoch) return;
      setState(() {
        _finding = false;
        _scanStatus = e is MapFailure
            ? e.message
            : const MapFailure('network').message;
      });
    }
  }


  String get _panelSummary {
    final route = _route;
    if (route != null && _selected == null) {
      return '${_tripStarted ? 'Поездка · ' : ''}${(route.durationS / 60).ceil()} мин · '
          '${routeDistance(route.distanceM)} · $_estimateLabel';
    }
    return _scanStatus ??
        (_message != _hint ? _message : (_locationNote ?? _message));
  }



  List<({String text, bool warning})> get _panelNotes {
    final summary = _panelSummary;
    final notes = <({String text, bool warning})>[];
    void add(String? text, {bool warning = true}) {
      if (text == null || text == summary) return;
      if (notes.any((note) => note.text == text)) return;
      notes.add((text: text, warning: warning));
    }

    if (_message != _hint && _message != _routeReady) add(_message);
    add(_scanStatus, warning: false);
    add(_locationNote, warning: false);
    if (_selected == null) add(_route?.graph?.attribution, warning: false);
    return notes;
  }


  List<Widget> get _collapsedActions => [
    if (_route != null && _selected == null && _offerReplan && !_tripStarted)
      _replanButton(),
    if (_canRetryRoute) _retryButton(),
    if (_awaitingGps && _route == null) _manualOriginActions(),
    if (_junctions.isNotEmpty) _schemesButton(),
    if (_needsGpsSettings) _gpsSettingsButton(),
  ];

  bool get _needsGpsSettings =>
      _locationError == 'denied_forever' || _locationError == 'disabled';

  Widget _schemesButton() =>
      TextButton(onPressed: _showSchemes, child: const Text('Схемы'));

  Widget _gpsSettingsButton() => TextButton(
    onPressed: () => _device.openSettings(
      _locationError == 'disabled'
          ? LocationSettingsTarget.deviceLocation
          : LocationSettingsTarget.appPermission,
    ),
    child: const Text('Настройки GPS'),
  );

  bool get _canRetryRoute =>
      _routeFailed && _route == null && !_routing && _destination != null;

  Widget _retryButton() => TextButton.icon(
    key: const Key('retry-route'),
    onPressed: _retryRoute,
    icon: const Icon(Icons.refresh, size: 18),
    label: const Text('Повторить расчёт'),
  );

  Widget _replanButton() => TextButton(
    onPressed: _replanFromGps,
    child: const Text('Перестроить от текущей геопозиции'),
  );

  Widget _manualOriginActions() => Wrap(
    key: const Key('manual-origin-actions'),
    spacing: 4,
    children: [
      TextButton.icon(
        key: const Key('origin-pick-map'),
        onPressed: _pickOriginOnMap,
        icon: const Icon(Icons.touch_app_outlined, size: 18),
        label: const Text('Выбрать начало на карте'),
      ),
      TextButton.icon(
        key: const Key('origin-pick-search'),
        onPressed: () => _choosePlace(mode: 'origin'),
        icon: const Icon(Icons.search, size: 18),
        label: const Text('Выбрать начало поиском'),
      ),
    ],
  );



  bool get _mapInFront =>
      mounted &&
      _tab < 2 &&
      _mapPick == null &&
      _previewArea == null &&
      _category == null &&
      (ModalRoute.isCurrentOf(context) ?? true);

  double? _automaticHeading(GeoFix fix) {
    if (fix.heading != null) return fix.heading;
    final geometry = _route?.geometry ?? const <GeoPoint>[];
    for (var i = 1; i < geometry.length; i++) {
      if (geometry[i - 1].distanceTo(fix.point) < 25 &&
          geometry[i - 1].distanceTo(geometry[i]) > 3) {
        return geometry[i - 1].bearingTo(geometry[i]);
      }
    }
    return null;
  }

  void _changeRadius(int index) {
    final radius = (50 + index * 25).toDouble();
    if (radius == _radiusM) return;
    setState(() {
      _radiusM = radius;
      _clearJunctions();
      _scanStatus = _usable
          ? 'Радиус ${radius.round()} м. Нажмите «Перекрёстки рядом».'
          : 'Радиус ${radius.round()} м выбран. Для поиска нужна точная геопозиция.';
    });
    if (_usable) _focusSearchArea();
  }

  void _focusSearchArea() {
    final zoom = (17 - math.log(_radiusM / 125) / math.ln2).clamp(11.0, 18.0);
    _focusPoint(_fix!.point, zoom: zoom);
  }

  Future<void> _pickRadius() async {
    if (_usable) {
      setState(() => _follow = false);
      _focusSearchArea();
    }
    final controller = FixedExtentScrollController(
      initialItem: ((_radiusM - 50) / 25).round(),
    );
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: SizedBox(
          height: 320,
          child: AnimatedBuilder(
            animation: _sheetChanges,
            builder: (context, _) => Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Радиус поиска'),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Готово'),
                    ),
                  ],
                ),
                if (!_usable)
                  const Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'Радиус можно выбрать сейчас. Для поиска перекрёстков и круга на карте нужна точная геопозиция.',
                        key: Key('radius-gps-explanation'),
                      ),
                    ),
                  ),
                Expanded(
                  flex: 2,
                  child: CupertinoPicker(
                    key: const Key('radius-wheel'),
                    scrollController: controller,
                    itemExtent: 36,
                    onSelectedItemChanged: _changeRadius,
                    children: [
                      for (var radius = 50; radius <= 1000; radius += 25)
                        Center(child: Text('$radius м')),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
  }

  String _approachStatusText(Junction junction) =>
      switch (junction.approachStatus) {
        JunctionApproachStatus.reachable =>
          'Подъезд найден в доступных данных.',
        JunctionApproachStatus.unreachable =>
          'Подъезд не найден в доступных данных.',
        JunctionApproachStatus.insufficientRuleContext =>
          'Недостаточно данных об ограничениях для определения подъезда.',
        JunctionApproachStatus.snapUnavailable =>
          'Подъезд неизвестен: позиция не сопоставлена с сетью.',
        JunctionApproachStatus.unknown => 'Достоверность подъезда неизвестна.',
      };

  void _closeInspector() {


    for (final route in _inspectorRoutes.toList().reversed) {
      route.navigator?.removeRoute(route);
    }
    _inspectorRoutes.clear();
  }

  void _showApproach(Junction junction) {
    if (!_usable || !_junctions.any((j) => identical(j, junction))) return;
    setState(() {
      _previewArea = null;
      _previewBounds = const [];
      _mapPick = null;
      _picked = null;
      _dropCategory();
      _selected = junction;
      _follow = false;
      _tab = 0;
    });
    _closeInspector();
    _focusPoint(junction.location);
  }

  Widget _inspectorFrame({
    required BuildContext context,
    required ScrollController controller,
    required String title,
    required List<Widget> children,
    String? subtitle,
    bool backToList = false,
    bool detail = false,
  }) {
    final route = ModalRoute.of(context)!;
    _inspectorRoutes.add(route);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (backToList)
                IconButton(
                  tooltip: 'Назад к перекрёсткам',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () => route.navigator?.removeRoute(route),
                  icon: const Icon(Icons.arrow_back),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: detail ? 'Закрыть инспектор' : 'Закрыть схемы',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: _closeInspector,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            controller: controller,
            padding: const EdgeInsets.all(16),
            children: children,
          ),
        ),
      ],
    );
  }

  Future<void> _showSchemes() async {
    if (_schemesOpen) return;
    _schemesOpen = true;
    ModalRoute<dynamic>? inspectorRoute;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) {
          inspectorRoute = ModalRoute.of(context);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: .7,
            minChildSize: .3,
            maxChildSize: .95,
            builder: (context, controller) => AnimatedBuilder(
              animation: _sheetChanges,
              builder: (context, _) => _inspectorFrame(
                context: context,
                controller: controller,
                title: 'Перекрёстки рядом',
                subtitle: 'Радиус ${_radiusM.round()} м · схемы OSM',
                children: [
                  const NavigatorNotice(
                    'При найденном подъезде вы снизу схемы. Дорожные данные неполные; знаки не подтверждены.',
                    warning: true,
                  ),
                  const Text(
                    'Полосы трёх ближайших — автоматически; остальные — по кнопке «Полосы». Схема каждого подъезда доступна отдельно.',
                  ),
                  if (_previewDiagnostics?.snapStatus ==
                      PreviewSnapStatus.offNetwork)
                    const Text(
                      'Не удалось сопоставить позицию с доступной дорожной сетью; подъезд неизвестен.',
                    ),
                  if (_previewDiagnostics?.snapStatus ==
                      PreviewSnapStatus.headingMismatch)
                    const Text(
                      'Направление не совпало с доступной дорожной сетью; подъезд неизвестен.',
                    ),
                  if (_previewDiagnostics?.ruleWarnings.isNotEmpty == true)
                    const Text(
                      'В доступных данных есть неполные или неподдерживаемые дорожные ограничения; результаты предварительные.',
                    ),
                  if (_course == null)
                    const Text(
                      'Направление подъезда выбрано по доступным дорогам.',
                    ),
                  if (!_usable || _junctions.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        'Позиция изменилась или устарела. Обновите поиск.',
                      ),
                    ),
                  for (final (index, junction) in _junctions.indexed)
                    Card(
                      child: InkWell(
                        onTap: junction.approach.isEmpty || !_usable
                            ? null
                            : () => _showApproach(junction),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '${index + 1}. ${junction.names}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 12),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 96,
                                    height: 112,
                                    decoration: BoxDecoration(
                                      color: NavigatorColors.field,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: CustomPaint(
                                      painter: JunctionPainter(
                                        junction.angles,
                                        junction.distanceM != null,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          junction.distanceM == null
                                              ? 'Подъезд не найден · север сверху'
                                              : '${junction.distanceM!.round()} м по дороге · предварительный подъезд',
                                        ),
                                        if (_previewDiagnostics != null)
                                          Text(_approachStatusText(junction)),
                                        for (final sign in junction.signs)
                                          Text('OSM: $sign'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const NavigatorNotice(
                                'Знаки не подтверждены',
                                warning: true,
                              ),
                              if (junction.ruleWarnings.isNotEmpty)
                                const NavigatorNotice(
                                  'Дорожные ограничения известны не полностью; результат предварительный.',
                                  warning: true,
                                ),
                              if (junction.laneGuidance != null &&
                                  junction.laneApproaches.any((a) => a.current))
                                LanePanel(
                                  junction.laneGuidance![junction.laneApproaches
                                      .indexWhere((a) => a.current)],
                                ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  TextButton.icon(
                                    onPressed: !_usable
                                        ? null
                                        : () => _showLanes(
                                            junction,
                                            fromSchemes: true,
                                          ),
                                    icon: const Icon(
                                      Icons.view_week_outlined,
                                      size: 20,
                                    ),
                                    label: const Text('Полосы'),
                                  ),
                                  if (junction.approach.isNotEmpty)
                                    TextButton.icon(
                                      onPressed: !_usable
                                          ? null
                                          : () => _showApproach(junction),
                                      icon: const Icon(Icons.route, size: 20),
                                      label: const Text('Показать подъезд'),
                                    ),
                                ],
                              ),
                              if (junction.sourceFetchedAt != null)
                                Text(
                                  'Получено: ${roadDate(junction.sourceFetchedAt!)} · источник: ${junction.sourceTimestamp == null ? 'дата неизвестна' : roadDate(junction.sourceTimestamp!)}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse('https://www.openstreetmap.org/copyright'),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('© OpenStreetMap contributors'),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      _inspectorRoutes.remove(inspectorRoute);
      _schemesOpen = false;
    }
  }

  Future<void> _showLanes(Junction junction, {bool fromSchemes = false}) async {
    if (_detailOpen) return;
    _detailOpen = true;
    final details = junction.withLaneDetails(), epoch = _junctionEpoch;
    bool? copied;
    ModalRoute<dynamic>? inspectorRoute;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) {
          inspectorRoute = ModalRoute.of(context);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: .85,
            minChildSize: .4,
            maxChildSize: .95,
            builder: (context, controller) => AnimatedBuilder(
              animation: _sheetChanges,
              builder: (context, _) {
                final valid =
                    _usable &&
                    epoch == _junctionEpoch &&
                    _junctions.any((j) => j.id == junction.id);
                return _inspectorFrame(
                  context: context,
                  controller: controller,
                  title: 'Полосы · ${junction.names}',
                  backToList: fromSchemes,
                  detail: true,
                  children: [
                    const Text(
                      'Каждая панель — вид со стороны въезжающего водителя, слева направо. OSM: направления по разметке/знакам, без подтверждения ПДД.',
                    ),
                    Text(
                      'Получено: ${junction.sourceFetchedAt == null ? 'дата неизвестна' : roadDate(junction.sourceFetchedAt!)} · источник: ${junction.sourceTimestamp == null ? 'дата неизвестна' : roadDate(junction.sourceTimestamp!)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (!valid)
                      const Text(
                        'Позиция изменилась или устарела. Обновите поиск.',
                      )
                    else ...[
                      SizedBox(
                        height: 136,
                        child: CustomPaint(
                          painter: JunctionPainter(
                            junction.angles,
                            junction.distanceM != null,
                          ),
                        ),
                      ),
                      Text(
                        junction.distanceM == null
                            ? 'Подъезд не найден · север сверху'
                            : '${junction.distanceM!.round()} м по дороге',
                      ),
                      if (_previewDiagnostics != null)
                        Text(_approachStatusText(junction)),
                      if (junction.ruleWarnings.isNotEmpty)
                        const Text(
                          'Дорожные ограничения известны не полностью; результат предварительный.',
                        ),
                      const NavigatorNotice(
                        'Знаки не подтверждены',
                        warning: true,
                      ),
                      if (junction.approach.isNotEmpty)
                        TextButton.icon(
                          onPressed: () => _showApproach(junction),
                          icon: const Icon(Icons.route),
                          label: const Text('Показать подъезд'),
                        ),
                      if (details.laneApproaches.isEmpty)
                        const Text('Нет данных о подъездах'),
                      for (final (i, approach)
                          in details.laneApproaches.indexed)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${approach.current ? 'Ваш подъезд · ' : ''}${approach.side} · ${approach.name}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                LanePanel(details.laneGuidance![i]),
                              ],
                            ),
                          ),
                        ),

                      ExpansionTile(
                        key: const Key('lane-diagnostics'),
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 8),
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        title: const Text('Технические данные'),
                        subtitle: const Text(
                          'JSON схемы полос для проверки и обработки',
                          style: TextStyle(fontSize: 12),
                        ),
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              var ok = true;
                              try {
                                await Clipboard.setData(
                                  ClipboardData(
                                    text: const JsonEncoder.withIndent(
                                      '  ',
                                    ).convert(details.lanesToJson()),
                                  ),
                                );
                              } catch (_) {
                                ok = false;
                              }
                              if (mounted && context.mounted) {
                                setState(() => copied = ok);
                              }
                            },
                            icon: const Icon(Icons.copy),
                            label: Text(switch (copied) {
                              true => 'JSON скопирован',
                              false => 'Не удалось скопировать. Повторить',
                              null => 'Скопировать JSON',
                            }),
                          ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          );
        },
      );
    } finally {
      _inspectorRoutes.remove(inspectorRoute);
      _detailOpen = false;
    }
  }

  final _sheetChanges = ValueNotifier(0);
  void _followPoint(GeoPoint point) {
    _mapKey.currentState?.followPoint(point);
  }

  void _focusPoint(GeoPoint point, {double zoom = 17}) {
    _mapKey.currentState?.focusPoint(point, zoom: zoom);
  }




  void _fitRoute(RoutePlan plan) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_route, plan)) {
        return;
      }
      final padding =
          _dashboard.currentState?.coveredInsets() ??
          MapDashboardState.fallbackInsets;
      setState(
        () => _cameraFit = MapFit(
          ++_fitId,
          boundsOf([
            ...plan.geometry,
            plan.requestedOrigin,
            plan.requestedDestination,
          ]),
          padding,
        ),
      );
    });
  }

  Future<void> _areas() async {
    await _roadStore.load();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => OfflineAreasSheet(
        store: _roadStore,
        radiusM: _radiusM,
        onShow: (package) {
          Navigator.pop(sheetContext);
          setState(() {
            _tab = 0;
            _follow = false;
            _picked = null;
            _dropCategory();
            _previewArea = package;
            _previewBounds = [
              GeoPoint(lat: package.bounds.south, lon: package.bounds.west),
              GeoPoint(lat: package.bounds.north, lon: package.bounds.east),
            ];
          });
        },
        onSave: () async {
          if (!_usable) await _locate();
          if (!mounted || !_usable) {
            throw LocationFailure(_locationError ?? 'unavailable');
          }
          final services = _services;
          if (services is! HttpMapServices) throw const MapFailure('network');
          await services.saveRoadArea(_fix!.point, _radiusM);
          if (!mounted) return;
          setState(() {
            _clearJunctions();
            _scanStatus =
                _roadStore.warning ??
                'Данные области сохранены. Повторное сканирование работает без интернета.';
          });
        },
      ),
    );
  }


  void _hideJunctions() => setState(() {
    _clearJunctions();
    _scanStatus =
        'Перекрёстки скрыты. Сохранённые данные областей остались на устройстве.';
  });

  void _closeAreaPreview() => setState(() {
    _previewArea = null;
    _previewBounds = const [];
  });

  void _backToAreaData() {
    _closeAreaPreview();
    setState(() => _tab = 3);
    unawaited(_areas());
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _sheetChanges.value++;
  }

  void _reload() {
    setState(() {
      _clearJunctions();
      _mapKey = GlobalKey<MapGLViewState>();
      _ready = false;
      _mapError = null;
    });
  }





  Future<void> _choosePlace({String mode = 'search'}) async {
    if (_mapPick != null) _cancelMapPick();
    final favorites = List.of(_store.favorites);
    final result = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PlaceSearchSheet(
        search: _textPlaces,
        favorites: favorites,
        title: placeSearchTitle(mode),
        area: () => textSearchArea(gps: _usable ? _fix!.point : null),
      ),
    );
    if (!mounted || result == null) return;
    if (result == 'map') {
      setState(() {
        _previewArea = null;
        _previewBounds = const [];

        _picked = null;
        _mapPick = (
          mode: mode == 'search' ? 'select' : mode,
          returnTab: _tab,
          message: _message,
        );
        _tab = 0;
      });
    } else if (result is SavedPlace) {
      if (mode == 'search') {
        final saved = favorites.any((p) => identical(p, result));
        _openPlace(
          PickedPlace(
            result.point,
            name: result.name,
            source: saved
                ? 'Источник: избранное на устройстве'
                : 'Источник: ${_textPlaces.sourceLabel}',
          ),
        );
      } else if (mode == 'origin') {
        if (!await _allowRouteChange() || !mounted) return;
        setState(() {
          _plannedOrigin = result.point;
          _originLabel = result.name;
          _tab = 1;
        });
        if (_destination != null) await _buildRoute(_destination!);
      } else if (mode == 'home' || mode == 'work') {
        await _confirmSpecial(mode, result);
      } else if (mode != 'destination') {
        await _savePlace(SavedPlace(result.name, result.point, kind: mode));
      } else {
        _routeToPlace(result);
      }
    }
  }

  Future<void> _routeToPlace(SavedPlace place) async {
    if (!await _allowRouteChange() || !mounted) return;
    setState(() {
      _destinationLabel = place.name;
      _tab = 1;
      _mapPick = null;
      _picked = null;
      _dropCategory();
    });
    unawaited(_buildRoute(place.point));
  }

  Future<void> _savePlace(SavedPlace place) async {
    final name = await showNameDialog(
      context,
      title: place.kind == 'home'
          ? 'Адрес дома'
          : place.kind == 'work'
          ? 'Адрес работы'
          : 'Сохранить место',
      initial: place.name == 'Точка на карте' ? '' : place.name,
      maxLength: 200,
      hint: 'Название места',

      details: place.point.label,
    );
    if (name == null || !mounted) return;
    await _store.savePlace(SavedPlace(name, place.point, kind: place.kind));
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            _store.storageError ?? '«$name» сохранено в избранном.',
          ),
        ),
      );
  }



  void _specialPlace(String kind) {
    final place = _store.special(kind);
    if (place == null) {
      unawaited(_choosePlace(mode: kind));
    } else {
      _showSavedPlace(place, source: _savedSource(place));
    }
  }

  static String _savedSource(SavedPlace place) => switch (place.kind) {
    'home' => 'Источник: адрес дома на устройстве',
    'work' => 'Источник: адрес работы на устройстве',
    _ => 'Источник: избранное на устройстве',
  };






  void _showSavedPlace(SavedPlace place, {required String source}) {
    if (_mapPick != null) _cancelMapPick(tab: _tab < 2 ? _tab : 0);
    setState(() {
      _dropCategory();
      if (_tab > 1) _tab = 0;
    });
    final picked = PickedPlace(place.point, name: place.name, source: source);
    _openPlace(picked);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_picked, picked)) return;
      final padding =
          _dashboard.currentState?.coveredInsets() ??
          MapDashboardState.fallbackInsets;
      setState(() => _cameraFit = MapFit(++_fitId, [picked.point], padding));
    });
  }



  SavedPlace? _savedEntry(PickedPlace place) {
    final name = place.name;
    if (name == null) return null;
    return _store.favorites
        .where((p) => p.name == name && p.point.distanceTo(place.point) < 1)
        .firstOrNull;
  }

  Future<void> _swapPlaces() async {
    if (_destination == null) return;
    if (!await _allowRouteChange() || !mounted) return;
    final before = _journey.snapshot;
    final previousDestination = _destination;
    if (_plannedOrigin == null && !_usable) {
      await _locate();
      final current = _journey.snapshot;
      if (!mounted ||
          !_usable ||
          current.saving ||
          current.tripId != before.tripId ||
          !identical(current.plan, before.plan) ||
          !identical(_destination, previousDestination)) {
        return;
      }
    }
    final destination = _plannedOrigin ?? _fix!.point;
    final label = _plannedOrigin == null
        ? 'Точка GPS (${destination.lat.toStringAsFixed(5)}, ${destination.lon.toStringAsFixed(5)})'
        : _originLabel;
    setState(() {
      _plannedOrigin = _destination;
      _originLabel = _destinationLabel;
      _destinationLabel = label;
    });
    await _buildRoute(destination);
  }

  Future<void> _startTrip() async {
    final preview = _journey.snapshot.plan;
    if (preview == null || _startingTrip || _tripStarted) return;
    if (!_usable) {
      await _locate();
      if (!mounted || !identical(preview, _journey.snapshot.plan)) return;
    }
    if (!_usable) {

      setState(() => _message = _startNeedsGpsMessage);
      return;
    }
    if (_startingTrip || _tripStarted) return;
    final canStart = _journey.canStart(
      preview,
      _fix!.point,
      (widget.now ?? DateTime.now)(),
    );
    if (!canStart) {
      setState(() {
        _message =
            'Маршрут устарел или начинается далеко от текущей геопозиции. Перестройте его от GPS для поездки.';
      });
      return;
    }
    var route = preview.route;
    if (route.source == RoutePlanSource.localGraph) {
      final optimizer = widget.optimizerRouteClient ?? _optimizer!;
      if (!identical(_pendingStartPlan, preview)) {
        _pendingStartPlan = preview;
        _pendingStartKey = OptimizerRouteClient.newTripKey();
      }
      final key = _pendingStartKey!;
      setState(() {
        _startingTrip = true;
        _message = 'Запускаем поездку…';
      });
      try {
        route = await optimizer.startTrip(key, preview.route);
        if (!mounted) return;
      } on OptimizerRouteException catch (error) {
        if (!mounted) return;
        setState(() {
          _message = error.code == 'storage_unavailable'
              ? 'Хранилище поездок недоступно. Повторите запуск.'
              : 'Не удалось запустить поездку на сервере. Повторите попытку.';
        });
        return;
      } finally {
        if (mounted) setState(() => _startingTrip = false);
      }
      if (!_journey.startAccepted(preview, route)) return;
      _serverTripId = key;
    } else if (!_journey.startAccepted(preview, route)) {
      return;
    }
    _pendingStartKey = null;
    _pendingStartPlan = null;
    setState(() {
      _follow = true;
      _tab = 1;

      _message = _routeReady;
    });
    _focusPoint(_fix!.point);
  }

  Future<void> _replanFromGps() async {
    if (!await _allowRouteChange() || !mounted) return;
    final destination = _destination;
    if (destination == null) return;
    setState(() {
      _plannedOrigin = null;
      _originLabel = 'Моя геопозиция';
    });
    unawaited(_buildRoute(destination));
  }

  Future<void> _finishTrip() async {
    if (_destination == null) return;
    final token = _journey.beginFinish();
    if (token == null) return;
    setState(() {});
    final route = token.plan.route;


    try {
      if (_finishingTripId != token.tripId) {
        final id = _serverTripId;
        final completedAt = id == null
            ? (widget.now ?? DateTime.now)()
            : await (widget.optimizerRouteClient ?? _optimizer!).finishTrip(id);
        if (!mounted || !_journey.finishIsCurrent(token)) return;
        _finishingTripId = token.tripId;
        _pendingFinish = JourneyRecord(
          SavedPlace(_destinationLabel, _destination!),
          completedAt,
          route.distanceM,
          route.durationS,
        );
      }
      await _store.finish(_pendingFinish!);
      if (!mounted) return;
      if (_journey.finishIsCurrent(token)) {
        _pendingFinish = null;
        _finishingTripId = null;
        _resetRoute();
        setState(() => _tab = 2);
      }
    } catch (_) {
      if (mounted && _journey.finishIsCurrent(token)) {
        setState(
          () => _message = _finishingTripId == token.tripId
              ? 'Не удалось сохранить поездку. Повторите завершение.'
              : 'Не удалось завершить поездку на сервере. Повторите попытку.',
        );
      }
    } finally {
      if (mounted) setState(() => _journey.finishFailed(token));
    }
  }

  Future<void> _clearRoute() async {
    if (!await _allowRouteChange() || !mounted) return;
    _resetRoute();
  }

  void _resetRoute() => setState(() {
    _journey.clear();
    _serverTripId = null;
    _pendingStartKey = null;
    _pendingStartPlan = null;
    _routing = false;
    _awaitingGps = false;
    _routeFailed = false;
    _cameraFit = null;
    _destination = null;
    _plannedOrigin = null;
    _mapPick = null;
    _originLabel = 'Моя геопозиция';
    _selected = null;
    _message = 'Нажмите на карту, чтобы выбрать место.';
  });

  Widget _endpoint(
    String title,
    String value,
    Color color,
    VoidCallback onTap,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: NavigatorColors.field,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Column(
              children: [
                Icon(
                  title == 'Откуда'
                      ? Icons.trip_origin
                      : Icons.location_on_outlined,
                  size: 20,
                  color: color,
                ),
                if (title == 'Откуда')
                  Container(
                    width: 1,
                    height: 20,
                    color: NavigatorColors.border,
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      color: color,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right,
              size: 18,
              color: NavigatorColors.muted,
            ),
          ],
        ),
      ),
    ),
  );

  void _cancelMapPick({int? tab}) {
    final pick = _mapPick;
    if (pick == null) return;
    setState(() {
      _mapPick = null;
      _tab = tab ?? pick.returnTab;
      _message = pick.message;
    });
  }

  String get _pickInstruction => switch (_mapPick?.mode) {
    'origin' => 'Нажмите на карту, чтобы выбрать начало маршрута.',
    'home' => 'Нажмите на карту, чтобы выбрать адрес дома.',
    'work' => 'Нажмите на карту, чтобы выбрать адрес работы.',
    'place' => 'Нажмите на карту, чтобы сохранить место.',
    'select' => 'Нажмите на карту, чтобы выбрать место.',
    _ => 'Нажмите на карту, чтобы выбрать место назначения.',
  };

  Widget? _tripAction() =>
      _mapPick != null ||
          _previewArea != null ||
          _route == null ||
          _selected != null ||


          ((_picked != null || _category != null) && !_tripStarted)
      ? null
      : FilledButton.icon(
          onPressed: _savingTrip || _startingTrip
              ? null
              : _tripStarted
              ? _finishTrip
              : _startTrip,
          icon: Icon(_tripStarted ? Icons.flag_outlined : Icons.navigation),
          label: Text(
            _tripStarted
                ? 'Завершить поездку'
                : _tab == 0
                ? 'Поехать'
                : 'Начать поездку',
          ),
        );

  Widget _bottomPanel() => _mapPick != null
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_pickInstruction, key: const Key('map-pick-instruction')),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('cancel-map-pick'),
                onPressed: _cancelMapPick,
                icon: const Icon(Icons.close),
                label: const Text('Отмена'),
              ),
            ),
          ],
        )
      : _picked != null
      ? MapPlaceCard(
          point: _picked!.point,
          name: _picked!.name,
          source: _picked!.source,
          distance: _picked!.name == null
              ? null
              : _straightDistance(_picked!.point),

          onBack: _picked!.resultIndex != null && _category != null
              ? _closePlace
              : null,
          onRouteHere: _routeHere,
          onOriginHere: _originHere,


          onSave: _savedEntry(_picked!) != null
              ? null
              : () => _savePlace(
                  SavedPlace(_picked!.name ?? 'Точка на карте', _picked!.point),
                ),
          onClose: _closePlace,
        )
      : _category != null
      ? CategoryResultsPanel(
          search: _category!,
          saved: _store.favorites,
          onClose: _closeCategory,
          onRetry: _retryCategory,
          onSearchHere: _searchHere,
          onChangeArea: () => setState(
            () => _category = _category?.copyWith(changingArea: true),
          ),
          onSearchCity: _searchCity,
          onOpen: _openResult,
          onOpenSaved: (place) => _openPlace(
            PickedPlace(
              place.point,
              name: place.name,
              source: 'Источник: избранное на устройстве',
            ),
          ),
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_tab == 1) ...[
              Row(
                children: [
                  const Icon(
                    Icons.near_me_outlined,
                    size: 14,
                    color: NavigatorColors.accent,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Маршрут',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Поменять местами',
                    onPressed: _destination == null ? null : _swapPlaces,
                    icon: const Icon(Icons.swap_vert, size: 20),
                  ),
                ],
              ),
              _endpoint(
                'Откуда',
                _originLabel,
                NavigatorColors.accent,
                () => _choosePlace(mode: 'origin'),
              ),
              _endpoint(
                'Куда',
                _destination == null ? 'Выберите место' : _destinationLabel,
                NavigatorColors.destination,
                () => _choosePlace(mode: 'destination'),
              ),
            ],
            if (_routing || _finding || _locating)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: LinearProgressIndicator(),
              ),
            if (_locationNote != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.gps_not_fixed,
                      size: 16,
                      color: NavigatorColors.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _locationNote!,
                        key: const Key('location-note'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: NavigatorColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_route != null && _selected == null) ...[
              if (!_tripStarted)
                const Text(
                  'Предпросмотр маршрута',
                  style: TextStyle(fontSize: 12, color: NavigatorColors.muted),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${(_route!.durationS / 60).ceil()} мин',
                          style: const TextStyle(
                            color: NavigatorColors.accent,
                            fontSize: 36,
                            fontFamily: 'RouteBody',
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          '${routeDistance(_route!.distanceM)} · $_estimateLabel',
                          style: const TextStyle(
                            color: NavigatorColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Сохранить адрес',
                    onPressed: () => _savePlace(
                      SavedPlace(_destinationLabel, _destination!),
                    ),
                    icon: const Icon(
                      Icons.bookmark_border,
                      color: NavigatorColors.accent,
                    ),
                  ),
                ],
              ),
              if (_route!.graph case final graph?)
                Text(
                  graph.attribution,
                  style: const TextStyle(
                    fontSize: 12,
                    color: NavigatorColors.muted,
                  ),
                ),
              if (_route!.warnings.isNotEmpty)
                ExpansionTile(
                  title: const Text('Ограничения расчёта'),
                  tilePadding: EdgeInsets.zero,
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final warning in _route!.warnings) Text(warning),
                  ],
                ),
              const SizedBox(height: 12),
              if (_tripStarted)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Маршрут на карте · GPS. Без голосовых подсказок и автоматического перестроения.',
                    style: TextStyle(
                      fontSize: 12,
                      color: NavigatorColors.muted,
                    ),
                  ),
                ),
              if (_offerReplan && !_tripStarted) _replanButton(),
            ] else if (_message != _hint ||
                (_scanStatus == null && _locationNote == null))
              Text(
                _message,
                key: const Key('map-status'),
                style: const TextStyle(fontSize: 14, height: 1.4),
              ),
            if (_canRetryRoute) _retryButton(),
            if (_awaitingGps && _route == null) _manualOriginActions(),
            if (_route != null && _selected == null && _message != _routeReady)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _message,
                  key: const Key('map-status'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            if (_scanStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _scanStatus!,
                  key: const Key('scan-status'),
                  style: const TextStyle(fontSize: 14, height: 1.4),
                ),
              ),
            Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  key: const Key('search-radius'),
                  onPressed: _pickRadius,
                  icon: const Icon(Icons.radar, size: 16),
                  label: Text(
                    'Радиус: ${_radiusM.round()} м',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                if (_junctions.isNotEmpty) _schemesButton(),
                if (_selected != null)
                  TextButton(
                    onPressed: () => setState(() => _selected = null),
                    child: Text(
                      _route == null ? 'Закрыть схему' : 'Вернуться к маршруту',
                    ),
                  ),
                if (_junctions.isNotEmpty && !_finding)
                  TextButton(
                    onPressed: _hideJunctions,
                    child: const Text('Скрыть перекрёстки'),
                  ),
                if (_route != null || _destination != null)
                  TextButton(
                    onPressed: _clearRoute,
                    child: const Text('Убрать маршрут'),
                  ),
                if (_needsGpsSettings) _gpsSettingsButton(),
              ],
            ),
            if (_junctions.isNotEmpty)
              const Text(
                '© OpenStreetMap contributors · покрытие и знаки неполные',
                style: TextStyle(fontSize: 12, color: NavigatorColors.muted),
              ),
          ],
        );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {


    if (state == AppLifecycleState.resumed &&
        mounted &&
        (_positions == null || !_usable)) {
      unawaited(_locate());
    }
  }

  @override
  void dispose() {
    _locationEpoch++;
    _journey.dispose();
    _junctionEpoch++;
    _expiry?.cancel();
    _categoryEpoch++;
    _categoryRetry?.cancel();
    unawaited(_positions?.cancel());
    _services.close();
    _optimizer?.close();
    _roadStore.removeListener(_storeChanged);
    if (widget.roadStore == null) _roadStore.dispose();
    _places.close();
    _localPlaces?.close();
    _store.removeListener(_storeChanged);
    if (widget.store == null) _store.dispose();
    _sheetChanges.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {



    final fixture = MapTapTrace.instance.fixture;
    final traceJunctions = fixture && _junctions.isEmpty;
    final map = MapGLView(
      key: _mapKey,
      apiKey: Env.mapglApiKey,
      pilotBaseUrl: Env.localPilotMap ? Env.backendBaseUrl : null,
      styleId: Env.mapglStyleId,
      darkStyleId: Env.mapglDarkStyleId,
      onEvent: _event,
      areaBounds: _previewBounds,
      origin:
          _plannedOrigin ?? (_route == null ? null : _journey.requestOrigin),
      location: _fresh ? _fix?.point : null,
      destination: _destination,
      geometry:
          _selected?.approach ??
          _route?.geometry ??
          (fixture ? MapTapTrace.fixtureLine : const []),
      intersections: traceJunctions
          ? MapTapTrace.fixtureIntersections
          : _junctions.map((j) => j.location).toList(),
      intersectionIds: traceJunctions
          ? MapTapTrace.fixtureIntersectionIds
          : _junctions.map((j) => j.id).toList(),
      intersectionGeneration: _junctionEpoch,
      searchCenter: _usable && _store.showSearchCircle
          ? (_searchOrigin ?? _fix?.point)
          : null,
      searchRadiusM: _radiusM,

      selected: _mapPick == null && _picked?.resultIndex == null
          ? _picked?.point
          : null,
      fit: _cameraFit,
      results:
          _category?.points ??
          (fixture ? MapTapTrace.fixtureResults : const []),
      resultGeneration: _category?.generation ?? 0,
      selectedResult: _picked?.resultIndex,
    );
    final scaffold = Scaffold(
      bottomNavigationBar: NavigatorTabs(
        index: _tab,
        onChanged: (tab) {
          if (_previewArea != null) _closeAreaPreview();
          if (_mapPick != null) {
            _cancelMapPick(tab: tab);
          } else {
            setState(() => _tab = tab);
          }
        },
      ),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _tab < 2 ? 0 : _tab - 1,
          children: [
            MapDashboard(
              key: _dashboard,
              map: widget.mapBuilder?.call(map) ?? map,
              search: () => _choosePlace(),
              home: () => _specialPlace('home'),
              work: () => _specialPlace('work'),
              category: _openCategory,
              showProviderControls: !Env.localPilotMap,
              activeCategory: _category?.category.label,
              scrollId: _categoryListShown ? 'category' : null,
              header: _categoryListShown
                  ? CategoryResultsPanel.header(_category!, _closeCategory)
                  : null,
              nearby: _nearby,
              locate: () {

                _mapMoved = false;
                unawaited(_locate());
              },
              zoom: (delta) {

                if (_ready) _zoomByUser = true;
                _mapKey.currentState?.zoomBy(delta);
              },
              follow: () {
                setState(() => _follow = !_follow);
                if (_follow) {
                  _mapMoved = false;
                  if (_usable) {
                    _followPoint(_fix!.point);
                  } else {
                    unawaited(_locate());
                  }
                }
              },
              following: _follow,
              finding: _finding,
              locating: _locating,
              junctionCount: _junctions.length,
              summary: _panelSummary,
              notes: _panelNotes,
              collapsedActions: _collapsedActions,


              collapsible:
                  _mapPick == null &&
                  _previewArea == null &&
                  _picked == null &&
                  _category == null,
              bottom: _previewArea == null
                  ? _bottomPanel()
                  : SavedAreaPreview(
                      package: _previewArea!,
                      onClose: _closeAreaPreview,
                      onBackToData: _backToAreaData,
                    ),
              action: _tripAction(),
              loading: _ready
                  ? null
                  : NavigatorPanel(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            Env.localPilotMap
                                ? switch (_mapError) {
                                    null => 'Загружаем карту RouteOpt…',
                                    'pilot_unavailable' =>
                                      'Локальная карта не настроена на сервере.',
                                    _ =>
                                      'Карта RouteOpt недоступна. Проверьте адрес сервера.',
                                  }
                                : _mapError == null
                                ? 'Загружаем карту 2GIS…'
                                : _mapError == 'missing_key'
                                ? 'Добавьте ключ 2GIS.'
                                : _mapError == 'paused'
                                ? 'Карта приостановлена.'
                                : 'Карта не загрузилась. Проверьте сеть и доступ 2GIS.',
                          ),
                          if (_mapError != null && _mapError != 'missing_key')
                            TextButton(
                              onPressed: _reload,
                              child: const Text('Загрузить карту'),
                            ),
                        ],
                      ),
                    ),
            ),
            Padding(
              padding: EdgeInsets.zero,
              child: JourneyHistory(
                store: _store,
                onOpenPlace: (place) => _showSavedPlace(
                  place,
                  source: 'Источник: история поездок на устройстве',
                ),
                onNewRoute: () {
                  setState(() => _tab = 1);
                  unawaited(_choosePlace(mode: 'destination'));
                },
              ),
            ),
            Padding(
              padding: EdgeInsets.zero,
              child: JourneyProfile(
                store: _store,
                active: _tab == 3,
                onInnerPageChanged: (inner) => _profileInner = inner,
                onOpenData: _areas,
                onOpenPlace: (place) =>
                    _showSavedPlace(place, source: _savedSource(place)),
                onAddPlace: (kind) => _choosePlace(mode: kind),
              ),
            ),
          ],
        ),
      ),
    );




    return PopScope(
      canPop:
          _mapPick == null &&
          _picked == null &&
          _category == null &&
          _previewArea == null &&
          _selected == null &&
          _tab == 0 &&
          !_tripStarted,
      onPopInvokedWithResult: (didPop, result) => _systemBack(didPop),
      child: scaffold,
    );
  }

  void _systemBack(bool didPop) {
    if (didPop || !mounted) return;
    if (_mapPick != null) {
      _cancelMapPick();
    } else if (_tab == 3 && _profileInner) {

    } else if (_picked != null && _tab < 2) {

      _closePlace();
    } else if (_category != null && _tab < 2) {

      _closeCategory();
    } else if (_previewArea != null && _tab < 2) {

      _closeAreaPreview();
    } else if (_selected != null && _tab < 2) {

      setState(() => _selected = null);
    } else if (_tab != 0) {
      if (_previewArea != null) _closeAreaPreview();
      setState(() => _tab = 0);
    } else if (_tripStarted) {

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Поездка продолжается. Чтобы выйти, завершите её или сверните приложение.',
            ),
          ),
        );
    }
  }
}

class JunctionPainter extends CustomPainter {
  JunctionPainter(this.angles, this.reachable);
  final List<double> angles;
  final bool reachable;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * .42);
    final road = Paint()
      ..color = NavigatorColors.road
      ..strokeWidth = 13
      ..strokeCap = StrokeCap.round;
    final dashed = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.5;
    for (final angle in angles) {
      final rad = angle * math.pi / 180;
      final end = center + Offset(math.sin(rad), -math.cos(rad)) * 40;
      canvas.drawLine(center, end, road);
      canvas.drawLine(center, end, dashed);
    }
    canvas.drawCircle(center, 8, road);
    if (reachable) {
      final blue = Paint()
        ..color = NavigatorColors.accent
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(center.dx, size.height - 18), center, blue);
      canvas.drawPath(
        Path()
          ..moveTo(center.dx - 5, center.dy + 8)
          ..lineTo(center.dx, center.dy)
          ..lineTo(center.dx + 5, center.dy + 8),
        blue..style = PaintingStyle.stroke,
      );
      final text = TextPainter(
        text: const TextSpan(
          text: 'Вы',
          style: TextStyle(
            fontFamily: 'RouteBody',
            color: NavigatorColors.accent,
            fontSize: 12,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(center.dx - text.width / 2, size.height - 15));
    }
  }

  @override
  bool shouldRepaint(JunctionPainter oldDelegate) =>
      oldDelegate.angles != angles || oldDelegate.reachable != reachable;
}
