import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'map_contract.dart';
import 'map_tap_trace.dart';
import 'pilot_map.dart';



@immutable
class MapFit {
  const MapFit(this.id, this.points, this.padding);
  final int id;


  final List<GeoPoint> points;


  final EdgeInsets padding;
}










abstract final class MapHttpPolicy {

  static String? denial(int? status) => switch (status) {
    401 || 403 => 'access',
    429 => 'quota',
    _ => null,
  };


  static bool essential(Uri? uri) =>
      uri == null ||
      (uri.host == 'mapgl.2gis.com' && uri.path.startsWith('/api/js'));


  static String failure(String code, String? denied) =>
      code == 'timeout' && denied != null ? denied : code;



  static String traceName(int? status, Uri? uri) {
    final kind = switch (status) {
      401 => 'unauthorized',
      403 => 'forbidden',
      404 => 'not_found',
      429 => 'too_many',
      final int code when code >= 500 => 'server',
      _ => 'client',
    };
    String words(Iterable<String> parts, int max) {
      final text = parts
          .map((part) => part.toLowerCase().replaceAll(RegExp('[^a-z]'), ''))
          .where((part) => part.isNotEmpty)
          .join('_');
      return text.isEmpty
          ? 'none'
          : text.substring(0, math.min(max, text.length));
    }

    final host = uri == null ? 'none' : words(uri.host.split('.'), 20);
    final path = uri == null ? 'none' : words(uri.pathSegments.take(2), 16);
    return 'view.http.$kind.$host.$path';
  }
}

class MapGLView extends StatefulWidget {
  const MapGLView({
    super.key,
    required this.apiKey,
    required this.styleId,
    this.darkStyleId = '',
    required this.onEvent,
    this.pilotBaseUrl,
    this.origin,
    this.destination,
    this.location,
    this.directionPoint,
    this.geometry = const [],
    this.immersive = false,
    this.intersections = const [],
    this.intersectionIds = const [],
    this.intersectionGeneration = 0,
    this.searchCenter,
    this.searchRadiusM = 250,
    this.areaBounds = const [],
    this.selected,
    this.fit,
    this.results = const [],
    this.resultGeneration = 0,
    this.selectedResult,
  });
  final String? pilotBaseUrl;
  final String apiKey;
  final String styleId;
  final String darkStyleId;
  final ValueChanged<MapEvent> onEvent;
  final GeoPoint? origin;
  final GeoPoint? destination;
  final GeoPoint? location;
  final GeoPoint? directionPoint;
  final List<GeoPoint> geometry;
  final bool immersive;
  final List<GeoPoint> intersections;
  final List<String> intersectionIds;
  final int intersectionGeneration;
  final GeoPoint? searchCenter;
  final double searchRadiusM;


  final List<GeoPoint> areaBounds;


  final GeoPoint? selected;


  final MapFit? fit;


  final List<GeoPoint> results;


  final int resultGeneration;


  final int? selectedResult;

  @override
  State<MapGLView> createState() => MapGLViewState();
}

class MapGLViewState extends State<MapGLView> {
  final _pilot = GlobalKey<PilotMapState>();
  WebViewController? _controller;
  WebViewController? get controller => _controller;
  Timer? _timeout;
  bool _failed = false;
  bool _ready = false;

  String? _denied;
  final _trace = MapTapTrace.instance;

