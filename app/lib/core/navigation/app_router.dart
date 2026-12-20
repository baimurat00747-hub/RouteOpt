import 'package:flutter/material.dart';

import '../../features/map/map_screen.dart';
import '../../features/route_comparison/route_comparison_screen.dart';
import '../../features/route_input/route_input_screen.dart';

abstract final class AppRoutes {
  static const plan = '/';
  static const compare = '/routes';
  static const trip = '/trip';
}

class AppRouter {
  static Route<void> generate(RouteSettings settings) =>
      MaterialPageRoute<void>(
        settings: settings,
        builder: (context) => switch (settings.name) {
          AppRoutes.compare => const RouteComparisonScreen(),
          AppRoutes.trip => const MapScreen(),
          _ => const RouteInputScreen(),
        },
      );

  static void go(BuildContext context, String route) {
    if (ModalRoute.of(context)?.settings.name == route) return;
    if (route == AppRoutes.plan) {
      Navigator.of(context).popUntil((previous) => previous.isFirst);
      return;
    }
    Navigator.of(context).pushNamedAndRemoveUntil(
      route,
      (previous) => previous.settings.name == AppRoutes.plan,
    );
  }
}
