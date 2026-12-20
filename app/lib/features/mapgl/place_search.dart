import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/config/env.dart';
import 'bounded_http.dart';
import 'journey_store.dart';
import 'map_contract.dart';
import 'map_services.dart';
import 'navigator_theme.dart';
import 'provider_usage.dart';
import 'search_area.dart';

export 'search_area.dart';


String placeSearchTitle(String mode) => switch (mode) {
  'origin' => 'Откуда поедем?',
  'destination' => 'Куда поедем?',
  'home' => 'Адрес дома',
  'work' => 'Адрес работы',
  'place' => 'Добавить место',
  _ => 'Поиск места',
};


class PlaceSearch {
  PlaceSearch({
    http.Client? client,
    String? key,
    this.localBaseUrl,
    ProviderUsagePolicy? usagePolicy,
  }) : _transport = BoundedHttp(client),
       _usagePolicy = usagePolicy ?? defaultProviderUsagePolicy,
       _key = key ?? Env.searchApiKey;
  final BoundedHttp _transport;
  final String _key;
  final String? localBaseUrl;
  bool get isLocal => localBaseUrl != null;
  String get sourceLabel => isLocal ? 'локальный поиск RouteOpt' : 'поиск 2GIS';
  String areaLabel(SearchArea area) => isLocal ? 'Пилот Алматы' : area.label;
  final ProviderUsagePolicy _usagePolicy;


  static const pageSize = 10;

  static String _coordinate(double value) =>
      double.parse(value.toStringAsFixed(6)).toString();



  Future<List<SavedPlace>> search(String text, {SearchArea? area}) async {
    final query = text.trim();
    if (query.isEmpty || query.length > 200) {
      throw const MapFailure('search_query');
    }
    if (isLocal) return _searchLocal(query);
    final scope = area ?? SearchArea.almaty;
    if (!scope.radiusM.isFinite || scope.radiusM <= 0) {
      throw const MapFailure('search_query');
    }
    if (_key.isEmpty) throw const MapFailure('search_key');
    if (!_usagePolicy.tryAcquire(ProviderCapability.search)) {
      throw const MapFailure('quota');
    }
    try {
      final response = await _transport.send(
        method: 'GET',
        uri: Uri.https('catalog.api.2gis.com', '/3.0/items', {
          'q': query,
          'point':
              '${_coordinate(scope.center.lon)},${_coordinate(scope.center.lat)}',
          'radius': '${scope.radiusM.round().clamp(1, 40000)}',
          'fields': 'items.point',
          'page_size': '$pageSize',
          'key': _key,
        }),
        maxBytes: 1024 * 1024,
        timeout: const Duration(seconds: 15),
        shouldReadBody: (status) => status == 200,
      );
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const MapFailure('search_access');
      }
      if (response.statusCode == 429) throw const MapFailure('quota');
      if (response.statusCode != 200) throw const MapFailure('network');
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map || data['meta'] is! Map) {
        throw const MapFailure('invalid_response');
      }
      final code = data['meta']['code'];
      if (code == 404) return [];
      if (code == 401 || code == 403) throw const MapFailure('search_access');
      if (code == 429) throw const MapFailure('quota');
      if (code != 200 ||
          data['result'] is! Map ||
          data['result']['items'] is! List) {
        throw const MapFailure('invalid_response');
      }
      final results = <SavedPlace>[];
      for (final item in (data['result']['items'] as List).take(pageSize)) {
        if (item is! Map || item['name'] is! String) {
          throw const MapFailure('invalid_response');
        }
        final point = GeoPoint.parse(item['point']);
        if (point == null) {
          continue;
        }
        final name = item['address_name'] is String
            ? '${item['name']} · ${item['address_name']}'
            : item['name'] as String;
        results.add(
          SavedPlace(name.length > 200 ? name.substring(0, 200) : name, point),
        );
      }
      return results;
    } on MapFailure {
      rethrow;
    } on TimeoutException {
      throw const MapFailure('timeout');
    } on BoundedHttpTooLarge {
      throw const MapFailure('invalid_response');
    } on FormatException {
      throw const MapFailure('invalid_response');
    } on SocketException {

      throw const MapFailure('offline');
    } catch (_) {
      throw const MapFailure('network');
    }
  }

  Future<List<SavedPlace>> _searchLocal(String query) async {
    if (query.length < 2 || query.length > 100) {
      throw const MapFailure('pilot_search_query');
    }
    final base = Uri.tryParse(localBaseUrl!);
    if (base == null ||
        !const {'http', 'https'}.contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const MapFailure('backend_config');
    }
    final prefix = base.path.endsWith('/') ? base.path : '${base.path}/';
    try {
      final response = await _transport.send(
        method: 'GET',
        uri: base.replace(
          path: '${prefix}api/v1/pilot/places',
          queryParameters: {'q': query, 'limit': '$pageSize'},
        ),
        maxBytes: 1024 * 1024,
        timeout: const Duration(seconds: 10),
        shouldReadBody: (status) => status == 200,
      );
      if (response.statusCode == 503) {
        throw const MapFailure('pilot_search_unavailable');
      }
      if (response.statusCode != 200) throw const MapFailure('backend_network');
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map || data['results'] is! List) {
        throw const FormatException('Invalid pilot search results');
      }
      return (data['results'] as List).take(pageSize).map((item) {
        if (item is! Map || item['name'] is! String) {
          throw const FormatException('Invalid pilot place');
        }
        final name = (item['name'] as String).trim();
        final point = GeoPoint.parse(item['location']);
        if (point == null || name.isEmpty || name.length > 200) {
          throw const FormatException('Invalid pilot place');
        }
        return SavedPlace(name, point);
      }).toList();
    } on MapFailure {
      rethrow;
    } on TimeoutException {
      throw const MapFailure('timeout');
    } on BoundedHttpTooLarge {
      throw const MapFailure('invalid_response');
    } on FormatException {
      throw const MapFailure('invalid_response');
    } on Exception {
      throw const MapFailure('backend_network');
    }
  }

  void close() => _transport.close();
}

