import 'package:flutter/material.dart';

import 'core/theme/app_theme.dart';
import 'core/navigation/app_router.dart';
import 'shared/state/route_controller.dart';
import 'shared/data/route_repository.dart';
import 'features/mapgl/mapgl_screen.dart';
import 'features/mapgl/navigator_theme.dart';

class TrafficRouterApp extends StatefulWidget {
  const TrafficRouterApp({
    super.key,
    this.repository,
    this.offlineDemo = false,
  });
  final RouteRepository? repository;
  final bool offlineDemo;

  @override
  State<TrafficRouterApp> createState() => _TrafficRouterAppState();
}

class _TrafficRouterAppState extends State<TrafficRouterApp> {
  RouteController? controller;

  void _configureDemo() {
    if (widget.offlineDemo) {
      controller = RouteController(repository: widget.repository)..initialize();
    }
  }

  @override
  void initState() {
    super.initState();
    _configureDemo();
  }

  @override
  void didUpdateWidget(TrafficRouterApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offlineDemo != widget.offlineDemo ||
        oldWidget.repository != widget.repository) {
      controller?.dispose();
      controller = null;
      _configureDemo();
    }
  }

  @override
  void dispose() {
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final application = MaterialApp(
      title: 'Traffic Router',
      debugShowCheckedModeBanner: false,
      theme: widget.offlineDemo ? AppTheme.light : NavigatorColors.theme,
      home: widget.offlineDemo ? null : const MapGLScreen(),
      initialRoute: widget.offlineDemo ? AppRoutes.plan : null,
      onGenerateRoute: widget.offlineDemo ? AppRouter.generate : null,
    );
    return controller == null
        ? application
        : RouteScope(controller: controller!, child: application);
  }
}
