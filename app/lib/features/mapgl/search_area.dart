import 'dart:math' as math;

import 'map_contract.dart';




class SearchCategory {
  const SearchCategory(this.label, this.query);
  final String label, query;
}

const searchCategories = [
  SearchCategory('АЗС', 'АЗС'),
  SearchCategory('Еда', 'Еда'),
  SearchCategory('Парковки', 'Парковки'),
];


enum SearchAreaBasis { visibleMap, nearYou, almaty }



const categoryNearRadiusM = 3000.0;


const textSearchRadiusM = 30000.0;

const _minRadiusM = 300.0, _maxRadiusM = 30000.0;




class SearchArea {
  const SearchArea(this.basis, this.center, this.radiusM);



  static const almaty = SearchArea(
    SearchAreaBasis.almaty,
    almatyCenter,
    textSearchRadiusM,
  );



  factory SearchArea.nearYou(GeoPoint fix, double radiusM) =>
      SearchArea(SearchAreaBasis.nearYou, _round(fix, 3), radiusM);




  factory SearchArea.visible(MapCamera camera, {double shortSidePx = 360}) {
    final c = camera.center;
    double radius;
    if (camera.bounds.length == 2) {
      final sw = camera.bounds[0], ne = camera.bounds[1];
      final width = GeoPoint(
        lat: c.lat,
        lon: sw.lon,
      ).distanceTo(GeoPoint(lat: c.lat, lon: ne.lon));
      final height = GeoPoint(
        lat: sw.lat,
        lon: c.lon,
      ).distanceTo(GeoPoint(lat: ne.lat, lon: c.lon));
      radius = math.min(width, height) / 2;
    } else {
      final metersPerPx =
          156543.03392 *
          math.cos(c.lat * math.pi / 180) /
          math.pow(2, camera.zoom);
      radius = metersPerPx * shortSidePx / 2;
    }
    final clamped = radius.isFinite
        ? radius.clamp(_minRadiusM, _maxRadiusM).toDouble()
        : _maxRadiusM;
    return SearchArea(
      SearchAreaBasis.visibleMap,
      _round(c, 4),
      ((clamped / 50).round() * 50).toDouble(),
    );
  }

  final SearchAreaBasis basis;
  final GeoPoint center;
  final double radiusM;

  String get label =>
      '${switch (basis) {
        SearchAreaBasis.visibleMap => 'В этой области',
        SearchAreaBasis.nearYou => 'Рядом с вами',
        SearchAreaBasis.almaty => 'Алматы, без геопозиции',
      }} · радиус $radiusLabel';

  String get radiusLabel {
    if (radiusM < 1000) return '${radiusM.round()} м';
    final km = (radiusM / 1000).toStringAsFixed(1);
    return '${km.endsWith('.0') ? km.substring(0, km.length - 2) : km} км';
  }

  static GeoPoint _round(GeoPoint p, int digits) {
    final f = math.pow(10, digits);
    return GeoPoint(lat: (p.lat * f).round() / f, lon: (p.lon * f).round() / f);
  }
}




SearchArea categoryArea({
  MapCamera? camera,
  bool mapMoved = false,
  GeoPoint? gps,
  double shortSidePx = 360,
}) {
  if (mapMoved && camera != null) {
    return SearchArea.visible(camera, shortSidePx: shortSidePx);
  }
  if (gps != null) return SearchArea.nearYou(gps, categoryNearRadiusM);
  return SearchArea.almaty;
}


SearchArea textSearchArea({GeoPoint? gps}) => gps == null
    ? SearchArea.almaty
    : SearchArea.nearYou(gps, textSearchRadiusM);
