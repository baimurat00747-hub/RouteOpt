import 'package:flutter/material.dart';

import 'journey_store.dart';
import 'navigator_theme.dart';

String routeDistance(double meters) =>
    '${(meters / 1000).toStringAsFixed(1)} км';

class JourneyHistory extends StatelessWidget {
  const JourneyHistory({
    super.key,
    required this.store,
    required this.onOpenPlace,
    required this.onNewRoute,
  });
  final JourneyStore store;



  final ValueChanged<SavedPlace> onOpenPlace;
  final VoidCallback onNewRoute;
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
    children: [
      const NavigatorHeading(
        'История поездок',
        subtitle: 'Завершённые маршруты на этом устройстве',
      ),
      if (store.storageError != null) ...[
        const SizedBox(height: 12),
        NavigatorPanel(
          child: Text(
            store.storageError!,
            style: const TextStyle(color: NavigatorColors.warning),
          ),
        ),
        const SizedBox(height: 12),
      ],
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _Stat('Всего поездок', '${store.history.length}'),
          _Stat(
            'Расстояние маршрутов',
            routeDistance(store.history.fold(0, (s, r) => s + r.distanceM)),
          ),
        ],
      ),
      const SizedBox(height: 24),
      const _Section('Все поездки'),
      if (store.history.isEmpty)
        const NavigatorPanel(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Column(
              children: [
                Icon(
                  Icons.route_outlined,
                  size: 40,
                  color: NavigatorColors.muted,
                ),
                SizedBox(height: 16),
                Text(
                  'Здесь появятся завершённые поездки',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
                ),
                SizedBox(height: 8),
                Text(
                  'Выберите место на карте и откройте маршрут.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NavigatorColors.muted),
                ),
              ],
            ),
          ),
        ),
      for (final record in store.history)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NavigatorPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.turn_right, color: NavigatorColors.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        record.destination.name,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),



                    IconButton(
                      tooltip: 'Снова сюда',
                      onPressed: () => onOpenPlace(record.destination),
                      icon: const Icon(Icons.near_me_outlined),
                    ),
                  ],
                ),
                Text(
                  '${_date(record.finishedAt.toLocal())} · ${routeDistance(record.distanceM)}',
                  style: const TextStyle(
                    color: NavigatorColors.muted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Оценка при построении: ${(record.estimateS / 60).ceil()} мин',
                  style: const TextStyle(
                    color: NavigatorColors.muted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: onNewRoute,
        child: const Text('Создать новый маршрут'),
      ),
      const SizedBox(height: 12),
      const Text(
        'История хранится только на этом устройстве. Время — оценка поставщика, не замер поездки.',
        style: TextStyle(color: NavigatorColors.muted, fontSize: 12),
      ),
    ],
  );
  static String _date(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year} · ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

class _Stat extends StatelessWidget {
  const _Stat(this.title, this.value);
  final String title, value;
  @override
  Widget build(BuildContext context) => Container(
    width: (MediaQuery.sizeOf(context).width - 52).clamp(240, 700) / 2,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: NavigatorColors.surface,
      border: Border.all(color: NavigatorColors.border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 12, color: NavigatorColors.muted),
        ),
        const SizedBox(height: 16),
        Text(value, style: NavigatorColors.figureStyle),
      ],
    ),
  );
}



Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required int maxLength,
  String hint = 'Название',
  String? details,
}) => showDialog<String>(
  context: context,
  builder: (context) => _NameDialog(
    title: title,
    initial: initial,
    maxLength: maxLength,
    hint: hint,
    details: details,
  ),
);