class PlaceSearchSheet extends StatefulWidget {
  const PlaceSearchSheet({
    super.key,
    required this.search,
    required this.favorites,
    this.initialQuery = '',
    this.title = 'Поиск места',
    this.area,
  });
  final PlaceSearch search;
  final List<SavedPlace> favorites;
  final String initialQuery;


  final String title;


  final SearchArea Function()? area;
  @override
  State<PlaceSearchSheet> createState() => _PlaceSearchSheetState();
}

class _PlaceSearchSheetState extends State<PlaceSearchSheet> {
  late final _input = TextEditingController(text: widget.initialQuery);
  List<SavedPlace>? _results;


  String? _resultsQuery;
  SearchArea? _resultsArea;
  String? _error;
  bool _busy = false;
  int _epoch = 0;

  SearchArea get _area => widget.area?.call() ?? SearchArea.almaty;

  Future<void> _submit() async {
    final epoch = ++_epoch;
    final query = _input.text.trim();
    final area = _area;
    setState(() {
      _busy = true;
      _error = null;

      _results = null;
      _resultsQuery = null;
      _resultsArea = null;
    });
    try {
      final places = await widget.search.search(query, area: area);
      if (mounted && epoch == _epoch) {
        setState(() {
          _results = places;
          _resultsQuery = query;
          _resultsArea = area;
        });
      }
    } catch (e) {
      if (mounted && epoch == _epoch) {
        setState(
          () => _error = e is MapFailure
              ? e.message
              : const MapFailure('network').message,
        );
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  void _reset() => setState(() {
    _epoch++;
    _busy = false;
    _results = null;
    _resultsQuery = null;
    _resultsArea = null;
    _error = null;
  });

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SizedBox(
          height: (MediaQuery.sizeOf(context).height * .85 - keyboard).clamp(
            160.0,
            760.0,
          ),


          child: LayoutBuilder(
            builder: (context, box) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [


                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight),
                  child: NavigatorSheetHeader(
                    widget.title,
                    closeKey: const Key('close-place-search'),
                    closeTooltip: 'Закрыть поиск',
                    onClose: () => Navigator.pop(context),
                  ),
                ),
                Expanded(child: _body()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field() => ValueListenableBuilder<TextEditingValue>(
    valueListenable: _input,
    builder: (context, value, _) => TextField(
      controller: _input,
      autofocus: widget.initialQuery.isEmpty,
      maxLength: 200,


      buildCounter:
          (_, {required currentLength, required isFocused, maxLength}) => null,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _busy ? null : _submit(),
      onChanged: (_) => _reset(),
      decoration: InputDecoration(
        hintText: 'Адрес или место в Алматы',
        prefixIcon: const Icon(Icons.search, color: NavigatorColors.muted),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (value.text.isNotEmpty)
              IconButton(
                tooltip: 'Очистить',
                onPressed: () {
                  _input.clear();
                  _reset();
                },
                icon: const Icon(Icons.close, size: 20),
              ),
            IconButton(
              tooltip: 'Найти',
              onPressed: _busy ? null : _submit,
              icon: const Icon(Icons.arrow_forward),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _body() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
    children: [
      _field(),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => Navigator.pop(context, 'map'),
          icon: const Icon(Icons.map_outlined, size: 20),
          label: const Text('Выбрать на карте'),
        ),
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_error != null) NavigatorNotice(_error!, warning: true),
      const Divider(),
      if (_results?.isEmpty ?? false)
        NavigatorNotice(
          'Места не найдены по запросу «$_resultsQuery» (${widget.search.areaLabel(_resultsArea!)}). '
          'Уточните адрес или выберите точку на карте.',
        ),
      if (_results != null && _results!.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Результаты по запросу «$_resultsQuery»',
                key: const Key('place-results-heading'),
                style: const TextStyle(
                  color: NavigatorColors.muted,
                  fontSize: 13,
                ),
              ),
              Text(
                widget.search.areaLabel(_resultsArea!),
                key: const Key('place-results-area'),
                style: const TextStyle(
                  color: NavigatorColors.muted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      if (_results == null && widget.favorites.isNotEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'Избранные места',
            style: TextStyle(color: NavigatorColors.muted, fontSize: 13),
          ),
        ),
      for (final place in _results ?? widget.favorites)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          leading: const Icon(
            Icons.place_outlined,
            color: NavigatorColors.muted,
          ),
          trailing: const Icon(Icons.chevron_right, size: 20),
          title: Text(place.name),
          onTap: () => Navigator.pop(context, place),
        ),
      const SizedBox(height: 24),
      Text(

        '${widget.search.isLocal ? 'Локальный поиск RouteOpt' : 'Поиск 2GIS'} · только по нажатию «Найти» · ${widget.search.areaLabel(_area)}',
        key: const Key('place-search-area'),
        style: const TextStyle(color: NavigatorColors.muted, fontSize: 12),
      ),
    ],
  );
}
