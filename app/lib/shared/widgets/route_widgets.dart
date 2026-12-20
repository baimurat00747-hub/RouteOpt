import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../layouts/app_shell.dart';
import '../models/route_result.dart';

class PageHeading extends StatelessWidget {
  const PageHeading({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
  });
  final String eyebrow;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        eyebrow.toUpperCase(),
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 2,
          color: AppColors.teal,
        ),
      ),
      const SizedBox(height: 10),
      Text(title, style: Theme.of(context).textTheme.displaySmall),
      const SizedBox(height: 12),
      Text(
        subtitle,
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: AppColors.muted),
      ),
    ],
  );
}

class SurfacePanel extends StatelessWidget {
  const SurfacePanel({super.key, required this.child, this.padding = 20});
  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(padding),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: AppColors.line),
      borderRadius: BorderRadius.circular(20),
    ),
    child: child,
  );
}

class DemoNotice extends StatelessWidget {
  const DemoNotice({
    super.key,
    this.text =
        'Sample routes and ETAs for exploring the app. No live traffic or navigation.',
  });
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Icon(Icons.info_outline, size: 16, color: AppColors.muted),
      ),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
    ],
  );
}

class RouteSummary extends StatelessWidget {
  const RouteSummary({super.key, required this.result});
  final RouteResult result;

  @override
  Widget build(BuildContext context) => SurfacePanel(
    child: Column(
      children: [
        _Endpoint(
          letter: 'A',
          name: result.origin.name,
          detail: result.origin.detail,
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Divider(),
        ),
        _Endpoint(
          letter: 'B',
          name: result.destination.name,
          detail: result.destination.detail,
          destination: true,
        ),
      ],
    ),
  );
}

class _Endpoint extends StatelessWidget {
  const _Endpoint({
    required this.letter,
    required this.name,
    required this.detail,
    this.destination = false,
  });
  final String letter;
  final String name;
  final String detail;
  final bool destination;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: destination ? AppColors.ink : AppColors.mist,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          letter,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 12,
            color: destination ? Colors.white : AppColors.teal,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            Text(detail, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ],
  );
}

class RouteCard extends StatelessWidget {
  const RouteCard({
    super.key,
    required this.route,
    required this.selected,
    required this.onTap,
  });
  final RouteOption route;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    label:
        '${route.name}, ${route.minutes} minutes, ${route.distanceKm.toStringAsFixed(1)} kilometers',
    child: Material(
      color: selected ? AppColors.mist : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? AppColors.teal : AppColors.line,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: selected ? AppColors.teal : AppColors.muted,
                    size: 21,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      route.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  if (route.recommended)
                    const Icon(
                      Icons.auto_awesome_outlined,
                      size: 18,
                      color: AppColors.teal,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 20,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${route.minutes} min',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text(
                    '${route.distanceKm.toStringAsFixed(1)} km',
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppColors.muted,
                    ),
                  ),
                  const Text(
                    'SAMPLE ETA',
                    style: TextStyle(
                      fontSize: 9,
                      letterSpacing: 1,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                route.description,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class EmptyRouteState extends StatelessWidget {
  const EmptyRouteState({
    super.key,
    required this.title,
    required this.description,
    required this.onPlan,
  });
  final String title;
  final String description;
  final VoidCallback onPlan;

  @override
  Widget build(BuildContext context) => PageBody(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 48),
        const Icon(Icons.route_outlined, size: 64, color: AppColors.teal),
        const SizedBox(height: 24),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 12),
        Text(
          description,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 28),
        Center(
          child: FilledButton.icon(
            onPressed: onPlan,
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('Plan a route'),
          ),
        ),
      ],
    ),
  );
}