Future<bool> confirmAddress(
  BuildContext context, {
  required String title,
  required SavedPlace candidate,
  SavedPlace? current,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            key: const Key('address-confirmation'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Новый адрес',
                style: TextStyle(fontSize: 12, color: NavigatorColors.muted),
              ),
              Text(candidate.name, key: const Key('address-new')),
              Text(
                candidate.point.label,
                style: const TextStyle(
                  fontSize: 12,
                  color: NavigatorColors.muted,
                ),
              ),
              if (current != null) ...[
                const SizedBox(height: 12),
                const Text(
                  'Сейчас',
                  style: TextStyle(fontSize: 12, color: NavigatorColors.muted),
                ),
                Text(current.name, key: const Key('address-current')),
                const SizedBox(height: 8),
                const Text(
                  'Текущий адрес будет заменён.',
                  style: TextStyle(color: NavigatorColors.warning),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            key: const Key('confirm-address'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(current == null ? 'Сохранить' : 'Заменить'),
          ),
        ],
      ),
    ) ==
    true;



class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.maxLength,
    required this.hint,
    this.details,
  });
  final String title, initial, hint;
  final int maxLength;


  final String? details;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _input = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: ValueListenableBuilder<TextEditingValue>(
      valueListenable: _input,
      builder: (context, value, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.details != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                widget.details!,
                key: const Key('name-dialog-details'),
                style: const TextStyle(
                  fontSize: 12,
                  color: NavigatorColors.muted,
                ),
              ),
            ),
          TextField(
            controller: _input,
            autofocus: true,
            maxLength: widget.maxLength,
            decoration: InputDecoration(
              hintText: widget.hint,
              helperText: value.text.trim().isEmpty
                  ? 'Введите хотя бы один символ'
                  : null,
            ),
            onSubmitted: (text) {
              if (text.trim().isNotEmpty) Navigator.pop(context, text.trim());
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _input,
        builder: (context, value, _) => FilledButton(
          key: const Key('name-dialog-save'),
          onPressed: value.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, value.text.trim()),
          child: const Text('Сохранить'),
        ),
      ),
    ],
  );
}


