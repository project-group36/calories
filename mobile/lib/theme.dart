import 'package:flutter/material.dart';

/// 顏色與字體，對應畫面稿（淺綠灰底、白卡片、萊姆綠主色、黑色按鈕）。
class AppColors {
  static const ground = Color(0xFFF7F9F2);
  static const card = Colors.white;
  static const line = Color(0xFFE6EADF);
  static const ink = Color(0xFF15170F);
  static const muted = Color(0xFF8B9082);
  static const lime = Color(0xFF97CC3A);
  static const limeSoft = Color(0xFFE7F3CF);
  static const limeInk = Color(0xFF4E8B12);
  static const red = Color(0xFFE0584B);
  static const redSoft = Color(0xFFFBE4E0);
  static const soft = Color(0xFFEDF0E7);
}

class AppPalette {
  const AppPalette({
    required this.ground,
    required this.card,
    required this.line,
    required this.ink,
    required this.muted,
    required this.limeSoft,
    required this.limeInk,
    required this.red,
    required this.redSoft,
    required this.soft,
    required this.onInk,
    required this.chartIntake,
    required this.chartBurn,
  });

  final Color ground,
      card,
      line,
      ink,
      muted,
      limeSoft,
      limeInk,
      red,
      redSoft,
      soft,
      onInk,
      chartIntake,
      chartBurn;

  static AppPalette of(BuildContext context) =>
      forBrightness(Theme.of(context).brightness);

  static AppPalette forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static const light = AppPalette(
    ground: AppColors.ground,
    card: AppColors.card,
    line: AppColors.line,
    ink: AppColors.ink,
    muted: AppColors.muted,
    limeSoft: AppColors.limeSoft,
    limeInk: AppColors.limeInk,
    red: AppColors.red,
    redSoft: AppColors.redSoft,
    soft: AppColors.soft,
    onInk: Colors.white,
    chartIntake: Color(0xFFCFE6A6),
    chartBurn: Color(0xFFF6C3BC),
  );

  static const dark = AppPalette(
    ground: Color(0xFF151A13),
    card: Color(0xFF20271D),
    line: Color(0xFF414D39),
    ink: Color(0xFFEDF3E9),
    muted: Color(0xFFABB9A4),
    limeSoft: Color(0xFF314522),
    limeInk: Color(0xFFBBE578),
    red: Color(0xFFFF9B91),
    redSoft: Color(0xFF492C29),
    soft: Color(0xFF2A3527),
    onInk: Color(0xFF15170F),
    chartIntake: Color(0xFF71964E),
    chartBurn: Color(0xFFB76D64),
  );
}

ThemeData buildTheme({Brightness brightness = Brightness.light}) {
  final colors = AppPalette.forBrightness(brightness);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.lime,
      brightness: brightness,
      surface: colors.ground,
      onSurface: colors.ink,
    ),
    scaffoldBackgroundColor: colors.ground,
  );
  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: colors.ground,
      foregroundColor: colors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
          color: colors.ink, fontSize: 17, fontWeight: FontWeight.w700),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.line)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.line)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.lime, width: 2)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.ink,
        foregroundColor: colors.onInk,
        minimumSize: const Size.fromHeight(50),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

extension AppPaletteContext on BuildContext {
  AppPalette get appColors => AppPalette.of(this);
}

class AppearanceSettings extends InheritedWidget {
  const AppearanceSettings(
      {super.key, required this.onDarkModeChanged, required super.child});

  final ValueChanged<bool> onDarkModeChanged;

  static AppearanceSettings? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceSettings>();

  @override
  bool updateShouldNotify(AppearanceSettings oldWidget) =>
      oldWidget.onDarkModeChanged != onDarkModeChanged;
}
