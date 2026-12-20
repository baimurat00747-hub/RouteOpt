import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'map_contract.dart';
import 'osm_intersections.dart';

DateTime _utcDate(String value) {
  if (!RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(value)) {
    throw const FormatException('Road dates require a timezone');
  }
  final date = DateTime.tryParse(value);
  if (date == null) throw const FormatException('Invalid road date');
  return date.toUtc();
}


class RoadBounds {
  const RoadBounds(this.south, this.west, this.north, this.east);
  final double south, west, north, east;
  factory RoadBounds.parse(Object? value) {
    if (value is! Map) throw const FormatException('Invalid road bounds');
    double read(String key) {
      final n = value[key];
      if (n is! num || !n.isFinite) {
        throw const FormatException('Invalid bound');
      }
      return n.toDouble();
    }

    final b = RoadBounds(
      read('south'),
      read('west'),
      read('north'),
      read('east'),
    );
    if (b.south < -85 ||
        b.north > 85 ||
        b.west < -180 ||
        b.east > 180 ||
        b.south >= b.north ||
        b.west >= b.east ||
        b.north - b.south > 1 ||
        b.east - b.west > 1) {
      throw const FormatException('Unsupported road area');
    }
    return b;
  }
  Map<String, double> toJson() => {
    'south': south,
    'west': west,
    'north': north,
    'east': east,
  };
  GeoPoint get center =>
      GeoPoint(lat: (south + north) / 2, lon: (west + east) / 2);
  bool contains(GeoPoint p) =>
      p.lat >= south && p.lat <= north && p.lon >= west && p.lon <= east;
  bool covers(GeoPoint p, double radiusM) {
    final lat = radiusM / 111195;
    final lon = lat / math.cos(p.lat * math.pi / 180);
    return p.lat - lat >= south &&
        p.lat + lat <= north &&
        p.lon - lon >= west &&
        p.lon + lon <= east;
  }
}

class RoadPackage {
  RoadPackage._(
    this.id,
    this.name,
    this.bounds,
    this.fetchedAt,
    this.sourceTimestamp,
    this.osmJson,
    this.index, {
    this.bundled = false,
    this.persisted = false,
    this.sourceId,
    this.endpointId,
    this.acquisitionProfile,
    this.normalizerVersion,
  });
  static const maxBytes = 20 * 1024 * 1024;
  static const approachMarginM = 600.0;
  final String id, name, osmJson;
  final RoadBounds bounds;
  final DateTime fetchedAt;
  final DateTime? sourceTimestamp;
  final String? sourceId, endpointId, acquisitionProfile, normalizerVersion;
  final OsmRoadIndex index;
  final bool bundled;
  bool persisted;
  DateTime get dataDate => sourceTimestamp ?? fetchedAt;
  bool covers(GeoPoint p, double radius) =>
      bounds.covers(p, radius + approachMarginM);
  int get dataBytes => utf8.encode(osmJson).length;

  List<int> encode() => utf8.encode(
    jsonEncode({
      'schema_version': 1,
      'id': id,
      'name': name,
      'bounds': bounds.toJson(),
      if (sourceId != null) 'source_id': sourceId,
      if (endpointId != null) 'endpoint_id': endpointId,
      if (acquisitionProfile != null) 'acquisition_profile': acquisitionProfile,
      if (normalizerVersion != null) 'normalizer_version': normalizerVersion,
      'fetched_at_utc': fetchedAt.toIso8601String(),
      'source_timestamp_utc': sourceTimestamp?.toIso8601String(),
      'license': 'ODbL-1.0',
      'attribution': '© OpenStreetMap contributors',
      'preview_only': true,
      'sha256': sha256.convert(utf8.encode(osmJson)).toString(),
      'osm_json': osmJson,
    }),
  );
}