Future<bool> confirmRemoval(
  BuildContext context, {
  required String title,
  required String message,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Оставить'),
          ),
          FilledButton(
            key: const Key('confirm-removal'),
            style: FilledButton.styleFrom(
              backgroundColor: NavigatorColors.warning,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    ) ==
    true;

class JourneyProfile extends StatefulWidget {
  const JourneyProfile({
    super.key,
    required this.store,
    required this.onOpenPlace,
    required this.onAddPlace,
    this.onOpenData,
    this.active = true,
    this.onInnerPageChanged,
  });
  final JourneyStore store;



  final ValueChanged<SavedPlace> onOpenPlace;
  final ValueChanged<String> onAddPlace;
  final VoidCallback? onOpenData;


  final bool active;


  final ValueChanged<bool>? onInnerPageChanged;
  @override
  State<JourneyProfile> createState() => _JourneyProfileState();
}

class _JourneyProfileState extends State<JourneyProfile> {
  String _page = 'profile';
  final _filterInput = TextEditingController();
  String get _filter => _filterInput.text.trim().toLowerCase();
  JourneyStore get store => widget.store;

  void _open(String page) {

    _filterInput.clear();
    setState(() => _page = page);
    widget.onInnerPageChanged?.call(page != 'profile');
  }

  @override
  void dispose() {
    _filterInput.dispose();
    super.dispose();
  }

  void _report(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _editName() async {
    final value = await showNameDialog(
      context,
      title: 'Имя водителя',
      initial: store.name,
      maxLength: 80,
      hint: 'Имя',
    );
    if (value == null) return;
    await store.preferences(driverName: value);
    _report(store.storageError ?? 'Имя сохранено на устройстве.');
  }

  Future<void> _removePlace(SavedPlace place) async {
    final confirmed = await confirmRemoval(
      context,
      title: 'Удалить адрес?',
      message:
          '«${place.name}» будет удалён из избранного на этом устройстве. '
          'Это действие нельзя отменить.',
    );
    if (!confirmed || !mounted) return;
    await store.removePlace(place);
    _report(store.storageError ?? 'Адрес удалён.');
  }

  List<Widget> _favorites() {
    final matching = store.favorites
        .where((p) => p.name.toLowerCase().contains(_filter))
        .toList();
    return [
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _filterInput,
        builder: (context, value, _) => TextField(
          key: const Key('favorites-filter'),
          controller: _filterInput,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Поиск среди избранного…',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Очистить поиск',
                    onPressed: () => setState(_filterInput.clear),
                    icon: const Icon(Icons.close),
                  ),
          ),
        ),
      ),
      const SizedBox(height: 20),
      if (store.favorites.isEmpty)
        const NavigatorPanel(
          child: Text(
            'Сохраните адрес дома, работы или выбранное место на карте.',
          ),
        )
      else if (matching.isEmpty)
        NavigatorPanel(
          key: const Key('favorites-no-match'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ничего не найдено по запросу «${_filterInput.text.trim()}».',
              ),
              TextButton(
                onPressed: () => setState(_filterInput.clear),
                child: const Text('Сбросить поиск'),
              ),
            ],
          ),
        ),
      for (final place in matching)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NavigatorPanel(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: ListTile(
              leading: Icon(
                place.kind == 'home'
                    ? Icons.home
                    : place.kind == 'work'
                    ? Icons.work_outline
                    : Icons.place_outlined,
                color: NavigatorColors.muted,
              ),
              title: Text(place.name),
              subtitle: Text(
                place.kind == 'home'
                    ? 'Дом'
                    : place.kind == 'work'
                    ? 'Работа'
                    : 'Сохранённое место',
              ),
              onTap: () => widget.onOpenPlace(place),
              trailing: PopupMenuButton<String>(
                tooltip: 'Действия с адресом',
                onSelected: (action) => action == 'edit'
                    ? widget.onAddPlace(place.kind)
                    : _removePlace(place),
                itemBuilder: (_) => [


                  if (place.kind != 'place')
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('Изменить адрес'),
                    ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Удалить адрес'),
                  ),
                ],
              ),
            ),
          ),
        ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: () => widget.onAddPlace('place'),
        icon: const Icon(Icons.add),
        label: const Text('Добавить адрес'),
      ),
      Wrap(
        spacing: 12,
        children: [
          TextButton(
            onPressed: () => widget.onAddPlace('home'),
            child: Text(
              store.special('home') == null ? 'Указать дом' : 'Изменить дом',
            ),
          ),
          TextButton(
            onPressed: () => widget.onAddPlace('work'),
            child: Text(
              store.special('work') == null
                  ? 'Указать работу'
                  : 'Изменить работу',
            ),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => PopScope(

    canPop: !widget.active || _page == 'profile',
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && widget.active && _page != 'profile') _open('profile');
    },
    child: _content(context),
  );

  Widget _content(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
    children: [
      if (_page != 'profile') ...[
        Row(
          children: [
            IconButton(
              tooltip: 'Назад в профиль',
              onPressed: () => _open('profile'),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                _page == 'favorites' ? 'Избранные места' : 'Настройки',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
      if (_page == 'profile') ...[
        const NavigatorHeading(
          'Профиль',
          subtitle: 'Ваши места и настройки поездок',
        ),
        NavigatorPanel(
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: NavigatorColors.field,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.person_outline,
                  size: 28,
                  color: NavigatorColors.muted,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      store.name,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Flypass · на этом устройстве',
                      style: TextStyle(
                        fontSize: 12,
                        color: NavigatorColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Настройки',
                onPressed: () => _open('settings'),
                icon: const Icon(Icons.settings_outlined),
              ),
            ],
          ),
        ),
        const SizedBox(height: 32),
        ListTile(
          leading: const Icon(
            Icons.stars_outlined,
            color: NavigatorColors.muted,
          ),
          title: const Text('Избранные места'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open('favorites'),
        ),
      ],
      if (_page == 'favorites') ..._favorites(),
      if (_page == 'settings') ...[
        const _Section('Основные параметры'),
        ListTile(
          leading: const Icon(
            Icons.person_outline,
            color: NavigatorColors.muted,
          ),
          title: const Text('Редактировать профиль'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _editName,
        ),
        const SizedBox(height: 20),
        const _Section('Карта и перекрёстки'),
        if (widget.onOpenData != null)
          ListTile(
            leading: const Icon(Icons.storage, color: NavigatorColors.muted),
            title: const Text('Данные на устройстве'),
            subtitle: const Text('Перекрёстки сохраняются автоматически'),
            trailing: const Icon(Icons.chevron_right),
            onTap: widget.onOpenData,
          ),
        SwitchListTile.adaptive(
          title: const Text('Круг радиуса на карте'),
          value: store.showSearchCircle,
          activeTrackColor: NavigatorColors.accent,
          onChanged: (v) => store.preferences(circle: v),
        ),
        const SizedBox(height: 20),

        const _Section('В разработке'),
        const NavigatorPanel(
          key: Key('settings-not-implemented'),
          child: Text(
            'В этой версии нет: голосовых подсказок, предупреждений о пробках, '
            'камер, избегания платных и грунтовых дорог, объезда пробок по '
            'прогнозу. Интерфейс доступен только на русском языке.',
            style: TextStyle(color: NavigatorColors.muted),
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Профиль и избранное хранятся на устройстве. Вход в аккаунт и синхронизация пока не подключены.',
          style: TextStyle(color: NavigatorColors.muted, fontSize: 12),
        ),
      ],
      if (store.storageError != null)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            store.storageError!,
            style: const TextStyle(color: NavigatorColors.warning),
          ),
        ),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      title,
      style: const TextStyle(
        color: NavigatorColors.muted,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}
