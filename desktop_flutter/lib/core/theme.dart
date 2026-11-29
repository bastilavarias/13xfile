import 'package:flutter/material.dart';

const blue = Color(0xff1689ef);
const safeGreen = Color(0xff299c74);

ThemeData desktopTheme(bool dark) {
  final canvas = dark ? const Color(0xff0a1018) : const Color(0xfff5f7fa);
  final panel = dark ? const Color(0xff111a25) : Colors.white;
  final raised = dark ? const Color(0xff182431) : const Color(0xffeaf0f6);
  final ink = dark ? const Color(0xffe7edf5) : const Color(0xff172436);
  final muted = dark ? const Color(0xff9aaabd) : const Color(0xff56677b);
  final border = dark ? const Color(0xff23303d) : const Color(0xffdce3eb);
  final primary = dark ? const Color(0xff60b3ff) : const Color(0xff086ac0);
  final selected = dark ? const Color(0xff183753) : const Color(0xffdceeff);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: blue,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: primary,
        onPrimary: Colors.white,
        primaryContainer: selected,
        onPrimaryContainer: primary,
        surface: panel,
        onSurface: ink,
        onSurfaceVariant: muted,
        surfaceContainerHighest: raised,
        outline: muted,
        outlineVariant: border,
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(7));
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(7),
    borderSide: BorderSide(color: border),
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: canvas,
    dividerColor: border,
    visualDensity: VisualDensity.compact,
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontSize: 30,
        fontWeight: FontWeight.w700,
        letterSpacing: -.9,
      ),
      headlineSmall: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -.5,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: -.35,
      ),
      titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      bodyMedium: TextStyle(fontSize: 13, height: 1.45),
      bodySmall: TextStyle(fontSize: 12, height: 1.4),
      labelLarge: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    ).apply(bodyColor: ink, displayColor: ink),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: panel,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
      hintStyle: TextStyle(color: muted),
      prefixIconColor: muted,
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: primary, width: 1.5),
      ),
    ),
    cardTheme: CardThemeData(
      color: panel,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: shape,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: dark ? blue : primary,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 17),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        backgroundColor: panel,
        side: BorderSide(color: border),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: shape, foregroundColor: primary),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: muted,
        shape: shape,
        minimumSize: const Size(36, 36),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: panel,
      surfaceTintColor: Colors.transparent,
      shape: shape,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? raised : ink,
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: shape,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: primary,
      linearTrackColor: raised,
      linearMinHeight: 4,
    ),
    chipTheme: ChipThemeData(
      shape: shape,
      side: BorderSide(color: border),
      selectedColor: selected,
      backgroundColor: panel,
      labelStyle: TextStyle(color: ink, fontSize: 12),
      secondaryLabelStyle: TextStyle(
        color: primary,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    ),
  );
}