RoadPackage _packageFromData(
  String id,
  String name,
  RoadBounds bounds,
  DateTime fetched,
  String osmJson, {
  bool bundled = false,
  bool persisted = false,
  String? sourceId,
  String? endpointId,
  String? acquisitionProfile,
  String? normalizerVersion,
}) {
  if (!RegExp(r'^[a-zA-Z0-9_.-]{1,140}$').hasMatch(id) ||
      name.isEmpty ||
      name.length > 100 ||
      utf8.encode(osmJson).length > 16 * 1024 * 1024) {
    throw const FormatException('Invalid road package');
  }
  for (final value in [
    sourceId,
    endpointId,
    acquisitionProfile,
    normalizerVersion,
  ]) {
    if (value != null && !RegExp(r'^[a-zA-Z0-9_.-]{1,100}$').hasMatch(value)) {
      throw const FormatException('Invalid road provenance identifier');
    }
  }
  final osm = jsonDecode(osmJson);
  final rawTimestamp = osm is Map && osm['osm3s'] is Map
      ? osm['osm3s']['timestamp_osm_base']
      : null;
  final timestamp = rawTimestamp is String ? _utcDate(rawTimestamp) : null;
  if (rawTimestamp != null && timestamp == null) {
    throw const FormatException('Invalid source timestamp');
  }
  final index = OsmRoadIndex(
    osm,
    sourceFetchedAt: fetched,
    sourceTimestamp: timestamp,
  );
  for (final way in index.ways.values) {
    if ((way['nodes'] as List).any((id) => !index.nodes.containsKey(id))) {
      throw const FormatException('Incomplete way geometry');
    }
  }
  return RoadPackage._(
    id,
    name,
    bounds,
    fetched,
    timestamp,
    osmJson,
    index,
    bundled: bundled,
    persisted: persisted,
    sourceId: sourceId,
    endpointId: endpointId,
    acquisitionProfile: acquisitionProfile,
    normalizerVersion: normalizerVersion,
  );
}


RoadPackage decodeRoadPackage((List<int>, bool, bool) request) {
  final (bytes, bundled, persisted) = request;
  if (bytes.length > RoadPackage.maxBytes) {
    throw const FormatException('Large package');
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map ||
      data['schema_version'] != 1 ||
      data['license'] != 'ODbL-1.0' ||
      data['preview_only'] != true ||
      data['id'] is! String ||
      data['name'] is! String ||
      data['fetched_at_utc'] is! String ||
      data['osm_json'] is! String) {
    throw const FormatException('Unsupported package');
  }
  final payload = data['osm_json'] as String;
  if (sha256.convert(utf8.encode(payload)).toString() != data['sha256']) {
    throw const FormatException('Road package checksum mismatch');
  }
  final fetched = _utcDate(data['fetched_at_utc']);
  String? provenance(String key) {
    final value = data[key];
    if (value != null && value is! String) {
      throw const FormatException('Invalid road provenance identifier');
    }
    return value as String?;
  }

  final package = _packageFromData(
    data['id'],
    data['name'],
    RoadBounds.parse(data['bounds']),
    fetched.toUtc(),
    payload,
    bundled: bundled,
    persisted: persisted,
    sourceId: provenance('source_id'),
    endpointId: provenance('endpoint_id'),
    acquisitionProfile: provenance('acquisition_profile'),
    normalizerVersion: provenance('normalizer_version'),
  );
  final recorded = data['source_timestamp_utc'];
  if (recorded != null &&
      (recorded is! String ||
          DateTime.tryParse(recorded)?.toUtc() != package.sourceTimestamp)) {
    throw const FormatException('Mismatched source date');
  }
  return package;
}

RoadPackage buildDownloadedRoadPackage(
  (List<int>, RoadBounds, DateTime) request, {
  String? sourceId,
  String? endpointId,
  String? acquisitionProfile,
  String? normalizerVersion,
}) {
  final (bytes, bounds, fetched) = request;
  if (bytes.length > 16 * 1024 * 1024) {
    throw const FormatException('Large source');
  }
  final id =
      'area-${bounds.south}-${bounds.west}-${bounds.north}-${bounds.east}';
  return _packageFromData(
    id,
    'Сохранённая область',
    bounds,
    fetched.toUtc(),
    utf8.decode(bytes),
    sourceId: sourceId,
    endpointId: endpointId,
    acquisitionProfile: acquisitionProfile,
    normalizerVersion: normalizerVersion,
  );
}

class RoadStorageFull implements Exception {
  const RoadStorageFull();
}


class RoadSourceNotComparable implements Exception {
  const RoadSourceNotComparable();
}

class RoadSourceRollback implements Exception {
  const RoadSourceRollback();
}


bool _sameScope(RoadPackage a, RoadPackage b) =>
    a.bounds.south == b.bounds.south &&
    a.bounds.west == b.bounds.west &&
    a.bounds.north == b.bounds.north &&
    a.bounds.east == b.bounds.east &&
    a.sourceId != null &&
    a.sourceId == b.sourceId &&
    a.endpointId != null &&
    a.endpointId == b.endpointId &&
    a.acquisitionProfile != null &&
    a.acquisitionProfile == b.acquisitionProfile &&
    a.normalizerVersion != null &&
    a.normalizerVersion == b.normalizerVersion;

