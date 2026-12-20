import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'navigator_theme.dart';
import 'search_area.dart';

class MapDashboard extends StatefulWidget {
  const MapDashboard({
    super.key,
    required this.map,
    required this.search,
    required this.home,
    required this.work,
    required this.category,
    required this.nearby,
    required this.locate,
    required this.zoom,
    required this.follow,
    required this.following,
    required this.finding,
    required this.locating,
    required this.junctionCount,
    required this.bottom,
    this.action,
    this.loading,
    this.mapError,
    this.mapOptions,
    this.showProviderControls = true,
    this.summary = '',
    this.notes = const [],
    this.collapsedActions = const [],
    this.collapsible = true,
    this.activeCategory,
    this.scrollId,
    this.header,
  });
  final Widget map, bottom;
  final Widget? action;
  final Widget? loading;
  final Widget? mapOptions;
  final bool showProviderControls;
  final VoidCallback search, home, work, nearby, locate, follow;



  final ValueChanged<SearchCategory> category;


  final String? activeCategory;



  final String? scrollId;


  final Widget? header;
  final ValueChanged<double> zoom;
  final bool following, finding, locating;
  final int junctionCount;
  final String? mapError;


  final String summary;



  final List<({String text, bool warning})> notes;


  final List<Widget> collapsedActions;



  final bool collapsible;
  @override
  State<MapDashboard> createState() => MapDashboardState();
}

class MapDashboardState extends State<MapDashboard> {
  bool _collapsed = false;
  final _searchArea = GlobalKey(), _controlsArea = GlobalKey();
  final _panelArea = GlobalKey(), _journeyPanel = GlobalKey();



  double? _panelExtent;

  void _measurePanel() {
    if (!mounted) return;
    final box = _journeyPanel.currentContext?.findRenderObject();
    final extent = box is RenderBox && box.hasSize ? box.size.height : null;
    final previous = _panelExtent;
    if (extent == previous) return;
    if (extent != null && previous != null && (extent - previous).abs() < .5) {
      return;
    }
    setState(() => _panelExtent = extent);
  }


  static const fallbackInsets = EdgeInsets.fromLTRB(16, 172, 88, 320);






  EdgeInsets coveredInsets({double margin = 16}) {
    final root = context.findRenderObject();
    if (root is! RenderBox || !root.hasSize) return fallbackInsets;
    final size = root.size;
    if (size.width <= 0 || size.height <= 0) return fallbackInsets;

    final options = <List<double>>[];
    for (final key in [_searchArea, _controlsArea, _panelArea]) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final rect = box.localToGlobal(Offset.zero, ancestor: root) & box.size;
      options.add([
        math.max(0.0, rect.bottom),
        math.max(0.0, size.height - rect.top),
        math.max(0.0, rect.right),
        math.max(0.0, size.width - rect.left),
      ]);
    }
    var best = const [0.0, 0.0, 0.0, 0.0];
    var bestArea = -1.0;

    void search(int index, List<double> sides) {
      if (index == options.length) {
        final area =
            math.max(0.0, size.width - sides[2] - sides[3]) *
            math.max(0.0, size.height - sides[0] - sides[1]);
        if (area > bestArea) {
          bestArea = area;
          best = List.of(sides);
        }
        return;
      }
      for (var side = 0; side < 4; side++) {
        final next = List.of(sides);
        next[side] = math.max(next[side], options[index][side]);
        search(index + 1, next);
      }
    }

