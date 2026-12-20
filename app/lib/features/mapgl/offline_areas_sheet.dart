import 'package:flutter/material.dart';

import 'map_services.dart';
import 'device_location.dart';
import 'journey_pages.dart' show confirmRemoval;
import 'road_package_store.dart';
import 'navigator_theme.dart';

String roadDate(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}';

class OfflineAreasSheet extends StatefulWidget {
  const OfflineAreasSheet({
    super.key,
    required this.store,
    required this.onShow,
    required this.onSave,
    required this.radiusM,
  });
  final RoadPackageStore store;
  final ValueChanged<RoadPackage> onShow;
  final Future<void> Function() onSave;
  final double radiusM;
  @override
  State<OfflineAreasSheet> createState() => _OfflineAreasSheetState();
}

class _OfflineAreasSheetState extends State<OfflineAreasSheet> {
  bool _saving = false;
  String? _message;
  Future<void> _run(
    Future<void> Function() action, {
    String success = 'Область сохранена на устройстве.',
  }) async {
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await action();
      if (mounted) {
        setState(() => _message = success);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _message = e is MapFailure
              ? e.message
              : e is LocationFailure
              ? e.message
              : 'Не удалось изменить сохранённые области.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _removePackage(RoadPackage package) async {
    final confirmed = await confirmRemoval(
      context,
      title: 'Удалить область?',
      message:
          '«${package.name}» будет удалена с устройства. Схемы перекрёстков '
          'в этой области перестанут работать без интернета, пока область '
          'не будет загружена снова.',
    );
    if (!confirmed || !mounted) return;
    await _run(() => widget.store.remove(package), success: 'Область удалена.');
  }

  Future<void> _removeFile(RoadFileDiagnostic diagnostic) async {
    final confirmed = await confirmRemoval(
      context,
      title: 'Удалить файл?',
      message:
          'Служебный файл «${diagnostic.name}» будет удалён из хранилища '
          'перекрёстков. Сохранённые исправные области не затрагиваются.',
    );
    if (!confirmed || !mounted) return;
    await _run(
      () => widget.store.removeDiagnostic(diagnostic),
      success: 'Выбранный файл удалён.',
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [


            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight),
              child: NavigatorSheetHeader(
                'Данные на устройстве',
                closeKey: const Key('close-offline-areas'),
                closeTooltip: 'Закрыть данные',
                onClose: () => Navigator.pop(context),
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
              ),
            ),
            Flexible(child: _list(context)),
          ],
        ),
      ),
    ),
  );

  Widget _list(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Сохранённые области перекрёстков',
          style: TextStyle(color: NavigatorColors.muted),
        ),
        const SizedBox(height: 8),
        const NavigatorNotice(
          'Ничего сохранять вручную не нужно. Данные новой области сохраняются при первом сканировании. '
          'Повторный поиск использует их без интернета, даже после перезапуска. '
          'Схемы перекрёстков получены из OSM; карта 2GIS пока требует интернета.',
        ),
        const SizedBox(height: 12),
        for (final package in widget.store.packages)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    package.name,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  Text(
                    '${package.bundled
                        ? 'Встроена'
                        : package.persisted
                        ? 'На устройстве'
                        : 'Только в памяти'}'
                    ' · ${(package.dataBytes / 1024).round()} КБ',
                  ),
                  Text(
                    'OSM: ${roadDate(package.dataDate)}'
                    '${package.sourceTimestamp == null ? ' (дата получения; дата источника неизвестна)' : ''}',
                  ),
                  const Text(
                    'Неполные данные · схемы для просмотра',
                    style: TextStyle(
                      color: NavigatorColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => widget.onShow(package),
                        child: const Text('Показать область'),
                      ),
                      if (!package.bundled)
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => _removePackage(package),
                          child: const Text('Удалить'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (widget.store.warning != null) Text(widget.store.warning!),
        Text(
          'Файлы на устройстве: ${(widget.store.physicalBytes / 1024).ceil()} КБ; '
          'исправные пакеты: ${(widget.store.usefulBytes / 1024).ceil()} КБ.',
        ),
        if (!widget.store.catalogueComplete)
          const Text(
            'Не все файлы удалось учесть. Новая запись приостановлена; проверьте хранилище устройства.',
          ),
        for (final diagnostic in widget.store.diagnostics)
          ListTile(
            title: Text(diagnostic.name),
            subtitle: Text(
              '${switch (diagnostic.issue) {
                RoadFileIssue.unreadable => 'Повреждённый или недоступный файл',
                RoadFileIssue.temporary => 'Незавершённая запись',
                RoadFileIssue.unrelated => 'Неизвестный файл',
                RoadFileIssue.unsupportedEntry => 'Папка или ссылка: требуется проверка устройства',
              }} · ${diagnostic.bytes == null ? 'размер неизвестен' : '${(diagnostic.bytes! / 1024).ceil()} КБ'}',
            ),
            trailing: diagnostic.issue == RoadFileIssue.unsupportedEntry
                ? null
                : TextButton(
                    onPressed: _saving ? null : () => _removeFile(diagnostic),
                    child: const Text('Удалить файл'),
                  ),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(_message!, key: const Key('offline-area-message')),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _saving ? null : () => _run(widget.onSave),
          icon: _saving
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.download_outlined),
          label: Text(
            _saving
                ? 'Сохраняем дороги…'
                : 'Обновить данные вокруг GPS · ${widget.radiusM.round()} м',
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Новая область загружается при сканировании, сохранённая — только при обновлении. '
          'Сохранённые области не удаляются автоматически. Лимит: 32 области / 60 МБ. '
          'Для подъездов дополнительно сохраняем 600 м вокруг круга. '
          'Увеличение радиуса может потребовать новую область.',
          style: TextStyle(fontSize: 12, color: NavigatorColors.muted),
        ),
      ],
    ),
  );
}
