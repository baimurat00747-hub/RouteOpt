import 'package:flutter/material.dart';

import 'navigator_theme.dart';
import 'offline_areas_sheet.dart' show roadDate;
import 'road_package_store.dart';


class SavedAreaPreview extends StatelessWidget {
  const SavedAreaPreview({
    super.key,
    required this.package,
    required this.onClose,
    required this.onBackToData,
  });

  final RoadPackage package;
  final VoidCallback onClose, onBackToData;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('saved-area-preview'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              package.name,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
            ),
          ),
          IconButton(
            tooltip: 'Закрыть просмотр области',
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      const Text('© OpenStreetMap contributors'),
      Text('Получено: ${roadDate(package.fetchedAt)}'),
      Text(
        package.sourceTimestamp == null
            ? 'Дата исходных данных неизвестна'
            : 'Исходные данные: ${roadDate(package.sourceTimestamp!)}',
      ),
      const Text(
        'Контур сохранённых данных · неполные схемы для просмотра. '
        'Это не офлайн-карта 2GIS и не проверенные дорожные правила.',
        style: TextStyle(fontSize: 12, color: NavigatorColors.muted),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onBackToData,
          icon: const Icon(Icons.arrow_back, size: 18),
          label: const Text('К данным'),
        ),
      ),
    ],
  );
}
