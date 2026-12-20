import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'map_contract.dart';

class SavedPlace {
  const SavedPlace(this.name, this.point, {this.kind = 'place'});
  final String name;
  final GeoPoint point;
  final String kind;
  Map<String, Object?> toJson() => {
    'name': name,
    'point': point.toJson(),
    'kind': kind,
  };
  static SavedPlace? parse(Object? data) {
    if (data is! Map || data['name'] is! String) return null;
    final name = (data['name'] as String).trim();
    final point = GeoPoint.parse(data['point']);
    if (name.isEmpty || name.length > 200 || point == null) return null;
    return SavedPlace(
      name,
      point,
      kind: const {'home', 'work'}.contains(data['kind'])
          ? data['kind'] as String
          : 'place',
    );
  }
}

class JourneyRecord {
  const JourneyRecord(
    this.destination,
    this.finishedAt,
    this.distanceM,
    this.estimateS,
  );
  final SavedPlace destination;
  final DateTime finishedAt;

  final double distanceM;
  final double estimateS;
  Map<String, Object?> toJson() => {
    'destination': destination.toJson(),
    'finished_at_utc': finishedAt.toUtc().toIso8601String(),
    'distance_m': distanceM,
    'provider_estimate_s': estimateS,
  };
  static JourneyRecord? parse(Object? data) {
    if (data is! Map) return null;
    final place = SavedPlace.parse(data['destination']);
    final date = DateTime.tryParse(
      data['finished_at_utc'] is String ? data['finished_at_utc'] : '',
    );
    final distance = data['distance_m'], estimate = data['provider_estimate_s'];
    if (place == null ||
        date == null ||
        distance is! num ||
        estimate is! num ||
        !distance.isFinite ||
        !estimate.isFinite ||
        distance < 0 ||
        estimate < 0) {
      return null;
    }
    return JourneyRecord(place, date, distance.toDouble(), estimate.toDouble());
  }
}


class JourneyPersistenceException implements Exception {
  const JourneyPersistenceException();
}


class JourneyStore extends ChangeNotifier {
  JourneyStore({Future<File> Function()? file}) : _file = file ?? _defaultFile;
  final Future<File> Function() _file;
  static Future<File> _defaultFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/journeys-v1.json');
  Future<void>? _initializing;
  Future<void> _writes = Future.value();
  File? _resolvedFile;
  bool _disposed = false;
  String name = 'Водитель';
  bool showSearchCircle = true;
  String? storageError;
  final List<SavedPlace> favorites = [];
  final List<JourneyRecord> history = [];

  Future<void> load() => _initializing ??= _load();
  Future<void> _load() async {
    try {
      final file = await _file();
      _resolvedFile = file;
      if (await file.exists()) {
        if (await file.length() > 512 * 1024) throw const FormatException();
        final data = jsonDecode(await file.readAsString());
        if (data is! Map || data['version'] != 1) throw const FormatException();
        final value = data['name'];
        if (value is String && value.trim().isNotEmpty && value.length <= 80) {
          name = value;
        }
        showSearchCircle = data['show_circle'] != false;
        if (data['favorites'] is List) {
          favorites.addAll(
            (data['favorites'] as List)
                .take(100)
                .map(SavedPlace.parse)
                .whereType<SavedPlace>(),
          );
        }
        if (data['history'] is List) {
          history.addAll(
            (data['history'] as List)
                .take(100)
                .map(JourneyRecord.parse)
                .whereType<JourneyRecord>(),
          );
        }
      }
    } catch (_) {
      storageError = 'Не удалось открыть сохранённые данные на устройстве.';
    }
    _notify();
  }

  SavedPlace? special(String kind) =>
      favorites.where((p) => p.kind == kind).firstOrNull;
  Future<void> savePlace(SavedPlace place) async {
    await load();
    favorites.removeWhere(
      (p) =>
          (place.kind != 'place' && p.kind == place.kind) ||
          (p.name == place.name && p.point.distanceTo(place.point) < 1),
    );
    favorites.insert(0, place);
    if (favorites.length > 100) favorites.removeLast();
    await _save();
  }

  Future<void> removePlace(SavedPlace place) async {
    await load();
    favorites.remove(place);
    await _save();
  }

  Future<void> finish(JourneyRecord record) async {
    await load();
    await _save(finishing: record);
  }

  Future<void> preferences({String? driverName, bool? circle}) async {
    await load();
    if (driverName != null && driverName.trim().isNotEmpty) {
      name = driverName.trim().substring(
        0,
        driverName.trim().length.clamp(0, 80),
      );
    }
    if (circle != null) showSearchCircle = circle;
    await _save();
  }

  Future<void> _save({JourneyRecord? finishing}) {
    _notify();
    final operation = _writes.then((_) async {


      final records = List<JourneyRecord>.of(history);
      if (finishing != null &&
          !records.any((r) => _sameCompletion(r, finishing))) {
        records.insert(0, finishing);
        if (records.length > 100) records.removeLast();
      }
      final encoded = jsonEncode({
        'version': 1,
        'name': name,
        'show_circle': showSearchCircle,
        'favorites': favorites.map((p) => p.toJson()).toList(),
        'history': records.map((r) => r.toJson()).toList(),
      });
      try {
        final file = _resolvedFile ??= await _file();
        await file.parent.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(encoded, flush: true);
        await temporary.rename(file.path);
        if (finishing != null) {
          history
            ..clear()
            ..addAll(records);
        }
        storageError = null;
      } catch (_) {
        storageError = finishing == null
            ? 'Изменения доступны до закрытия приложения: сохранение не удалось.'
            : 'Поездка не сохранена на устройстве. Повторите завершение.';
        if (finishing != null) throw const JourneyPersistenceException();
      } finally {
        _notify();
      }
    });


    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  static bool _sameCompletion(JourneyRecord a, JourneyRecord b) =>
      jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
