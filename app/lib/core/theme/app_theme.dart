import 'package:flutter/material.dart';

abstract final class AppColors {
  static const ink = Color(0xFF173A57);
  static const teal = Color(0xFF187F8C);
  static const canvas = Color(0xFFF3F6F8);
  static const muted = Color(0xFF617789);
  static const line = Color(0xFFDDE5EA);
  static const mist = Color(0xFFE5F1F1);
  static const amber = Color(0xFFE8B466);
}

abstract final class AppSpacing {
  static const small = 8.0;
  static const medium = 16.0;
  static const large = 24.0;
  static const section = 32.0;
}

class AppTheme {
  static ThemeData get light {
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: 'RouteBody',
      scaffoldBackgroundColor: AppColors.canvas,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.teal,
        primary: AppColors.teal,
        secondary: AppColors.ink,
        surface: Colors.white,
      ),
    );
    return base.copyWith(
      textTheme: base.textTheme
          .apply(bodyColor: AppColors.ink, displayColor: AppColors.ink)
          .copyWith(
            displaySmall: const TextStyle(
              fontFamily: 'RouteDisplay',
              fontSize: 42,
              fontWeight: FontWeight.w700,
              height: 1.05,
              letterSpacing: -0.8,
              color: AppColors.ink,
            ),
            headlineMedium: const TextStyle(
              fontFamily: 'RouteDisplay',
              fontSize: 30,
              fontWeight: FontWeight.w700,
              height: 1.12,
              color: AppColors.ink,
            ),
            titleLarge: const TextStyle(
              fontFamily: 'RouteBody',
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
            bodyMedium: const TextStyle(
              fontFamily: 'RouteBody',
              fontSize: 14,
              height: 1.5,
              color: AppColors.ink,
            ),
            bodySmall: const TextStyle(
              fontFamily: 'RouteBody',
              fontSize: 12,
              height: 1.5,
              color: AppColors.muted,
            ),
          ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 54),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontFamily: 'RouteBody',
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 50),
          foregroundColor: AppColors.ink,
          side: const BorderSide(color: AppColors.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.canvas,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 16,
        ),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.line, space: 1),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: AppColors.mist,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontFamily: 'RouteBody',
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            color: AppColors.ink,
          ),
        ),
      ),
    );
  }
}
