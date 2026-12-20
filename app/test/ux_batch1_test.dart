
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/journey_pages.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';
import 'package:traffic_router/features/mapgl/place_search.dart';

import 'map_screen_test.dart' as h;
import 'ux07_active_trip_test.dart' show activeTrip;


class PrefsStore extends JourneyStore {
  PrefsStore({this.failWrites = false});
  final bool failWrites;
  @override
  Future<void> load() async {}
  @override
  Future<void> savePlace(SavedPlace place) async {
    favorites.insert(0, place);
    storageError = failWrites ? 'Сохранение не удалось.' : null;
    notifyListeners();
  }

  @override
  Future<void> removePlace(SavedPlace place) async {
    favorites.remove(place);
    notifyListeners();
  }

  @override
  Future<void> preferences({String? driverName, bool? circle}) async {
    if (driverName != null) name = driverName;
    storageError = failWrites ? 'Сохранение не удалось.' : null;
    notifyListeners();
  }
}

class FakeSearch extends PlaceSearch {
  final answers = <Completer<List<SavedPlace>>>[];
  final queries = <String>[];
  final areas = <SearchArea?>[];
  @override
  Future<List<SavedPlace>> search(String text, {SearchArea? area}) {
    queries.add(text);
    areas.add(area);
    final answer = Completer<List<SavedPlace>>();
    answers.add(answer);
    return answer.future;
  }
}

Future<PrefsStore> profile(WidgetTester tester, {bool fail = false}) async {
  final store = PrefsStore(failWrites: fail);
  addTearDown(store.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: NavigatorColors.theme,
      home: Scaffold(
        body: JourneyProfile(
          store: store,
          onOpenPlace: (_) {},
          onAddPlace: (_) {},
        ),
      ),
    ),
  );
  return store;
}

