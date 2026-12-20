import 'package:flutter/material.dart';

import 'journey_store.dart';
import 'map_contract.dart';
import 'map_services.dart';
import 'navigator_theme.dart';
import 'search_area.dart';



class CategorySearch {
  CategorySearch({
    required this.category,
    required this.area,
    required this.generation,
  }) : loading = true,
       results = const [],
       points = const [],
       failure = null,
       moved = false,
       changingArea = false,
       retryBlocked = false;

  const CategorySearch._({
    required this.category,
    required this.area,
    required this.generation,
    required this.loading,
    required this.results,
    required this.points,
    required this.failure,
    required this.moved,
    required this.changingArea,
    required this.retryBlocked,
  });

  final SearchCategory category;
  final SearchArea area;
  final int generation;
  final bool loading;
  final List<SavedPlace> results;



  final List<GeoPoint> points;


  final String? failure;


  final bool moved;


  final bool changingArea;


  final bool retryBlocked;

  CategorySearch copyWith({
    bool? loading,
    List<SavedPlace>? results,
    String? failure,
    bool? moved,
    bool? changingArea,
    bool? retryBlocked,
  }) => CategorySearch._(
    category: category,
    area: area,
    generation: generation,
    loading: loading ?? this.loading,
    results: results ?? this.results,
    points: results == null ? points : [for (final p in results) p.point],
    failure: failure ?? this.failure,
    moved: moved ?? this.moved,
    changingArea: changingArea ?? this.changingArea,
    retryBlocked: retryBlocked ?? this.retryBlocked,
  );
}





class CategoryResultsPanel extends StatelessWidget {
  const CategoryResultsPanel({
    super.key,
    required this.search,
    required this.onClose,
    required this.onRetry,
    required this.onSearchHere,
    required this.onChangeArea,
    required this.onSearchCity,
    required this.onOpen,
    required this.onOpenSaved,
    this.saved = const [],
  });

  final CategorySearch search;
  final VoidCallback onClose, onRetry, onSearchHere, onChangeArea, onSearchCity;
  final ValueChanged<int> onOpen;
  final ValueChanged<SavedPlace> onOpenSaved;


  final List<SavedPlace> saved;

  String get _caption {
    final query = 'По запросу «${search.category.query}»';
    if (search.loading) return '$query · ищем…';
    if (search.failure != null) return query;
    final n = search.results.length;
    if (n == 0) return '$query · ничего не найдено';
    return '$query · ${n == 1 ? 'показано 1 место' : 'показаны первые $n'}';
  }

  static const _muted = TextStyle(fontSize: 12, color: NavigatorColors.muted);



  static Widget header(CategorySearch search, VoidCallback onClose) =>
      NavigatorSheetHeader(
        search.category.label,
        closeKey: const Key('close-category'),
        closeTooltip: 'Закрыть результаты',
        onClose: onClose,
        padding: EdgeInsets.zero,
        compact: true,
      );

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('category-results'),
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        _caption,
        key: const Key('category-caption'),
        style: const TextStyle(fontSize: 13),
      ),
      Text(search.area.label, key: const Key('category-area'), style: _muted),
      if (search.moved)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('category-search-here'),
            onPressed: onSearchHere,
            icon: const Icon(Icons.travel_explore, size: 18),
            label: const Text('Искать здесь'),
          ),
        ),
      const SizedBox(height: 8),
      ..._body(),
      const SizedBox(height: 8),
      const Text(
        'Каталог 2GIS · текстовый запрос, не полный список',
        style: _muted,
      ),
    ],
  );

  List<Widget> _body() {
    if (search.loading) {
      return [
        const LinearProgressIndicator(),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('category-cancel'),
            onPressed: onClose,
            child: const Text('Отменить поиск'),
          ),
        ),
      ];
    }
    final failure = search.failure;
    if (failure != null) return _failure(failure);
    if (search.results.isEmpty) return _empty();
    return [
      for (final (index, place) in search.results.indexed)
        InkWell(
          key: Key('category-result-$index'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => onOpen(index),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [

                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: NavigatorColors.destination),
                    ),
                    child: Text(
                      '${index + 1}',
                      style: const TextStyle(
                        color: NavigatorColors.destination,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      place.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 20),
                ],
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _empty() => [
    NavigatorNotice(
      'Ничего не найдено по запросу «${search.category.query}» '
      '(${search.area.label}).',
    ),
    if (!search.changingArea)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: const Key('category-change-area'),
          onPressed: onChangeArea,
          child: const Text('Изменить область'),
        ),
      )
    else ...[
      const Text(
        'Сдвиньте или отдалите карту, затем нажмите «Искать здесь».',
        key: Key('category-area-hint'),
      ),
      if (search.area.basis != SearchAreaBasis.almaty)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('category-search-city'),
            onPressed: onSearchCity,
            child: const Text('Искать по всему Алматы'),
          ),
        ),
    ],
  ];

  List<Widget> _failure(String code) {
    final message = MapFailure(code).message;

    if (code == 'search_access' || code == 'search_key') {
      return [NavigatorNotice(message, warning: true)];
    }
    final retry = Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const Key('category-retry'),
        onPressed: search.retryBlocked ? null : onRetry,
        icon: const Icon(Icons.refresh, size: 18),
        label: const Text('Повторить'),
      ),
    );
    if (code == 'quota') {
      return [
        NavigatorNotice(
          search.retryBlocked
              ? '$message Повторить можно через минуту.'
              : message,
          warning: true,
        ),
        retry,
      ];
    }
    return [
      NavigatorNotice(message, warning: true),
      retry,
      if (code == 'offline' && saved.isNotEmpty) ...[
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Сохранённые места на устройстве', style: _muted),
        ),
        for (final (index, place) in saved.indexed)
          ListTile(
            key: Key('category-saved-$index'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.bookmark_border),
            title: Text(
              place.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => onOpenSaved(place),
          ),
      ],
    ];
  }
}
