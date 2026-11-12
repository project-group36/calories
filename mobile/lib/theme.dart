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

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: AppColors.lime, surface: AppColors.ground),
    scaffoldBackgroundColor: AppColors.ground,
  );
  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.ground,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(color: AppColors.ink, fontSize: 17, fontWeight: FontWeight.w700),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.lime, width: 2)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.ink,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(50),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
