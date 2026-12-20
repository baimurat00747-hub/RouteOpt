import 'package:flutter/material.dart';
import 'package:flutter/services.dart';


abstract final class NavigatorColors {
  static const background = Color(0xFFF2F1EB);
  static const surface = Color(0xFFFCFCF8);
  static const field = Color(0xFFE8EBE4);
  static const border = Color(0xFFD7DCD3);
  static const accent = Color(0xFF245C45);
  static const accentSurface = Color(0xFFE0EBDD);
  static const text = Color(0xFF202D27);
  static const muted = Color(0xFF5C695F);
  static const destination = Color(0xFF2B6386);
  static const warning = Color(0xFF8A451B);
  static const road = Color(0xFFB4BEB5);
  static const figureStyle = TextStyle(
    fontFamily: 'RouteBody',
    fontSize: 36,
    height: 1.1,
    fontWeight: FontWeight.w500,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static ThemeData get theme {
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: 'RouteBody',
      scaffoldBackgroundColor: background,
      colorScheme: const ColorScheme.light(
        primary: accent,
        onPrimary: surface,
        secondary: accent,
        surface: surface,
        onSurface: text,
        onSurfaceVariant: muted,
        outline: border,
        error: Color(0xFF9C342E),
      ),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        elevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
      ),
      iconTheme: const IconThemeData(color: muted, size: 24),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: muted,
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: border),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: border,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: field,
        hintStyle: const TextStyle(color: muted),
        contentPadding: const EdgeInsets.all(16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: accent, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          foregroundColor: surface,
          backgroundColor: accent,
          shape: shape,
          textStyle: const TextStyle(
            fontFamily: 'RouteBody',
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: text,
          side: const BorderSide(color: border),
          shape: shape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: accent,
          shape: shape,
          textStyle: const TextStyle(
            fontFamily: 'RouteBody',
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: muted,
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        titleTextStyle: TextStyle(
          fontFamily: 'RouteBody',
          color: text,
          fontSize: 16,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: 'RouteBody',
          color: muted,
          fontSize: 13,
          height: 1.4,
        ),
      ),
      textTheme: base.textTheme
          .copyWith(
            headlineLarge: const TextStyle(
              fontFamily: 'RouteBody',
              fontSize: 36,
              height: 1.1,
              fontWeight: FontWeight.w500,
            ),
            headlineMedium: const TextStyle(
              fontFamily: 'RouteBody',
              fontSize: 32,
              height: 1.15,
              fontWeight: FontWeight.w500,
            ),
            headlineSmall: const TextStyle(
              fontFamily: 'RouteBody',
              fontSize: 28,
              height: 1.2,
              fontWeight: FontWeight.w500,
            ),
            titleLarge: const TextStyle(
              fontSize: 24,
              height: 1.2,
              fontWeight: FontWeight.w500,
            ),
            titleMedium: const TextStyle(
              fontSize: 16,
              height: 1.35,
              fontWeight: FontWeight.w500,
            ),
            bodyLarge: const TextStyle(fontSize: 16, height: 1.45),
            bodyMedium: const TextStyle(fontSize: 14, height: 1.45),
            bodySmall: const TextStyle(fontSize: 12, height: 1.4, color: muted),
          )
          .apply(fontFamily: 'RouteBody', bodyColor: text, displayColor: text),
      dividerTheme: const DividerThemeData(
        color: border,
        space: 24,
        thickness: 1,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: accent),
    );
  }
}

class NavigatorPanel extends StatelessWidget {
  const NavigatorPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.floating = false,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool floating;
  @override
  Widget build(BuildContext context) => Material(
    color: NavigatorColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: NavigatorColors.border),
    ),
    elevation: floating ? 4 : 0,
    shadowColor: const Color(0x26000000),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

class NavigatorHeading extends StatelessWidget {
  const NavigatorHeading(this.title, {super.key, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineMedium),
              if (subtitle != null) ...[
                const SizedBox(height: 8),
                Text(
                  subtitle!,
                  style: const TextStyle(color: NavigatorColors.muted),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}




class NavigatorSheetHeader extends StatelessWidget {
  const NavigatorSheetHeader(
    this.title, {
    super.key,
    required this.closeKey,
    required this.closeTooltip,
    required this.onClose,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 8, 0),
    this.compact = false,
  });
  final String title, closeTooltip;
  final Key closeKey;
  final VoidCallback onClose;
  final EdgeInsetsGeometry padding;



  final bool compact;
  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: compact
                ? Theme.of(context).textTheme.titleMedium
                : Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton(
          key: closeKey,
          tooltip: closeTooltip,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: onClose,
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
}

class NavigatorNotice extends StatelessWidget {
  const NavigatorNotice(this.text, {super.key, this.warning = false});
  final String text;
  final bool warning;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.symmetric(vertical: 8),
    decoration: BoxDecoration(
      color: NavigatorColors.field,
      borderRadius: BorderRadius.circular(12),
      border: Border(
        left: BorderSide(
          width: 3,
          color: warning ? NavigatorColors.warning : NavigatorColors.border,
        ),
      ),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: warning ? NavigatorColors.warning : NavigatorColors.muted,
        fontSize: 13,
        height: 1.4,
      ),
    ),
  );
}

class NavigatorTabs extends StatelessWidget {
  const NavigatorTabs({
    super.key,
    required this.index,
    required this.onChanged,
  });
  final int index;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Material(
    color: NavigatorColors.surface,
    child: SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: NavigatorColors.border)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              for (final (i, entry) in const [
                (Icons.map_outlined, 'Карта'),
                (Icons.near_me_outlined, 'Поездка'),
                (Icons.history, 'История'),
                (Icons.person_outline, 'Профиль'),
              ].indexed)
                Expanded(
                  child: Semantics(
                    selected: index == i,
                    button: true,
                    child: InkWell(
                      key: Key('navigator-tab-$i'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => onChanged(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 56,
                              height: 32,
                              decoration: BoxDecoration(
                                color: index == i
                                    ? NavigatorColors.accentSurface
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                entry.$1,
                                size: 24,
                                color: index == i
                                    ? NavigatorColors.accent
                                    : NavigatorColors.muted,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              entry.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: index == i
                                    ? FontWeight.w500
                                    : FontWeight.w400,
                                color: index == i
                                    ? NavigatorColors.text
                                    : NavigatorColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
