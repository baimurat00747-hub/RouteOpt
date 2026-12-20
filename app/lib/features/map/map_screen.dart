import 'package:flutter/material.dart';

import '../../core/navigation/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/layouts/app_shell.dart';
import '../../shared/models/route_result.dart';
import '../../shared/state/route_controller.dart';
import '../../shared/widgets/route_widgets.dart';
import '../../shared/widgets/schematic_map.dart';

class MapScreen extends StatelessWidget {
  const MapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = RouteScope.of(context);
    final result = controller.result;
    final route = controller.selectedRoute;
    final status = controller.tripStatus;
    return AppShell(
      selectedIndex: 2,
      child: result == null || route == null
          ? EmptyRouteState(
              title: 'Your next journey is waiting',
              description:
                  'Plan a route first, then explore the demo trip here.',
              onPlan: () => AppRouter.go(context, AppRoutes.plan),
            )
          : PageBody(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PageHeading(
                    eyebrow: status == TripStatus.active
                        ? 'Demo trip in progress'
                        : 'Your journey',
                    title: switch (status) {
                      TripStatus.ready => 'Take a closer look.',
                      TripStatus.active => 'Enjoy the way there.',
                      TripStatus.arrived => 'You’ve arrived. Almost.',
                    },
                    subtitle: status == TripStatus.arrived
                        ? 'Demo complete. Your next journey is a tap away.'
                        : 'A preview of your selected route. Explore at your own pace.',
                  ),
                  const SizedBox(height: 24),
                  AdaptivePanels(
                    secondaryFirstOnNarrow: true,
                    reverseOnWide: true,
                    primary: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SurfacePanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    status == TripStatus.arrived
                                        ? Icons.check_circle_outline
                                        : Icons.route,
                                    size: 20,
                                    color: AppColors.teal,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      route.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              Wrap(
                                spacing: 28,
                                runSpacing: 12,
                                children: [
                                  _Metric(
                                    value: '${route.minutes} min',
                                    label: 'Sample travel time',
                                  ),
                                  _Metric(
                                    value:
                                        '${route.distanceKm.toStringAsFixed(1)} km',
                                    label: 'Sample distance',
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'To ${result.destination.name}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        RouteSummary(result: result),
                        const SizedBox(height: 24),
                        if (status == TripStatus.ready) ...[
                          FilledButton.icon(
                            onPressed: controller.startTrip,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Start demo trip'),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: () =>
                                AppRouter.go(context, AppRoutes.compare),
                            child: const Text('Compare routes'),
                          ),
                        ] else if (status == TripStatus.active) ...[
                          const DemoNotice(
                            text:
                                'Demo mode has no location tracking or turn-by-turn directions. '
                                'Mark the trip as arrived to explore the completed state.',
                          ),
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: controller.finishTrip,
                            icon: const Icon(Icons.flag_outlined),
                            label: const Text('Mark as arrived'),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () => _confirmEnd(context, controller),
                            child: const Text('End demo trip'),
                          ),
                        ] else ...[
                          FilledButton.icon(
                            onPressed: () {
                              controller.endTrip();
                              AppRouter.go(context, AppRoutes.plan);
                            },
                            icon: const Icon(Icons.add_location_alt_outlined),
                            label: const Text('Plan another route'),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: controller.startTrip,
                            child: const Text('Replay demo trip'),
                          ),
                        ],
                      ],
                    ),
                    secondary: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SchematicMap(
                          data: controller.map!,
                          routes: [route],
                          selectedId: route.id,
                          origin: result.origin,
                          destination: result.destination,
                          arrived: status == TripStatus.arrived,
                          height: MediaQuery.sizeOf(context).width >= 900
                              ? 480
                              : 330,
                        ),
                        const SizedBox(height: 16),
                        const DemoNotice(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Future<void> _confirmEnd(
    BuildContext context,
    RouteController controller,
  ) async {
    final end = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('End this demo trip?'),
        content: const Text(
          'Your selected route will stay available to preview again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep exploring'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('End trip'),
          ),
        ],
      ),
    );
    if (end == true) controller.endTrip();
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 4),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}
