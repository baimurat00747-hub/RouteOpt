import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

import 'map_services_test.dart' show osmFixture, origin;

const bounds = RoadBounds(43.22, 76.92, 43.26, 76.97);
final fetched = DateTime.utc(2026, 10, 14, 18);
final baseTimestamp = DateTime.utc(2026, 10, 14, 17);
Map<String, Object?> datedSource() => {
  ...osmFixture(),
  'osm3s': {'timestamp_osm_base': baseTimestamp.toIso8601String()},
};
RoadPackage package({RoadBounds area = bounds, int day = 14}) =>
    buildDownloadedRoadPackage(
      (
        utf8.encode(jsonEncode(datedSource())),
        area,
        DateTime.utc(2026, 10, day, 18),
      ),
      sourceId: 'osm',
      endpointId: 'test',
      acquisitionProfile: 'roads-v1',
      normalizerVersion: 'test-v1',
    );

RoadPackage revision({
  RoadBounds area = bounds,
  DateTime? source,
  required DateTime retrieved,
  String? id,
  String? endpoint = 'test',
}) {
  final payload = osmFixture();
  if (source != null) {
    payload['osm3s'] = {'timestamp_osm_base': source.toIso8601String()};
  }
  final original = buildDownloadedRoadPackage(
    (utf8.encode(jsonEncode(payload)), area, retrieved),
    sourceId: 'osm',
    endpointId: endpoint,
    acquisitionProfile: 'roads-v1',
    normalizerVersion: 'test-v1',
  );
  if (id == null) return original;
  final encoded = jsonDecode(utf8.decode(original.encode())) as Map;
  encoded['id'] = id;
  return decodeRoadPackage((utf8.encode(jsonEncode(encoded)), false, true));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('road-store-test-');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  RoadPackageStore store() =>
      RoadPackageStore(directory: () async => dir, bundle: () async => null);

  test('source dates are ordered only for matching known provenance', () async {
    final saved = store();
    addTearDown(saved.dispose);
    final first = revision(
      source: DateTime.utc(2026, 10, 20),
      retrieved: fetched,
      id: 'first',
    );
    await saved.install(first);
    await saved.install(
      revision(
        source: DateTime.utc(2026, 10, 25),
        retrieved: fetched,
        id: 'different',
        endpoint: 'other',
      ),
    );
    expect(saved.covering(origin, 250)!.id, 'different');
    await expectLater(
      saved.install(
        revision(
          source: DateTime.utc(2026, 10, 19),
          retrieved: fetched,
          id: 'first',
        ),
      ),
      throwsA(isA<RoadSourceRollback>()),
    );
  });

  test('provenance round trips and legacy fields remain unknown', () async {
    final known = package();
    final decoded = decodeRoadPackage((known.encode(), false, true));
    expect(decoded.sourceId, 'osm');
    expect(decoded.endpointId, 'test');
    expect(decoded.acquisitionProfile, 'roads-v1');
    expect(decoded.normalizerVersion, 'test-v1');
    expect(decoded.bounds.toJson(), bounds.toJson());
    final legacy = buildDownloadedRoadPackage((
      utf8.encode(jsonEncode(datedSource())),
      bounds,
      fetched,
    ));
    final old = decodeRoadPackage((legacy.encode(), false, true));
    expect(old.sourceId, isNull);
    expect(old.endpointId, isNull);
    final saved = store();
    addTearDown(saved.dispose);
    await saved.install(old);
    await expectLater(
      saved.install(known),
      throwsA(isA<RoadSourceNotComparable>()),
    );
    expect(saved.packages.single.sourceId, isNull);
  });

  test(
    'different and incomplete provenance cannot replace a revision',
    () async {
      final saved = store();
      addTearDown(saved.dispose);
      await saved.install(revision(source: baseTimestamp, retrieved: fetched));
      for (final endpoint in ['other', null]) {
        await expectLater(
          saved.install(
            revision(
              source: DateTime.utc(2026, 10, 20),
              retrieved: fetched,
              endpoint: endpoint,
            ),
          ),
          throwsA(isA<RoadSourceNotComparable>()),
        );
      }
      expect(saved.packages.single.sourceTimestamp, baseTimestamp);
      expect(
        () => buildDownloadedRoadPackage((
          utf8.encode(jsonEncode(datedSource())),
          bounds,
          fetched,
        ), endpointId: 'https://example.com/?key=secret'),
        throwsFormatException,
      );
    },
  );

  test(
    'rejects source rollback and incomparable replacement after restart',
    () async {
      final newer = revision(
        source: DateTime.utc(2026, 10, 20),
        retrieved: fetched,
      );
      final saved = store();
      await saved.install(newer);
      final file = File('${dir.path}/${newer.id}.json');
      final original = await file.readAsBytes();
      for (final candidate in [
        revision(
          source: DateTime.utc(2026, 10, 19),
          retrieved: DateTime.utc(2026, 10, 22),
        ),
        revision(retrieved: DateTime.utc(2026, 10, 23)),
      ]) {
        await expectLater(
          saved.install(candidate),
          throwsA(
            anyOf(isA<RoadSourceRollback>(), isA<RoadSourceNotComparable>()),
          ),
        );
        expect(await file.readAsBytes(), original);
      }
      saved.dispose();
      final restarted = store();
      addTearDown(restarted.dispose);
      await restarted.load();
      expect(
        restarted.covering(origin, 250)!.sourceTimestamp,
        DateTime.utc(2026, 10, 20),
      );
      await restarted.install(
        revision(
          source: DateTime.utc(2026, 10, 21),
          retrieved: DateTime.utc(2026, 10, 24),
        ),
      );
      expect(
        restarted.covering(origin, 250)!.sourceTimestamp,
        DateTime.utc(2026, 10, 21),
      );
    },
  );

  test(
    'unknown source revision remains incomparable to a known revision',
    () async {
      final saved = store();
      addTearDown(saved.dispose);
      await saved.install(revision(retrieved: fetched));
      await expectLater(
        saved.install(
          revision(
            source: baseTimestamp,
            retrieved: DateTime.utc(2026, 10, 20),
          ),
        ),
        throwsA(isA<RoadSourceNotComparable>()),
      );
      expect(saved.packages.single.sourceTimestamp, isNull);
    },
  );

  test('covering compares source dates only within the same extent', () async {
    final base = revision(
      source: DateTime.utc(2026, 10, 20),
      retrieved: fetched,
      id: 'first',
    );
    final older = revision(
      source: DateTime.utc(2026, 10, 19),
      retrieved: DateTime.utc(2026, 10, 25),
      id: 'older',
    );
    final overlap = revision(
      area: const RoadBounds(43.21, 76.91, 43.27, 76.98),
      source: DateTime.utc(2026, 10, 30),
      retrieved: DateTime.utc(2026, 10, 30),
      id: 'overlap',
    );
    final unknown = revision(
      retrieved: DateTime.utc(2026, 11, 1),
      id: 'unknown',
    );
    final saved = store();
    addTearDown(saved.dispose);
    await saved.install(base);
    await saved.install(older);
    await saved.install(overlap);
    await saved.install(unknown);
    expect(saved.covering(origin, 250)!.id, 'first');
    final newer = revision(
      source: DateTime.utc(2026, 10, 21),
      retrieved: fetched,
      id: 'newer',
    );
    await saved.install(newer);
    expect(saved.covering(origin, 250)!.id, 'newer');
  });

  test(
    'downloaded overlapping package is not masked by legacy bundle',
    () async {
      final legacy = buildDownloadedRoadPackage((
        utf8.encode(jsonEncode(datedSource())),
        const RoadBounds(43.21, 76.91, 43.27, 76.98),
        fetched,
      ));
      final saved = RoadPackageStore(
        directory: () async => dir,
        bundle: () async => Uint8List.fromList(legacy.encode()),
      );
      addTearDown(saved.dispose);
      final downloaded = revision(
        source: DateTime.utc(2026, 10, 20),
        retrieved: fetched,
      );
      await saved.install(downloaded);
      expect(saved.covering(origin, 250)!.id, downloaded.id);
      expect(saved.packages, hasLength(2));
    },
  );

  test(
    'incomparable covering choices do not depend on discovery order',
    () async {
      final choices = [
        revision(id: 'unknown', retrieved: DateTime.utc(2026, 11, 1)),
        revision(
          id: 'z',
          source: DateTime.utc(2026, 10, 30),
          retrieved: fetched,
          endpoint: 'other',
        ),
        revision(
          id: 'a',
          source: DateTime.utc(2026, 10, 20),
          retrieved: fetched,
        ),
        revision(
          id: 'wide',
          area: const RoadBounds(43.21, 76.91, 43.27, 76.98),
          source: DateTime.utc(2026, 11, 2),
          retrieved: fetched,
        ),
      ];
      for (final ordered in [choices, choices.reversed.toList()]) {
        final saved = RoadPackageStore.inMemory();
        addTearDown(saved.dispose);
        for (final choice in ordered) {
          await saved.install(choice);
        }
        expect(saved.covering(origin, 250)!.id, 'a');
      }
    },
  );

  test(
    'first scan saves its area; restart and age never download it again',
    () async {
      var calls = 0;
      final firstStore = store();
      final first = HttpMapServices(
        roadStore: firstStore,
        now: () => fetched,
        client: MockClient((_) async {
          calls++;
          return http.Response(jsonEncode(datedSource()), 200);
        }),
      );
      final ids = (await first.intersections(
        origin,
        null,
        250,
      )).map((j) => j.id).toList();
      expect(calls, 1);
      expect(firstStore.packages.single.persisted, isTrue);
      first.close();
      firstStore.dispose();

      final secondStore = store();
      final second = HttpMapServices(
        roadStore: secondStore,
        now: () => DateTime.utc(2027, 1, 1),
        client: MockClient((_) async {
          calls++;
          throw StateError('Unexpected network');
        }),
      );
      addTearDown(second.close);
      addTearDown(secondStore.dispose);
      final results = await second.intersections(origin, null, 250);
      expect(results.map((j) => j.id), ids);
      await second.intersections(origin, 90, 50);
      expect(calls, 1);
      final exported = results.single.lanesToJson();
      expect(
        DateTime.parse(exported['source_fetched_at_utc'] as String),
        fetched,
      );
      expect(
        DateTime.parse(exported['source_timestamp_utc'] as String),
        baseTimestamp,
      );
      expect(exported['verified_legal_permissions'], isFalse);
    },
  );

  test(
    'bundled real source works at first launch and enforces the approach halo',
    () async {
      final bytes = await File(
        'assets/offline/almaty-pilot.roads.json',
      ).readAsBytes();
      final saved = RoadPackageStore(
        directory: () async => dir,
        bundle: () async => bytes,
      );
      addTearDown(saved.dispose);
      var calls = 0;
      final services = HttpMapServices(
        roadStore: saved,
        client: MockClient((_) async {
          calls++;
          throw StateError('No network');
        }),
      );
      addTearDown(services.close);
      final result = await services.intersections(almatyCenter, null, 250);
      expect(result, isNotEmpty);
      expect(saved.packages.single.bundled, isTrue);
      expect(
        saved.packages.single.dataDate,
        DateTime.utc(2026, 10, 14, 17, 32, 49),
      );
      expect(saved.covering(almatyCenter, 1000), isNull);
      expect(calls, 0);
    },
  );

  test(
    'incomplete and tampered packages are rejected, not empty successful areas',
    () {
      final good = package();
      for (final change in <void Function(Map<String, dynamic>)>[
        (d) => d['sha256'] = 'wrong',
        (d) => d['id'] = '../escape',
        (d) => d['source_timestamp_utc'] = '2026-01-01T00:00:00Z',
        (d) => d['license'] = 'unknown',
        (d) => d['schema_version'] = 999,
        (d) => d['fetched_at_utc'] = '2026-10-14T18:00:00',
        (d) => d['bounds']['north'] = double.infinity,
      ]) {
        final data =
            jsonDecode(utf8.decode(good.encode())) as Map<String, dynamic>;
        change(data);
        expect(
          () => decodeRoadPackage((utf8.encode(jsonEncode(data)), false, true)),
          throwsA(
            anyOf(isA<FormatException>(), isA<JsonUnsupportedObjectError>()),
          ),
        );
      }
      final incomplete = osmFixture();
      (incomplete['elements'] as List).removeAt(0);
      expect(
        () => buildDownloadedRoadPackage((
          utf8.encode(jsonEncode(incomplete)),
          bounds,
          fetched,
        )),
        throwsFormatException,
      );
    },
  );

  test(
    'staging/corrupt replacement cannot destroy the previous complete revision',
    () async {
      final saved = store();
      await saved.install(package());
      saved.dispose();
      await File(
        '${dir.path}/interrupted.json.tmp',
      ).writeAsString('half-written');
      await File('${dir.path}/corrupt.json').writeAsString('{bad');
      final restarted = store();
      addTearDown(restarted.dispose);
      await restarted.load();
      expect(restarted.packages, hasLength(1));
      expect(restarted.covering(origin, 250), isNotNull);
      expect(restarted.warning, contains('повреждена'));
    },
  );

  test(
    'older valid package survives corrupt files and maintenance accounts for them',
    () async {
      final good = package();
      final goodFile = File('${dir.path}/${good.id}.json');
      await goodFile.writeAsBytes(good.encode());
      await goodFile.setLastModified(DateTime.utc(2020));
      for (var i = 0; i < 32; i++) {
        await File('${dir.path}/bad-$i.json').writeAsString('{bad');
      }
      final temp = File('${dir.path}/interrupted.json.tmp');
      await temp.writeAsString('partial');
      final other = File('${dir.path}/notes.txt');
      await other.writeAsString('keep');
      final saved = store();
      addTearDown(saved.dispose);
      await saved.load();
      expect(saved.covering(origin, 250), isNotNull);
      expect(
        saved.diagnostics.where((d) => d.issue == RoadFileIssue.unreadable),
        hasLength(32),
      );
      expect(
        saved.diagnostics.where((d) => d.issue == RoadFileIssue.temporary),
        hasLength(1),
      );
      expect(
        saved.diagnostics.where((d) => d.issue == RoadFileIssue.unrelated),
        hasLength(1),
      );
      expect(saved.usefulBytes, await goodFile.length());
      expect(saved.physicalBytes, await goodFile.length() + 32 * 4 + 7 + 4);
      await expectLater(
        saved.install(package(area: const RoadBounds(43, 76, 43.1, 76.1))),
        throwsA(isA<RoadStorageFull>()),
      );
      await saved.removeDiagnostic(
        saved.diagnostics.firstWhere((d) => d.issue == RoadFileIssue.temporary),
      );
      expect(await temp.exists(), isFalse);
      expect(await other.exists(), isTrue);
      expect(saved.physicalBytes, await goodFile.length() + 32 * 4 + 4);
    },
  );

  test(
    'keeps scanned areas until manual deletion; full store preserves every file',
    () async {
      final bytes = await File(
        'assets/offline/almaty-pilot.roads.json',
      ).readAsBytes();
      final saved = RoadPackageStore(
        directory: () async => dir,
        bundle: () async => bytes,
      );
      addTearDown(saved.dispose);
      for (var i = 0; i < RoadPackageStore.maxSavedAreas; i++) {
        await saved.install(
          package(area: RoadBounds(43.20 + i * .001, 76.9, 43.3, 77)),
        );
      }
      expect(saved.packages.where((p) => !p.bundled), hasLength(32));
      expect((await dir.list().toList()).whereType<File>(), hasLength(32));
      final oldest = saved.packages.firstWhere((p) => !p.bundled);
      await expectLater(
        saved.install(package(area: const RoadBounds(43, 76, 43.1, 76.1))),
        throwsA(isA<RoadStorageFull>()),
      );
      expect(saved.packages.contains(oldest), isTrue);
      expect((await dir.list().toList()).whereType<File>(), hasLength(32));
      await saved.install(package(area: oldest.bounds, day: 20));
      expect(saved.packages.where((p) => !p.bundled), hasLength(32));
      final bundle = saved.packages.firstWhere((p) => p.bundled);
      await saved.remove(bundle);
      expect(saved.packages.contains(bundle), isTrue);
      await saved.remove(saved.packages.firstWhere((p) => !p.bundled));
      expect((await dir.list().toList()).whereType<File>(), hasLength(31));
    },
  );

  test(
    'disk failure is explicit and does not retry another data source',
    () async {
      final file = File('${dir.path}/not-a-directory');
      await file.writeAsString('keep');
      final saved = RoadPackageStore(
        directory: () async => Directory(file.path),
        bundle: () async => null,
      );
      addTearDown(saved.dispose);
      var calls = 0;
      final services = HttpMapServices(
        roadStore: saved,
        client: MockClient((_) async {
          calls++;
          return http.Response(jsonEncode(datedSource()), 200);
        }),
      );
      addTearDown(services.close);
      await expectLater(
        services.intersections(origin, null, 250),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'storage')),
      );
      expect(calls, 1);
      expect(saved.packages, isEmpty);
      expect(await file.readAsString(), 'keep');
    },
  );
  test('local reads do not wait for an in-flight refresh', () async {
    final saved = store();
    await saved.install(package());
    addTearDown(saved.dispose);
    final reply = Completer<http.Response>();
    final services = HttpMapServices(
      roadStore: saved,
      client: MockClient((_) => reply.future),
    );
    addTearDown(services.close);
    final refresh = services.saveRoadArea(origin, 250);
    final local = await services
        .intersections(origin, null, 250)
        .timeout(const Duration(seconds: 2));
    expect(local, isNotEmpty);
    reply.complete(http.Response(jsonEncode(datedSource()), 200));
    await refresh;
  });
}
