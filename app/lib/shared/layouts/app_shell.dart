import 'package:flutter/material.dart';

import '../../core/navigation/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../widgets/brand_mark.dart';

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.selectedIndex, required this.child});
  final int selectedIndex;
  final Widget child;

  void _navigate(BuildContext context, int index) => AppRouter.go(
    context,
    [AppRoutes.plan, AppRoutes.compare, AppRoutes.trip][index],
  );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final content = SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 12,
                spacing: 12,
                children: [
                  if (!wide)
                    const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        BrandMark(),
                        SizedBox(width: 10),
                        Text(
                          'traffic router',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 17,
                            letterSpacing: -0.5,
                          ),
                        ),
                      ],
                    )
                  else
                    Text(
                      'ALMATY / ROUTE LAB',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        letterSpacing: 2,
                        color: AppColors.muted,
                      ),
                    ),
                  const _DemoBadge(),
                ],
              ),
            ),
          ),
          const Divider(),
          Expanded(child: child),
        ],
      ),
    );
    return Scaffold(
      body: Row(
        children: [
          if (wide)
            Container(
              width: 214,
              color: Colors.white,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      const BrandMark(size: 46),
                      const SizedBox(height: 18),
                      const Text(
                        'traffic\nrouter',
                        style: TextStyle(
                          fontFamily: 'RouteDisplay',
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          height: 1,
                        ),
                      ),
                      const SizedBox(height: 42),
                      for (final (index, label, icon) in [
                        (0, 'Plan a route', Icons.route_outlined),
                        (1, 'Compare routes', Icons.alt_route_outlined),
                        (2, 'Your trip', Icons.navigation_outlined),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: Colors.transparent,
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              selected: selectedIndex == index,
                              selectedTileColor: AppColors.mist,
                              selectedColor: AppColors.teal,
                              leading: Icon(icon, size: 20),
                              title: Text(
                                label,
                                style: const TextStyle(fontSize: 13),
                              ),
                              onTap: () => _navigate(context, index),
                            ),
                          ),
                        ),
                      const Spacer(),
                      Text(
                        'Made for Almaty.\nA little more perspective.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(child: content),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) => _navigate(context, index),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.route_outlined),
                  label: 'Plan',
                ),
                NavigationDestination(
                  icon: Icon(Icons.alt_route_outlined),
                  label: 'Routes',
                ),
                NavigationDestination(
                  icon: Icon(Icons.navigation_outlined),
                  label: 'Trip',
                ),
              ],
            ),
    );
  }
}

class _DemoBadge extends StatelessWidget {
  const _DemoBadge();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      border: Border.all(color: AppColors.line),
      borderRadius: BorderRadius.circular(30),
    ),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.science_outlined, size: 14, color: AppColors.teal),
        SizedBox(width: 5),
        Text(
          'Offline demo',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.muted,
          ),
        ),
      ],
    ),
  );
}


class AdaptivePanels extends StatelessWidget {
  const AdaptivePanels({
    super.key,
    required this.primary,
    required this.secondary,
    this.reverseOnWide = false,
    this.secondaryFirstOnNarrow = false,
  });
  final Widget primary;
  final Widget secondary;
  final bool reverseOnWide;
  final bool secondaryFirstOnNarrow;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 700) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: secondaryFirstOnNarrow
              ? [secondary, const SizedBox(height: 24), primary]
              : [primary, const SizedBox(height: 24), secondary],
        );
      }
      final first = Expanded(flex: 5, child: primary);
      final second = Expanded(flex: 6, child: secondary);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: reverseOnWide
            ? [second, const SizedBox(width: 32), first]
            : [first, const SizedBox(width: 32), second],
      );
    },
  );
}

class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: child,
      ),
    ),
  );
}