    search(0, const [0.0, 0.0, 0.0, 0.0]);
    return EdgeInsets.fromLTRB(
      best[2] + margin,
      best[0] + margin,
      best[3] + margin,
      best[1] + margin,
    );
  }

  @override
  Widget build(BuildContext context) => _layout(context, widget);



  Widget _toggle(bool collapsed) => NavigatorPanel(
    floating: true,
    padding: EdgeInsets.zero,
    child: IconButton(
      key: const Key('toggle-journey-panel'),
      tooltip: collapsed ? 'Развернуть панель' : 'Свернуть панель',
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: () => setState(() => _collapsed = !_collapsed),
      icon: Icon(collapsed ? Icons.expand_less : Icons.expand_more),
    ),
  );



  Widget _collapsedContent(MapDashboard w) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        w.summary,
        key: const Key('journey-panel-summary'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      for (final note in w.notes)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            note.text,
            key: const Key('journey-panel-note'),
            style: TextStyle(
              fontSize: 13,
              height: 1.35,
              color: note.warning
                  ? NavigatorColors.warning
                  : NavigatorColors.muted,
            ),
          ),
        ),
      if (w.collapsedActions.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(spacing: 4, children: w.collapsedActions),
        ),
    ],
  );

  Widget _panelBody(MapDashboard w, bool compact, bool collapsed) =>
      LayoutBuilder(
        builder: (context, box) {
          final gap = collapsed ? 8.0 : 12.0;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [

              if (!collapsed && w.header != null)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: box.hasBoundedHeight
                        ? box.maxHeight
                        : double.infinity,
                  ),
                  child: w.header!,
                ),

              Flexible(
                child: SingleChildScrollView(
                  key: w.scrollId == null || collapsed
                      ? ValueKey(collapsed)
                      : PageStorageKey<String>('journey-panel-${w.scrollId}'),
                  child: collapsed
                      ? _collapsedContent(w)
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (compact && w.loading != null) w.loading!,
                            w.bottom,
                          ],
                        ),
                ),
              ),
              if (w.action != null) ...[
                SizedBox(height: gap),


                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: box.hasBoundedHeight
                        ? math.max(0.0, box.maxHeight - gap)
                        : double.infinity,
                  ),
                  child: w.action!,
                ),
              ],
            ],
          );
        },
      );

  Widget _layout(BuildContext context, MapDashboard w) => LayoutBuilder(
    builder: (context, size) {
      final action = w.action, loading = w.loading, mapOptions = w.mapOptions;
      final search = w.search, home = w.home, work = w.work;
      final category = w.category, nearby = w.nearby, locate = w.locate;
      final zoom = w.zoom, follow = w.follow, following = w.following;
      final finding = w.finding, locating = w.locating;
      final junctionCount = w.junctionCount, map = w.map;
      final wide = size.maxWidth > 600;
      final compact = size.maxWidth >= 480 && size.maxHeight < 420;

      final canCollapse = w.collapsible && !compact;
      final collapsed = _collapsed && canCollapse;
      final sideWidth = (size.maxWidth * .48).clamp(240.0, 400.0);
      final controlsTop = MediaQuery.textScalerOf(context).scale(18) > 24
          ? 172.0
          : 148.0;
      final panelLimit = wide
          ? size.maxHeight
          : (size.maxHeight - controlsTop - 184).clamp(160.0, double.infinity);
      final fullHeight = (size.maxHeight * (action == null ? .43 : .52)).clamp(
        160.0,
        panelLimit,
      );


      final panelHeight = fullHeight;


      final panelUsed = math.min(_panelExtent ?? panelHeight, panelHeight);
      WidgetsBinding.instance.addPostFrameCallback((_) => _measurePanel());
      final railHeight =
          (wide
                  ? size.maxHeight - controlsTop - 16
                  : size.maxHeight - panelUsed - controlsTop - 32)
              .clamp(48.0, 280.0);
      return Stack(
        children: [
          Positioned.fill(child: map),
          Positioned(
            top: 12,
            left: 16,
            right: compact ? sideWidth + 32 : 16,
            child: NavigatorPanel(
              key: const Key('map-search-panel'),
              floating: true,
              padding: EdgeInsets.zero,
              child: Column(
                key: _searchArea,
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: search,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.search,
                            color: NavigatorColors.accent,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Куда едем?',
                              style: TextStyle(
                                fontSize: compact ? 16 : 18,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (!compact &&
                              size.maxWidth >= 360 &&
                              MediaQuery.textScalerOf(context).scale(18) <= 22)
                            const Text(
                              'Алматы',
                              style: TextStyle(
                                fontSize: 12,
                                color: NavigatorColors.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _Shortcut(Icons.home_outlined, 'Дом', home),
                        _Shortcut(Icons.work_outline, 'Работа', work),
                        if (w.showProviderControls)
                          for (final c in searchCategories)
                            _Shortcut(
                              _categoryIcons[c.label] ?? Icons.search,
                              c.label,
                              () => category(c),
                              selected: w.activeCategory == c.label,
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: compact ? 16 : null,
            right: compact ? sideWidth + 32 : 16,
            top: compact ? null : controlsTop,
            bottom: compact ? 16 : null,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: compact ? 56 : railHeight),
              child: NavigatorPanel(
                key: const Key('map-controls'),
                floating: true,
                padding: const EdgeInsets.all(4),
                child: SingleChildScrollView(
                  key: _controlsArea,
                  scrollDirection: compact ? Axis.horizontal : Axis.vertical,
                  child: Flex(
                    direction: compact ? Axis.horizontal : Axis.vertical,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (w.showProviderControls)
                        Badge(
                          isLabelVisible: junctionCount > 0,
                          label: Text('$junctionCount'),
                          backgroundColor: NavigatorColors.accent,
                          textColor: NavigatorColors.surface,
                          child: _MapButton(
                            'Перекрёстки рядом',
                            Icons.alt_route,
                            finding ? null : nearby,
                            highlighted: true,
                          ),
                        ),
                      _MapButton(
                        'Моя геопозиция',
                        Icons.my_location,
                        locating ? null : locate,
                      ),
                      _MapButton(
                        'Следовать за GPS',
                        following
                            ? Icons.navigation
                            : Icons.navigation_outlined,
                        follow,
                        highlighted: following,
                      ),
                      if (!compact)
                        const SizedBox(width: 24, child: Divider(height: 8)),
                      _MapButton('Приблизить карту', Icons.add, () => zoom(1)),
                      _MapButton(
                        'Отдалить карту',
                        Icons.remove,
                        () => zoom(-1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (loading != null && !compact)
            Positioned(top: controlsTop, left: 16, right: 88, child: loading),
          if (mapOptions != null)
            Positioned(
              top: loading == null ? controlsTop : controlsTop + 104,
              left: 16,
              right: 88,
              child: mapOptions,
            ),
          Positioned(
            left: compact ? size.maxWidth - sideWidth - 16 : 16,
            right: compact
                ? 16
                : wide
                ? size.maxWidth - 456
                : 16,
            bottom: 16,
            child: ConstrainedBox(
              constraints: BoxConstraints(

                maxHeight: compact
                    ? size.maxHeight - 32
                    : panelHeight + (canCollapse ? 56 : 0),
              ),
              child: Column(
                key: _panelArea,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (canCollapse) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _toggle(collapsed),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Flexible(
                    child: KeyedSubtree(
                      key: _journeyPanel,
                      child: NavigatorPanel(
                        key: const Key('map-journey-panel'),
                        floating: true,
                        padding: const EdgeInsets.all(16),
                        child: _panelBody(w, compact, collapsed),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

const _categoryIcons = {
  'АЗС': Icons.local_gas_station_outlined,
  'Еда': Icons.restaurant_outlined,
  'Парковки': Icons.local_parking,
};

class _Shortcut extends StatelessWidget {
  const _Shortcut(this.icon, this.label, this.onTap, {this.selected = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  @override
  Widget build(BuildContext context) => Semantics(
    key: Key('shortcut-$label'),
    button: true,
    selected: selected,
    child: Material(
      color: selected ? NavigatorColors.accentSurface : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? NavigatorColors.accent : null,
              ),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
    ),
  );
}

class _MapButton extends StatelessWidget {
  const _MapButton(
    this.label,
    this.icon,
    this.onTap, {
    this.highlighted = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool highlighted;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onTap,
    style: IconButton.styleFrom(
      backgroundColor: highlighted
          ? NavigatorColors.accentSurface
          : Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      minimumSize: const Size(48, 48),
    ),
    icon: Icon(
      icon,
      size: 24,
      color: onTap == null
          ? NavigatorColors.border
          : highlighted
          ? NavigatorColors.accent
          : NavigatorColors.text,
    ),
  );
}
