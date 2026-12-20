import 'package:flutter/material.dart';

import 'map_contract.dart';
import 'navigator_theme.dart';



class PickedPlace {
  const PickedPlace(
    this.point, {
    this.name,
    this.source = 'Источник: выбор на карте',
    this.distance,
    this.resultIndex,
  });

  final GeoPoint point;


  final String? name;


  final String source;


  final String? distance;


  final int? resultIndex;
}




class MapPlaceCard extends StatelessWidget {
  const MapPlaceCard({
    super.key,
    required this.point,
    required this.onRouteHere,
    required this.onOriginHere,
    required this.onSave,
    required this.onClose,
    this.name,
    this.source = 'Источник: выбор на карте',
    this.distance,
    this.onBack,
  });

  final GeoPoint point;
  final VoidCallback onRouteHere, onOriginHere, onClose;




  final VoidCallback? onSave;
  final String? name;
  final String source;
  final String? distance;


  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Выбранное место',
    child: Column(
      key: const Key('place-card'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (onBack != null)
              IconButton(
                key: const Key('place-card-back'),
                tooltip: 'К результатам',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              )
            else
              const Padding(
                padding: EdgeInsets.only(top: 12, right: 12),
                child: Icon(
                  Icons.place_outlined,
                  color: NavigatorColors.destination,
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name ?? 'Точка на карте',
                      key: const Key('place-card-title'),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      point.label,
                      key: const Key('place-card-coordinates'),
                      style: const TextStyle(fontSize: 14),
                    ),
                    if (distance != null)
                      Text(
                        distance!,
                        key: const Key('place-card-distance'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: NavigatorColors.muted,
                        ),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      source,
                      key: const Key('place-card-source'),
                      style: const TextStyle(
                        fontSize: 12,
                        color: NavigatorColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              key: const Key('place-card-close'),
              tooltip: 'Закрыть карточку',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: onClose,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('place-route-here'),
              onPressed: onRouteHere,
              icon: const Icon(Icons.directions, size: 20),
              label: const Text('Маршрут сюда'),
            ),
            OutlinedButton.icon(
              key: const Key('place-origin-here'),
              onPressed: onOriginHere,
              icon: const Icon(Icons.trip_origin, size: 20),
              label: const Text('Отсюда'),
            ),
            TextButton.icon(
              key: const Key('place-save'),
              onPressed: onSave,
              icon: Icon(
                onSave == null ? Icons.bookmark : Icons.bookmark_border,
                size: 20,
              ),
              label: Text(onSave == null ? 'В избранном' : 'Сохранить'),
            ),
          ],
        ),
      ],
    ),
  );
}
