import 'dart:async';

import 'package:flutter/foundation.dart';

import 'map_contract.dart';










class MapTapTrace {
  MapTapTrace({
    required this.enabled,
    this.fixture = false,
    void Function(String line)? sink,
    this.settle = const Duration(milliseconds: 1500),
  }) : _sink = sink ?? debugPrint;

  static const _traceBuild = bool.fromEnvironment('MAP_TAP_TRACE');
  static const _fixtureBuild = bool.fromEnvironment('MAP_TAP_FIXTURE');


  static MapTapTrace instance = MapTapTrace(
    enabled: _traceBuild,
    fixture: _traceBuild && _fixtureBuild,
  );


  final bool enabled;






  final bool fixture;



  final Duration settle;

  final void Function(String line) _sink;
  final Map<String, int> _counts = {};
  Future<Map<String, int>> Function()? _page;
  Timer? _dump;
  int _lines = 0;

  static final _name = RegExp(r'^[a-z][a-z_]*(\.[a-z][a-z_]*)*$');


  static bool validName(Object? name) =>
      name is String && name.length <= 64 && _name.hasMatch(name);


  void count(String name) {
    if (!enabled || !validName(name)) return;
    _counts[name] = (_counts[name] ?? 0) + 1;
  }


  Map<String, int> get counts => Map.unmodifiable(_counts);


  void attachPage(Future<Map<String, int>> Function() reader) {
    if (enabled) _page = reader;
  }

  void detachPage(Future<Map<String, int>> Function() reader) {
    if (_page == reader) _page = null;
  }


  static Map<String, int> sanitize(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        if (validName(entry.key) && entry.value is int && entry.value >= 0)
          entry.key as String: entry.value as int,
    };
  }


  void scheduleDump(String reason) {
    if (!enabled) return;
    _dump?.cancel();
    _dump = Timer(settle, () => unawaited(dump(reason)));
  }



  static const maxLine = 800;





  Future<String?> dump(String reason) async {
    if (!enabled) return null;
    final merged = <String, int>{};
    final page = _page;
    if (page != null) {
      try {
        merged.addAll(sanitize(await page()));
      } catch (_) {
        merged['trace.page_unavailable'] = 1;
      }
    }
    merged.addAll(_counts);
    final names = merged.keys.toList()..sort();
    final label = validName(reason) ? reason : 'dump';
    final head = 'MAP_TAP_TRACE #${++_lines} $label';
    final pairs = [for (final name in names) '$name=${merged[name]}'];
    final text = [head, ...pairs].join(' ');
    if (text.length <= maxLine) {
      _sink(text);
      return text;
    }

    final room = maxLine - head.length - ' [99/99] '.length;
    final parts = <String>[];
    var part = '';
    for (final pair in pairs) {
      if (part.isNotEmpty && part.length + 1 + pair.length > room) {
        parts.add(part);
        part = '';
      }
      part = part.isEmpty ? pair : '$part $pair';
    }
    if (part.isNotEmpty) parts.add(part);
    for (var i = 0; i < parts.length; i++) {
      _sink('$head [${i + 1}/${parts.length}] ${parts[i]}');
    }
    return text;
  }

  void dispose() => _dump?.cancel();


  static const fixtureLine = [
    GeoPoint(lat: 43.24050, lon: 76.94150),
    GeoPoint(lat: 43.24020, lon: 76.94820),
    GeoPoint(lat: 43.23700, lon: 76.95000),
    GeoPoint(lat: 43.23560, lon: 76.94400),
  ];


  static const fixtureResults = [
    GeoPoint(lat: 43.23950, lon: 76.94350),
    GeoPoint(lat: 43.23750, lon: 76.94750),
  ];


  static const fixtureIntersections = [
    GeoPoint(lat: 43.23880, lon: 76.94900),
    GeoPoint(lat: 43.23650, lon: 76.94250),
  ];

  static const fixtureIntersectionIds = ['trace_a', 'trace_b'];
}