enum RoadFileIssue { unreadable, temporary, unrelated, unsupportedEntry }

class RoadFileDiagnostic {
  const RoadFileDiagnostic(this.name, this.issue, this.bytes);
  final String name;
  final RoadFileIssue issue;
  final int? bytes;
}


class RoadPackageStore extends ChangeNotifier {
  RoadPackageStore({
    Future<Directory> Function()? directory,
    Future<Uint8List?> Function()? bundle,
  }) : _directory = directory ?? _defaultDirectory,
       _bundle = bundle ?? _defaultBundle;
  RoadPackageStore.inMemory() : _directory = null, _bundle = (() async => null);
  final Future<Directory> Function()? _directory;
  final Future<Uint8List?> Function() _bundle;
  static const maxSavedAreas = 32;
  static const maxSavedBytes = 60 * 1024 * 1024;
  static Future<Directory> _defaultDirectory() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/roads-v1');
  static Future<Uint8List> _defaultBundle() async {
    final data = await rootBundle.load(
      'assets/offline/almaty-pilot.roads.json',
    );
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  final _packages = <RoadPackage>[];
  final _savedSizes = <String, int>{};
  final _packageFiles = <RoadPackage, String>{};
  final _diagnostics = <RoadFileDiagnostic>[];
  bool _catalogueComplete = true;
  List<RoadPackage> get packages => List.unmodifiable(_packages);
  List<RoadFileDiagnostic> get diagnostics => List.unmodifiable(_diagnostics);
  int get physicalBytes => _savedSizes.values.fold(0, (a, b) => a + b);
  int get usefulBytes =>
      _packageFiles.values.fold(0, (a, path) => a + (_savedSizes[path] ?? 0));
  bool get catalogueComplete => _catalogueComplete;
  String? warning;
  Future<void>? _loading;
  bool _loaded = false;
  Future<void> _writes = Future.value();
  bool _disposed = false;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() => _loaded ? Future.value() : _loading ??= _load();
  Future<void> _load() async {
    try {
      final bytes = await _bundle();
      if (bytes != null) {
        _packages.add(await compute(decodeRoadPackage, (bytes, true, true)));
      }
    } catch (_) {
      warning = 'Встроенная область повреждена или недоступна.';
    }
    if (_directory != null) {
      try {
        final dir = await _directory();
        if (await dir.exists()) {


          await for (final entity in dir.list(followLinks: false)) {
            final name = entity.uri.pathSegments
                .where((s) => s.isNotEmpty)
                .last;
            if (entity is! File) {
              _catalogueComplete = false;
              _diagnostics.add(
                RoadFileDiagnostic(name, RoadFileIssue.unsupportedEntry, null),
              );
              continue;
            }
            final file = entity;
            int? size;
            try {
              size = await file.length();
              _savedSizes[file.path] = size;
              if (!file.path.endsWith('.json')) {
                _diagnostics.add(
                  RoadFileDiagnostic(
                    name,
                    file.path.endsWith('.tmp')
                        ? RoadFileIssue.temporary
                        : RoadFileIssue.unrelated,
                    size,
                  ),
                );
                continue;
              }
              if (size > RoadPackage.maxBytes) {
                throw const FormatException();
              }
              final package = await compute(decodeRoadPackage, (
                await file.readAsBytes(),
                false,
                true,
              ));
              _packages.add(package);
              _packageFiles[package] = file.path;
            } catch (_) {
              if (size == null) _catalogueComplete = false;
              _diagnostics.add(
                RoadFileDiagnostic(name, RoadFileIssue.unreadable, size),
              );
              warning = 'Одна из сохранённых областей повреждена и пропущена.';
            }
          }
        }
      } catch (_) {
        _catalogueComplete = false;
        warning = 'Не удалось открыть сохранённые области.';
      }
    }
    _loaded = true;
    _changed();
  }

  RoadPackage? covering(GeoPoint origin, double radius) {
    final groups = <List<RoadPackage>>[];
    for (final candidate in _packages.where((p) => p.covers(origin, radius))) {
      final group = groups
          .where((g) => _sameScope(g.first, candidate))
          .firstOrNull;
      if (group == null) {
        groups.add([candidate]);
      } else {
        group.add(candidate);
      }
    }
    if (groups.isEmpty) return null;


    String key(RoadPackage p) => '${p.id}:${sha256.convert(p.encode())}';
    for (final group in groups) {
      group.sort((a, b) {
        if ((a.sourceTimestamp != null) != (b.sourceTimestamp != null)) {
          return a.sourceTimestamp != null ? -1 : 1;
        }
        final date = b.sourceTimestamp?.compareTo(a.sourceTimestamp!) ?? 0;
        if (date != 0) return date;
        if (a.bundled != b.bundled) return a.bundled ? 1 : -1;
        return key(a).compareTo(key(b));
      });
    }
    final winners = groups.map((g) => g.first).toList();
    winners.sort((a, b) {


      if ((a.sourceTimestamp != null) != (b.sourceTimestamp != null)) {
        return a.sourceTimestamp != null ? -1 : 1;
      }
      if (a.bundled != b.bundled) return a.bundled ? 1 : -1;
      final aArea =
          (a.bounds.north - a.bounds.south) * (a.bounds.east - a.bounds.west);
      final bArea =
          (b.bounds.north - b.bounds.south) * (b.bounds.east - b.bounds.west);
      final area = aArea.compareTo(bArea);
      return area != 0 ? area : key(a).compareTo(key(b));
    });
    return winners.first;
  }

  Future<void> install(RoadPackage package) {
    final operation = _writes.then((_) async {
      await load();
      final encoded = package.encode();
      if (encoded.length > RoadPackage.maxBytes) {
        throw const FormatException('Encoded road package exceeds size limit');
      }
      final dir = _directory == null ? null : await _directory();
      final targetPath = dir == null
          ? package.id
          : '${dir.path}/${package.id}.json';
      final previous = _packageFiles.entries
          .where((e) => e.value == targetPath)
          .map((e) => e.key)
          .firstOrNull;
      if (previous != null) {
        if (!_sameScope(previous, package) ||
            previous.sourceTimestamp == null ||
            package.sourceTimestamp == null) {
          throw const RoadSourceNotComparable();
        }
        if (package.sourceTimestamp!.isBefore(previous.sourceTimestamp!)) {
          throw const RoadSourceRollback();
        }
      }

      if (!_catalogueComplete ||
          (_savedSizes.containsKey(targetPath) && previous == null)) {
        throw const RoadStorageFull();
      }
      final otherSizes = _savedSizes.entries.where((e) => e.key != targetPath);
      if (otherSizes.length >= maxSavedAreas ||
          otherSizes.fold(0, (a, e) => a + e.value) + encoded.length >
              maxSavedBytes) {
        throw const RoadStorageFull();
      }
      if (dir != null) {
        await dir.create(recursive: true);
        final target = File('${dir.path}/${package.id}.json');
        final random = math.Random.secure();
        final suffix = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        final staging = File('${target.path}.$suffix.tmp');
        await staging.create(exclusive: true);
        try {
          await staging.writeAsBytes(encoded, flush: true);
          await staging.rename(target.path);
          package.persisted = true;
        } finally {
          if (await staging.exists()) await staging.delete();
        }
      }
      if (previous != null) {
        _packages.remove(previous);
        _packageFiles.remove(previous);
      }
      _packages.add(package);
      _savedSizes[targetPath] = encoded.length;
      _packageFiles[package] = targetPath;
      _changed();
    });
    _writes = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> remove(RoadPackage package) {
    final operation = _writes.then((_) async {
      if (package.bundled) return;
      if (_directory != null) {
        final path = _packageFiles[package];
        if (path == null) return;
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
      _packages.remove(package);
      _savedSizes.remove(_packageFiles.remove(package));
      _changed();
    });
    _writes = operation.catchError((Object _) {});
    return operation;
  }


  Future<void> removeDiagnostic(RoadFileDiagnostic diagnostic) {
    final operation = _writes.then((_) async {
      await load();
      if (_directory == null ||
          !_diagnostics.contains(diagnostic) ||
          diagnostic.issue == RoadFileIssue.unsupportedEntry) {
        return;
      }
      final file = File('${(await _directory()).path}/${diagnostic.name}');
      if (await file.exists()) await file.delete();
      _savedSizes.remove(file.path);
      _diagnostics.remove(diagnostic);
      _changed();
    });
    _writes = operation.catchError((Object _) {});
    return operation;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
