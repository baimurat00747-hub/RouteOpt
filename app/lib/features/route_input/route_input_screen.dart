import 'package:flutter/material.dart';

import '../../core/navigation/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/layouts/app_shell.dart';
import '../../shared/models/route_result.dart';
import '../../shared/state/route_controller.dart';
import '../../shared/widgets/route_widgets.dart';
import '../../shared/widgets/schematic_map.dart';

class RouteInputScreen extends StatelessWidget {
  const RouteInputScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = RouteScope.of(context);
    return AppShell(
      selectedIndex: 0,
      child: controller.initializing
          ? const Center(
              child: CircularProgressIndicator(
                semanticsLabel: 'Loading demo map',
              ),
            )
          : controller.map == null
          ? EmptyRouteState(
              title: 'Let’s try that again',
              description: controller.error ?? 'The demo map is unavailable.',
              onPlan: controller.initialize,
            )
          : PageBody(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PageHeading(
                    eyebrow: 'Your city, your way',
                    title: 'Where are you\nheading?',
                    subtitle:
                        'Pick two places. Explore a different way through Almaty.',
                  ),
                  const SizedBox(height: AppSpacing.section),
                  AdaptivePanels(
                    primary: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SurfacePanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _PlaceField(
                                label: 'From',
                                letter: 'A',
                                value: controller.origin!,
                                places: controller.map!.places,
                                enabled: !controller.loading,
                                onChanged: (id) =>
                                    controller.choosePlace(id, isOrigin: true),
                              ),
                              Row(
                                children: [
                                  const Expanded(child: Divider()),
                                  IconButton(
                                    tooltip: 'Swap places',
                                    onPressed: controller.loading
                                        ? null
                                        : controller.swapPlaces,
                                    icon: const Icon(
                                      Icons.swap_vert,
                                      color: AppColors.teal,
                                    ),
                                  ),
                                ],
                              ),
                              _PlaceField(
                                label: 'To',
                                letter: 'B',
                                value: controller.destination!,
                                places: controller.map!.places,
                                enabled: !controller.loading,
                                onChanged: (id) =>
                                    controller.choosePlace(id, isOrigin: false),
                              ),
                              if (controller.error != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      controller.error!,
                                      style: TextStyle(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.error,
                                      ),
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 24),
                              FilledButton.icon(
                                key: const Key('find-routes'),
                                onPressed: controller.loading
                                    ? null
                                    : () async {
                                        final success = await controller
                                            .planRoute();
                                        if (context.mounted && success) {
                                          AppRouter.go(
                                            context,
                                            AppRoutes.compare,
                                          );
                                        }
                                      },
                                icon: controller.loading
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.arrow_forward, size: 19),
                                label: Text(
                                  controller.loading
                                      ? 'Finding sample routes…'
                                      : 'Find routes',
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        const DemoNotice(),
                      ],
                    ),
                    secondary: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SchematicMap(
                          data: controller.map!,
                          origin: controller.origin,
                          destination: controller.destination,
                          height: MediaQuery.sizeOf(context).width >= 900
                              ? 390
                              : 250,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Icon(
                              Icons.landscape_outlined,
                              size: 18,
                              color: AppColors.teal,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'From the avenues to the foothills.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.section),
                  Text(
                    'A few places to start',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tap a place to make it your destination.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final place in controller.map!.places)
                        ActionChip(
                          avatar: const Icon(Icons.place_outlined, size: 16),
                          label: Text(place.name),
                          onPressed: controller.loading
                              ? null
                              : () => controller.choosePlace(
                                  place.id,
                                  isOrigin: false,
                                ),
                          backgroundColor: Colors.white,
                          side: const BorderSide(color: AppColors.line),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
    );
  }
}

class _PlaceField extends StatelessWidget {
  const _PlaceField({
    required this.label,
    required this.letter,
    required this.value,
    required this.places,
    required this.enabled,
    required this.onChanged,
  });
  final String label;
  final String letter;
  final Place value;
  final List<Place> places;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        key: ValueKey('$label-${value.id}'),
        initialValue: value.id,
        isExpanded: true,
        decoration: InputDecoration(
          prefixIcon: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              letter,
              style: const TextStyle(
                color: AppColors.teal,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        items: [
          for (final place in places)
            DropdownMenuItem(
              value: place.id,
              child: Text(
                place.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14),
              ),
            ),
        ],
        onChanged: enabled
            ? (id) {
                if (id != null) onChanged(id);
              }
            : null,
      ),
      const SizedBox(height: 6),
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(value.detail, style: Theme.of(context).textTheme.bodySmall),
      ),
    ],
  );
}
