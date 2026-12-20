
enum LaneStatus { mapped, partial, missing, conflicting, unsupported, exitOnly }

const laneIndications = {
  'left': 'налево',
  'slight_left': 'плавно налево',
  'sharp_left': 'резко налево',
  'through': 'прямо',
  'right': 'направо',
  'slight_right': 'плавно направо',
  'sharp_right': 'резко направо',
  'reverse': 'разворот',
  'merge_to_left': 'слияние влево',
  'merge_to_right': 'слияние вправо',
};

class Lane {
  const Lane(
    this.index,
    this.indications,
    this.raw,
    this.access,
    this.complete,
  );
  final int index;
  final List<String> indications;
  final String raw;

  final String? access;
  final bool complete;
  String get description => indications.isEmpty
      ? 'направления не указаны'
      : indications.map((i) => laneIndications[i]!).join(', ');
  Map<String, Object?> toJson() => {
    'index': index,
    'indications': indications,
    'raw': raw,
    'car_access': access,
    'indications_complete': complete,
  };
}

class LaneGuidance {
  const LaneGuidance(this.status, this.reason, this.lanes, this.sourceKey);
  final LaneStatus status;
  final String reason;
  final List<Lane> lanes;
  final String? sourceKey;
  Map<String, Object?> toJson() => {
    'status': status.name,
    'reason': reason,
    'source_key': sourceKey,
    'lanes': lanes.map((l) => l.toJson()).toList(),
  };
}



class LaneApproach {
  const LaneApproach({
    required this.id,
    required this.wayId,
    required this.name,
    required this.bearing,
    required this.forward,
    required this.oneWay,
    required this.incoming,
    required this.terminal,
    required this.current,
    required this.tags,
  });
  final String id, name;
  final int wayId;
  final double
  bearing;
  final bool forward, oneWay, incoming, terminal, current;
  final Map<String, String> tags;
  String get side => const [
    'с севера',
    'с северо-востока',
    'с востока',
    'с юго-востока',
    'с юга',
    'с юго-запада',
    'с запада',
    'с северо-запада',
  ][((bearing + 22.5) / 45).floor() % 8];
  Map<String, Object?> toJson(LaneGuidance guidance) => {
    'id': id,
    'osm_way_id': wayId,
    'road_name': name,
    'arm_bearing_deg': bearing,
    'travel_direction': forward ? 'forward' : 'backward',
    'incoming': incoming,
    'preview_arrival': current,
    'way_ends_at_junction': terminal,
    'source_tags': tags,
    ...guidance.toJson(),
  };

  LaneGuidance parse() {
    LaneGuidance result(LaneStatus s, String message, [String? key]) =>
        LaneGuidance(s, message, const [], key);
    if (!incoming) {
      return result(LaneStatus.exitOnly, 'Только выезд по данным OSM');
    }
    final suffix = forward ? 'forward' : 'backward';
    String? scoped(String key) =>
        tags['$key:$suffix'] ?? (oneWay ? tags[key] : null);
    final key = tags.containsKey('turn:lanes:$suffix')
        ? 'turn:lanes:$suffix'
        : oneWay && tags.containsKey('turn:lanes')
        ? 'turn:lanes'
        : null;
    final raw = key == null ? null : tags[key];
    if (raw != null && raw.length > 4096) {
      return result(
        LaneStatus.unsupported,
        'Слишком большое описание полос',
        key,
      );
    }
    if (tags.keys.any((k) => k.contains(':conditional')) ||
        tags.containsKey('lanes:both_ways')) {
      return result(
        LaneStatus.unsupported,
        'Условные или общие полосы: нужна проверка',
        key,
      );
    }
    if (raw != null && !terminal) {
      return result(
        LaneStatus.unsupported,
        'Тег относится к дороге, проходящей дальше перекрёстка',
        key,
      );
    }
    if (oneWay &&
        tags['turn:lanes'] != null &&
        tags['turn:lanes:$suffix'] != null &&
        tags['turn:lanes'] != tags['turn:lanes:$suffix']) {
      return result(
        LaneStatus.conflicting,
        'Противоречивые направления полос',
        key,
      );
    }
    int? count(String? value) => value == null ? null : int.tryParse(value);
    final declared = scoped('lanes');
    final countM = count(declared), total = count(tags['lanes']);
    if ((declared != null && (countM == null || countM < 1 || countM > 16)) ||
        (tags['lanes'] != null && (total == null || total < 1 || total > 32))) {
      return result(
        LaneStatus.unsupported,
        'Неподдерживаемое число полос',
        key,
      );
    }
    final f = count(tags['lanes:forward']), b = count(tags['lanes:backward']);
    if ((oneWay && countM != null && total != null && countM != total) ||
        (oneWay && (forward ? b : f) != null && (forward ? b : f)! > 0) ||
        (!oneWay &&
            f != null &&
            b != null &&
            total != null &&
            f + b != total)) {
      return result(
        LaneStatus.conflicting,
        'Число полос противоречит направлениям движения',
        key,
      );
    }
    final values = raw?.split('|');
    if (values != null &&
        (values.length > 16 ||
            (countM != null && values.length != countM) ||
            (total != null && values.length > total) ||
            (!oneWay &&
                total != null &&
                (forward ? b : f) != null &&
                values.length + (forward ? b : f)! > total))) {
      return result(
        LaneStatus.conflicting,
        'Число стрелок не совпадает с числом полос',
        key,
      );
    }

    final size = values?.length ?? countM;
    if (size == null) {
      return result(
        LaneStatus.missing,
        'Нет данных о полосах для этого подъезда',
        key,
      );
    }
    final access = <String, List<String>>{};
    for (final base in [
      'motorcar',
      'motor_vehicle',
      'vehicle',
      'access',
      'bus',
      'psv',
    ]) {
      final value = scoped('$base:lanes');
      if (value == null) continue;
      final parts = value.split('|');
      if (parts.length != size) {
        return result(
          LaneStatus.conflicting,
          'Доступ по полосам не совпадает с их числом',
          key,
        );
      }
      access[base] = parts;
    }
    var partial = values == null;
    final lanes = <Lane>[];
    for (var i = 0; i < size; i++) {
      final value = values?[i].trim() ?? '';
      final tokens = value.split(';').map((v) => v.trim()).toSet();
      final known = tokens.where(laneIndications.containsKey).toList();
      if (tokens.any(
        (v) => !laneIndications.containsKey(v) && v != '' && v != 'none',
      )) {
        partial = true;
      }
      final complete =
          tokens.isNotEmpty && tokens.every(laneIndications.containsKey);
      if (!complete) {
        partial = true;
      }
      String? carAccess;
      for (final base in ['motorcar', 'motor_vehicle', 'vehicle', 'access']) {
        final v = access[base]?[i].trim();
        if (v == null || v.isEmpty) continue;
        carAccess = const {'yes', 'designated', 'permissive'}.contains(v)
            ? 'explicit_yes'
            : const {'no', 'private'}.contains(v)
            ? 'restricted'
            : 'unknown';
        break;
      }
      if (carAccess != 'explicit_yes' &&
          ['bus', 'psv'].any((k) => access[k]?[i].trim() == 'designated')) {
        carAccess = 'public_transport';
      }
      if (carAccess == 'unknown') partial = true;
      lanes.add(Lane(i + 1, known, value, carAccess, complete));
    }
    return LaneGuidance(
      partial
          ? (values == null ? LaneStatus.missing : LaneStatus.partial)
          : LaneStatus.mapped,
      partial
          ? 'Часть направлений не указана или не поддерживается'
          : 'Направления из OSM; знаки не проверены',
      lanes,
      key,
    );
  }
}
