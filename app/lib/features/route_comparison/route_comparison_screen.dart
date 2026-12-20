import 'package:flutter/material.dart';

import '../../core/navigation/app_router.dart';
import '../../shared/layouts/app_shell.dart';
import '../../shared/models/route_result.dart';
import '../../shared/state/route_controller.dart';
import '../../shared/widgets/route_widgets.dart';
import '../../shared/widgets/schematic_map.dart';

class RouteComparisonScreen extends StatelessWidget {
  const RouteComparisonScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = RouteScope.of(context);
    final result = controller.result;
    return AppShell(
      selectedIndex: 1,
      child: result == null
          ? EmptyRouteState(
              title: 'Every route starts somewhere',
              description:
                  'Choose your starting point and destination to compare sample routes.',
              onPlan: () => AppRouter.go(context, AppRoutes.plan),
            )
          : PageBody(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PageHeading(
                    eyebrow: 'A little perspective',
                    title: 'Two ways to get there.',
                    subtitle:
                        'Compare the sample journeys and choose the one you want to explore.',
                  ),
                  const SizedBox(height: 24),
                  AdaptivePanels(
                    secondaryFirstOnNarrow: true,
                    reverseOnWide: true,
                    primary: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        RouteSummary(result: result),
                        const SizedBox(height: 20),
                        for (final route in result.options)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: RouteCard(
                              key: ValueKey('route-${route.id}'),
                              route: route,
                              selected: controller.selectedRouteId == route.id,
                              onTap: controller.tripStatus == TripStatus.active
                                  ? null
                                  : () => controller.selectRoute(route.id),
                            ),
                          ),
                        if (controller.tripStatus == TripStatus.active)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 16),
                            child: DemoNotice(
                              text:
                                  'Your demo trip is active. End it to choose another route.',
                            ),
                          ),
                        FilledButton.icon(
                          onPressed: () =>
                              AppRouter.go(context, AppRoutes.trip),
                          icon: const Icon(Icons.arrow_forward, size: 19),
                          label: Text(
                            controller.tripStatus == TripStatus.active
                                ? 'Continue demo trip'
                                : 'Preview this route',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextButton.icon(
                          onPressed: () =>
                              AppRouter.go(context, AppRoutes.plan),
                          icon: const Icon(
                            Icons.edit_location_alt_outlined,
                            size: 18,
                          ),
                          label: const Text('Change places'),
                        ),
                      ],
                    ),
                    secondary: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SchematicMap(
                          data: controller.map!,
                          routes: result.options,
                          selectedId: controller.selectedRouteId,
                          origin: result.origin,
                          destination: result.destination,
                          height: MediaQuery.sizeOf(context).width >= 900
                              ? 480
                              : 300,
                        ),
                        const SizedBox(height: 16),
                        const DemoNotice(
                          text:
                              'Both journeys are fictional examples. '
                              'The time difference is illustrative, not a measured traffic saving.',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