void main() {
  group('UX13 independent statuses', () {
    testWidgets('background GPS fixes never erase a route error', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.completeError(
        const MapFailure('no_route'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Автомобильный маршрут не найден.'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        harness.location.updates.add(h.fix());
        await tester.pump();
      }
      expect(find.text('Автомобильный маршрут не найден.'), findsOneWidget);
    });

    testWidgets('a scan error survives fixes at the same position', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      harness.services.finds.single.completeError(const MapFailure('busy'));
      await tester.pumpAndSettle();
      harness.location.updates.add(h.fix());
      await tester.pump();
      expect(
        find.textContaining('Источники дорожных данных временно недоступны'),
        findsOneWidget,
      );
    });

    testWidgets('a request abandoned by movement does not keep progress text', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      await tester.pump();
      expect(find.text('Строим автомобильный маршрут…'), findsOneWidget);
      harness.location.updates.add(
        h.fix(point: const GeoPoint(lat: 43.2386, lon: 76.944)),
      );
      await tester.pump();
      expect(find.text('Строим автомобильный маршрут…'), findsNothing);
      expect(find.textContaining('Расчёт маршрута прерван'), findsOneWidget);

      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 100, 30),
      );
      await tester.pumpAndSettle();
      expect(harness.map!.geometry, isEmpty);
    });

    testWidgets('GPS problems are a separate note, not the operation status', (
      tester,
    ) async {
      await h.launch(tester, failure: const LocationFailure('denied_forever'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('location-note')), findsOneWidget);
      expect(find.text('Настройки GPS'), findsOneWidget);
    });
  });

  testWidgets('UX14 a late scan result does not open over another tab', (
    tester,
  ) async {
    final harness = await h.launch(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Перекрёстки рядом'));
    await tester.pump();


    await tester.tap(find.byKey(const Key('navigator-tab-3')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    harness.services.finds.single.complete([h.junction]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(find.text('Ваши места и настройки поездок'), findsOneWidget);
    await tester.tap(find.byKey(const Key('navigator-tab-0')));
    await tester.pumpAndSettle();
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(harness.map!.intersections, hasLength(1));
    await tester.ensureVisible(find.text('Схемы'));
    await tester.tap(find.text('Схемы'));
    await tester.pumpAndSettle();
    expect(find.text('Перекрёстки рядом'), findsWidgets);
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);
  });

  testWidgets('UX26 hiding junctions clears markers and keeps the route', (
    tester,
  ) async {
    final harness = await h.launch(tester);
    await tester.pumpAndSettle();
    await harness.routeTo(tester, h.target);
    harness.services.routes.single.complete(
      const CarRoute([h.start, h.target], 1200, 180),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Перекрёстки рядом'));
    await tester.pump();
    harness.services.finds.single.complete([h.junction]);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Закрыть схемы'));
    await tester.pumpAndSettle();
    expect(harness.map!.intersections, hasLength(1));
    await tester.ensureVisible(find.text('Скрыть перекрёстки'));
    await tester.tap(find.text('Скрыть перекрёстки'));
    await tester.pumpAndSettle();
    expect(harness.map!.intersections, isEmpty);
    expect(harness.map!.geometry, [h.start, h.target]);
    expect(find.textContaining('Сохранённые данные областей'), findsOneWidget);
  });

  group('UX17 names are validated and saved before success', () {
    testWidgets('blank name cannot be saved; saved name is confirmed', (
      tester,
    ) async {
      final store = await profile(tester);
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Редактировать профиль'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      FilledButton save() =>
          tester.widget(find.byKey(const Key('name-dialog-save')));
      expect(save().onPressed, isNull);
      expect(find.text('Введите хотя бы один символ'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  Анна ');
      await tester.pump();
      await tester.tap(find.byKey(const Key('name-dialog-save')));
      await tester.pumpAndSettle();
      expect(store.name, 'Анна');
      expect(find.text('Имя сохранено на устройстве.'), findsOneWidget);
    });

    testWidgets('a failed write is reported instead of success', (
      tester,
    ) async {
      await profile(tester, fail: true);
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Редактировать профиль'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Анна');
      await tester.tap(find.byKey(const Key('name-dialog-save')));
      await tester.pumpAndSettle();
      expect(find.text('Имя сохранено на устройстве.'), findsNothing);
      expect(find.text('Сохранение не удалось.'), findsWidgets);
    });
  });

  testWidgets('UX18 favorites filter has no-match, clear and resets on exit', (
    tester,
  ) async {
    final store = await profile(tester);
    store.favorites.add(const SavedPlace('Офис', h.target));
    await tester.tap(find.text('Избранные места'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('favorites-filter')), 'дача');
    await tester.pump();
    expect(find.byKey(const Key('favorites-no-match')), findsOneWidget);
    expect(find.text('Офис'), findsNothing);
    await tester.tap(find.text('Сбросить поиск'));
    await tester.pump();
    expect(find.text('Офис'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('favorites-filter')), 'дача');
    await tester.pump();
    await tester.tap(find.byTooltip('Назад в профиль'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Избранные места'));
    await tester.pumpAndSettle();

    expect(find.text('Офис'), findsOneWidget);
    expect(find.byKey(const Key('favorites-no-match')), findsNothing);
  });

  testWidgets('UX19 address removal names the place and defaults to keep', (
    tester,
  ) async {
    final store = await profile(tester);
    store.favorites.add(const SavedPlace('Офис', h.target));
    await tester.tap(find.text('Избранные места'));
    await tester.pumpAndSettle();
    Future<void> askRemoval() async {
      await tester.tap(find.byTooltip('Действия с адресом'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить адрес'));
      await tester.pumpAndSettle();
      expect(find.textContaining('«Офис»'), findsOneWidget);
    }

    await askRemoval();
    await tester.tap(find.text('Оставить'));
    await tester.pumpAndSettle();
    expect(store.favorites, hasLength(1));
    await askRemoval();
    await tester.tap(find.byKey(const Key('confirm-removal')));
    await tester.pumpAndSettle();
    expect(store.favorites, isEmpty);
  });

  testWidgets(
    'UX25 settings contain no lookalike controls for missing features',
    (tester) async {
      await profile(tester);
      expect(find.byIcon(Icons.lock_outline), findsNothing);
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline), findsNothing);
      expect(find.text('Язык приложения'), findsNothing);
      expect(find.text('Голосовые подсказки'), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings-not-implemented')),
        120,
      );
      expect(find.textContaining('голосовых подсказок'), findsOneWidget);
    },
  );

  group('UX21 system Back hierarchy', () {
    testWidgets('profile inner page → profile → map tab', (tester) async {
      await h.launch(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('Редактировать профиль'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Редактировать профиль'), findsNothing);
      expect(find.text('Избранные места'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map-journey-panel')), findsOneWidget);
      expect(find.text('Ваши места и настройки поездок'), findsNothing);
    });

    testWidgets('Back during an active trip keeps the trip', (tester) async {
      final harness = await activeTrip(tester);
      await tester.tap(find.byKey(const Key('navigator-tab-0')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.textContaining('Поездка продолжается'), findsOneWidget);
      expect(find.text('Завершить поездку'), findsOneWidget);
      expect(harness.map!.geometry, [h.start, h.target]);
    });
  });

  testWidgets('UX22 collapsed panel keeps summary and trip action', (
    tester,
  ) async {
    final harness = await h.launch(tester);
    await tester.pumpAndSettle();
    await harness.routeTo(tester, h.target);
    harness.services.routes.single.complete(
      const CarRoute([h.start, h.target], 1200, 180),
    );
    await tester.pumpAndSettle();
    expect(find.text('Радиус: 250 м'), findsOneWidget);
    await tester.tap(find.byTooltip('Свернуть панель'));
    await tester.pumpAndSettle();
    expect(find.text('Радиус: 250 м'), findsNothing);
    expect(find.text('3 мин · 1.2 км · оценка 2GIS'), findsOneWidget);
    expect(find.text('Поехать'), findsOneWidget);
    await tester.tap(find.byTooltip('Развернуть панель'));
    await tester.pumpAndSettle();
    expect(find.text('Радиус: 250 м'), findsOneWidget);
    expect(harness.map!.geometry, [h.start, h.target]);
  });

  testWidgets('UX22 pick instruction cannot be collapsed away', (tester) async {
    await h.launch(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Куда едем?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выбрать на карте'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('map-pick-instruction')), findsOneWidget);
    expect(find.byTooltip('Свернуть панель'), findsNothing);
  });

  group('UX10/UX23 search sheet', () {
    Future<FakeSearch> openSheet(WidgetTester tester) async {
      final search = FakeSearch();
      await tester.pumpWidget(
        MaterialApp(
          theme: NavigatorColors.theme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showModalBottomSheet<Object>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) =>
                        PlaceSearchSheet(search: search, favorites: const []),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return search;
    }

    testWidgets('a visible X closes the search', (tester) async {
      await openSheet(tester);
      expect(find.byTooltip('Закрыть поиск').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Закрыть поиск'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaceSearchSheet), findsNothing);
    });

    testWidgets('previous results are never shown as the new answer', (
      tester,
    ) async {
      final search = await openSheet(tester);
      await tester.enterText(find.byType(TextField), 'АЗС');
      await tester.tap(find.byTooltip('Найти'));
      await tester.pump();
      search.answers.single.complete([const SavedPlace('Sinooil', h.target)]);
      await tester.pumpAndSettle();
      expect(find.text('Результаты по запросу «АЗС»'), findsOneWidget);
      expect(find.text('Sinooil'), findsOneWidget);

      await tester.tap(find.byTooltip('Найти'));
      await tester.pump();
      expect(find.text('Sinooil'), findsNothing);
      search.answers.last.completeError(const MapFailure('timeout'));
      await tester.pumpAndSettle();
      expect(find.text('Sinooil'), findsNothing);
      expect(
        find.text('Сервис не ответил вовремя. Повторите запрос.'),
        findsOneWidget,
      );
    });

    testWidgets('field clear button empties the query', (tester) async {
      await openSheet(tester);
      await tester.enterText(find.byType(TextField), 'Кафе');
      await tester.pump();
      await tester.tap(find.byTooltip('Очистить'));
      await tester.pump();
      expect(find.text('Кафе'), findsNothing);
      expect(find.byTooltip('Очистить'), findsNothing);
    });
  });
}
