import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/provider_usage.dart';
import 'package:traffic_router/features/mapgl/place_search.dart';

void main() {
  testWidgets('local result is labelled and selected with its coordinates', (
    tester,
  ) async {
    final search = PlaceSearch(
      localBaseUrl: 'http://routeopt.test/proxy',
      key: '',
      client: MockClient((request) async {
        expect(request.url.host, 'routeopt.test');
        expect(request.url.path, '/proxy/api/v1/pilot/places');
        expect(request.url.queryParameters, {'q': 'Сатпаева', 'limit': '10'});
        return http.Response(
          jsonEncode({
            'results': [
              {
                'name': 'улица Сатпаева',
                'location': {'lat': 43.238, 'lon': 76.945},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(search.close);
    SavedPlace? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await showModalBottomSheet<SavedPlace>(
                  context: context,
                  builder: (_) =>
                      PlaceSearchSheet(search: search, favorites: const []),
                );
              },
              child: const Text('Открыть поиск'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть поиск'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Сатпаева');
    await tester.tap(find.byTooltip('Найти'));
    await tester.pumpAndSettle();
    expect(find.text('Пилот Алматы'), findsOneWidget);
    await tester.ensureVisible(find.text('улица Сатпаева'));
    await tester.tap(find.text('улица Сатпаева'));
    await tester.pumpAndSettle();
    expect(selected!.point.toJson(), {'lat': 43.238, 'lon': 76.945});
  });

  test(
    'unconfigured local index reports an error without provider fallback',
    () async {
      var calls = 0;
      final search = PlaceSearch(
        localBaseUrl: 'http://routeopt.test',
        client: MockClient((request) async {
          calls++;
          expect(request.url.host, 'routeopt.test');
          return http.Response('{}', 503);
        }),
      );
      addTearDown(search.close);
      await expectLater(
        search.search('Сатпаева'),
        throwsA(
          isA<MapFailure>().having(
            (error) => error.code,
            'code',
            'pilot_search_unavailable',
          ),
        ),
      );
      expect(calls, 1);
    },
  );

  test(
    'explicit search uses Almaty bounds and geographic results; local request cap',
    () async {
      var calls = 0;
      final service = PlaceSearch(
        usagePolicy: LocalProviderUsagePolicy(),
        key: 'sanitized-key',
        client: MockClient((request) async {
          calls++;
          expect(request.url.scheme, 'https');
          expect(request.url.host, 'catalog.api.2gis.com');
          expect(request.url.queryParameters['q'], 'Абая');
          expect(request.url.queryParameters['point'], '76.9455,43.23825');
          expect(request.url.queryParameters['page_size'], '10');
          return http.Response(
            jsonEncode({
              'meta': {'code': 200},
              'result': {
                'items': [
                  {
                    'name': 'Адрес',
                    'point': {'lat': 43.2, 'lon': 76.9},
                  },
                  {'name': 'Без координат'},
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(service.close);
      expect((await service.search(' Абая ')).single.point.toJson(), {
        'lat': 43.2,
        'lon': 76.9,
      });
      for (var i = 1; i < 5; i++) {
        await service.search('Абая');
      }
      await expectLater(
        service.search('Абая'),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'quota')),
      );
      expect(calls, 5);
    },
  );
  test('oversized search body maps to invalid response', () async {
    final service = PlaceSearch(
      usagePolicy: LocalProviderUsagePolicy(),
      key: 'fixture',
      client: MockClient(
        (_) async => http.Response('x' * (1024 * 1024 + 1), 200),
      ),
    );
    addTearDown(service.close);
    await expectLater(
      service.search('Адрес'),
      throwsA(
        isA<MapFailure>().having((e) => e.code, 'code', 'invalid_response'),
      ),
    );
  });
  test(
    'access and malformed search replies stay explicit and sanitized',
    () async {
      for (final response in [
        http.Response('private upstream key=secret', 403),
        http.Response('{}', 200),
      ]) {
        final service = PlaceSearch(
          usagePolicy: LocalProviderUsagePolicy(),
          key: 'fixture',
          client: MockClient((_) async => response),
        );
        await expectLater(
          service.search('Адрес'),
          throwsA(
            isA<MapFailure>().having(
              (e) => e.message,
              'message',
              isNot(contains('secret')),
            ),
          ),
        );
        service.close();
      }
      final service = PlaceSearch(
        usagePolicy: LocalProviderUsagePolicy(),
        key: '',
      );
      addTearDown(service.close);
      await expectLater(
        service.search('Адрес'),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'search_key')),
      );
    },
  );
}