  @override
  void initState() {
    super.initState();
    if (_trace.enabled) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_tracePointer);
      _trace.attachPage(_pageTrace);
    }
    if (widget.pilotBaseUrl == null) _load();
  }



  void _tracePointer(PointerEvent event) {
    if (event is PointerDownEvent) _trace.count('flutter.down');
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _trace.count(event is PointerUpEvent ? 'flutter.up' : 'flutter.cancel');
      _trace.scheduleDump('gesture');
    }
  }

  Future<Map<String, int>> _pageTrace() async {
    final controller = _controller;

    if (controller == null || !mounted) return const {};
    Object? value = await controller.runJavaScriptReturningResult(
      'JSON.stringify(window.trafficMap ? window.trafficMap.trace() : {})',
    );

    for (var i = 0; i < 2 && value is String; i++) {
      value = jsonDecode(value);
    }
    return MapTapTrace.sanitize(value);
  }

  bool get supported =>
      !kIsWeb &&
      const {
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
      }.contains(defaultTargetPlatform);

  Future<void> _load() async {
    _trace.count('view.load');
    if (widget.apiKey.trim().isEmpty) {
      _fail('missing_key');
      return;
    }
    if (!supported) {
      _fail('unsupported');
      return;
    }
    _timeout = Timer(
      const Duration(seconds: 35),
      () => _fail(MapHttpPolicy.failure('timeout', _denied)),
    );
    try {
      final html = await rootBundle.loadString('assets/mapgl/map.html');
      final bridge = await rootBundle.loadString('assets/mapgl/map_bridge.js');
      if (!mounted) return;
      final controller = WebViewController();
      _controller = controller;
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.addJavaScriptChannel(
        'MapBridge',
        onMessageReceived: _receive,
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (request.url == 'about:blank' ||
                request.url == 'https://mapgl.2gis.com/' ||
                request.url.startsWith('data:text/html')) {
              return NavigationDecision.navigate;
            }
            final url = Uri.tryParse(request.url);

            if (url != null &&
                url.scheme == 'https' &&
                const {
                  '2gis.com',
                  '2gis.ru',
                  '2gis.kz',
                  'law.2gis.ru',
                  'www.openstreetmap.org',
                  'openstreetmap.org',
                }.contains(url.host)) {
              unawaited(
                launchUrl(
                  url,
                  mode: LaunchMode.externalApplication,
                ).catchError((_) => false),
              );
            }
            return NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) _fail('network');
          },
          onHttpError: (error) {
            final status = error.response?.statusCode;
            final uri = error.request?.uri;
            _trace.count(MapHttpPolicy.traceName(status, uri));
            final denial = MapHttpPolicy.denial(status);
            if (denial == null) return;
            if (MapHttpPolicy.essential(uri)) {
              _fail(denial);
            } else if (!_ready) {
              _denied ??= denial;
            }
          },
        ),
      );
      if (!mounted || _failed) return;



      setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _failed) return;

      await controller.loadHtmlString(
        html.replaceFirst('/* MAP_BRIDGE */', bridge),
        baseUrl: 'https://mapgl.2gis.com/',
      );
    } catch (_) {
      _fail('initialization');
    }
  }

  Future<void> _receive(JavaScriptMessage message) async {
    _trace.count('dart.received');
    if (!mounted || _failed) {
      _trace.count('dart.dropped_failed');
      return;
    }
    final event = MapEvent.parse(message.message);
    if (event == null) {
      _trace.count('dart.rejected');
      return;
    }
    _trace.count('dart.parsed.${event.type}');
    if (event.type == 'sdk_loaded') {
      await _run(
        'window.trafficMap.init(${jsonEncode({'key': widget.apiKey, 'style': widget.styleId, 'darkStyle': widget.darkStyleId, 'center': almatyCenter.toJson(), 'zoom': 17, 'immersive': widget.immersive, 'trace': _trace.enabled})})',
      );
    }
    if (event.type == 'ready') {
      _trace.scheduleDump('ready');
      _timeout?.cancel();
      _ready = true;
      await _syncPoints();
      await _syncGeometry();
      await _syncIntersections();
      await _syncResults();
      await _syncSearchArea();
      await _syncAreaBounds();
      await _syncFit();
    }
    if (event.type == 'error') {
      _fail(MapHttpPolicy.failure(event.code ?? 'network', _denied));
      return;
    }
    if (mounted && !_failed) widget.onEvent(event);
  }

  void _fail(String code) {
    if (!mounted || _failed) return;
    _trace.count('view.fail.$code');
    _trace.scheduleDump('failure');
    _failed = true;
    _ready = false;
    _timeout?.cancel();
    _controller
        ?.runJavaScript('window.trafficMap?.dispose()')
        .catchError((_) {});

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onEvent(MapEvent('error', code: code));
    });


    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _run(String script) async {
    if (!mounted || _failed) return;
    try {
      await _controller?.runJavaScript(script);
    } catch (_) {
      _fail('initialization');
    }
  }

  Future<void> _syncPoints() => _run(
    'window.trafficMap.setPoints(${jsonEncode({'A': widget.origin?.toJson(), 'B': widget.destination?.toJson(), 'GPS': widget.location?.toJson(), 'D': widget.directionPoint?.toJson(), 'P': widget.selected?.toJson()})})',
  );

  Future<void> _syncFit() async {
    final fit = widget.fit;
    if (fit == null || fit.points.isEmpty) return;
    final padding = fit.padding;
    await _run(
      'window.trafficMap.fitBounds(${jsonEncode(fit.points.map((p) => p.toJson()).toList())},${jsonEncode({'top': padding.top, 'right': padding.right, 'bottom': padding.bottom, 'left': padding.left})})',
    );
  }

  Future<void> _syncGeometry() => _run(
    'window.trafficMap.setGeometry(${jsonEncode(widget.geometry.map((p) => p.toJson()).toList())})',
  );

  Future<void> _syncAreaBounds() => _run(
    'window.trafficMap.setAreaBounds(${jsonEncode(widget.areaBounds.map((p) => p.toJson()).toList())})',
  );

  Future<void> _syncIntersections() => _run(
    'window.trafficMap.setIntersections(${jsonEncode([
      for (final (index, point) in widget.intersections.indexed) {'id': index < widget.intersectionIds.length ? widget.intersectionIds[index] : '$index', 'point': point.toJson()},
    ])},${widget.intersectionGeneration})',
  );

  Future<void> _syncResults() => _run(
    'window.trafficMap.setResults(${jsonEncode(widget.results.map((p) => p.toJson()).toList())},${widget.resultGeneration},${jsonEncode(widget.selectedResult)})',
  );

  void focusPoint(GeoPoint point, {double zoom = 17}) {
    if (widget.pilotBaseUrl != null) {
      _pilot.currentState?.focus(point, scale: 2);
    } else {
      _run('window.trafficMap.setView(${jsonEncode(point.toJson())},$zoom)');
    }
  }

  void followPoint(GeoPoint point) {
    if (widget.pilotBaseUrl != null) {
      _pilot.currentState?.focus(point);
    } else {
      _run('window.trafficMap.setCenter(${jsonEncode(point.toJson())})');
    }
  }

  void zoomBy(double delta) {
    if (widget.pilotBaseUrl != null) {
      _pilot.currentState?.zoom(delta);
    } else {
      _run('window.trafficMap.zoomBy($delta)');
    }
  }

  Future<void> _syncSearchArea() => _run(
    'window.trafficMap.setSearchArea(${jsonEncode(widget.searchCenter?.toJson())},${widget.searchRadiusM})',
  );

  void resetView() {
    if (widget.pilotBaseUrl != null) {
      _pilot.currentState?.reset();
    } else {
      _run('window.trafficMap.setView(${jsonEncode(almatyCenter.toJson())})');
    }
  }

  @override
  void didUpdateWidget(covariant MapGLView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pilotBaseUrl != null) {
      final fit = widget.fit;
      if (fit != null && fit.id != oldWidget.fit?.id) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.fit?.id == fit.id) {
            _pilot.currentState?.fit(fit.points, fit.padding);
          }
        });
      }
      return;
    }
    if (_ready &&
        (oldWidget.origin != widget.origin ||
            oldWidget.destination != widget.destination ||
            oldWidget.location != widget.location ||
            oldWidget.directionPoint != widget.directionPoint ||
            oldWidget.selected != widget.selected)) {
      _syncPoints();
    }
    if (_ready && oldWidget.geometry != widget.geometry) _syncGeometry();

    if (_ready && oldWidget.fit?.id != widget.fit?.id) _syncFit();
    if (_ready && !listEquals(oldWidget.areaBounds, widget.areaBounds)) {
      _syncAreaBounds();
    }
    if (_ready &&
        (oldWidget.intersections != widget.intersections ||
            oldWidget.intersectionGeneration !=
                widget.intersectionGeneration)) {
      _syncIntersections();
    }
    if (_ready &&
        (!listEquals(oldWidget.results, widget.results) ||
            oldWidget.resultGeneration != widget.resultGeneration ||
            oldWidget.selectedResult != widget.selectedResult)) {
      _syncResults();
    }
    if (_ready &&
        (oldWidget.searchCenter != widget.searchCenter ||
            oldWidget.searchRadiusM != widget.searchRadiusM)) {
      _syncSearchArea();
    }
  }

  @override
  void dispose() {
    if (_trace.enabled) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_tracePointer);
      _trace.detachPage(_pageTrace);
    }
    _timeout?.cancel();
    _controller
        ?.runJavaScript('window.trafficMap?.dispose()')
        .catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pilotBaseUrl case final url?) {
      return PilotMap(
        key: _pilot,
        baseUrl: url,
        onEvent: widget.onEvent,
        markers: [
          widget.origin,
          widget.destination,
          widget.location,
          widget.selected,
        ].whereType<GeoPoint>().toList(),
        route: widget.geometry,
      );
    }
    if (_controller == null) return const ColoredBox(color: Color(0xffedf1ee));
    final view = WebViewWidget(
      controller: _controller!,
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
      },
    );
    if (!_trace.enabled) return view;


    return Listener(
      onPointerDown: (_) => _trace.count('webview.down'),
      onPointerUp: (_) => _trace.count('webview.up'),
      onPointerCancel: (_) => _trace.count('webview.cancel'),
      child: view,
    );
  }
}
