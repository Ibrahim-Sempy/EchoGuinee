// Charte EchoGuinée : bleu nuit, orange, blanc, gris clair. Sobre, sans dégradé.
import 'package:flutter/material.dart';

const navy = Color(0xFF0B1F3B);
const orange = Color(0xFFF57C00);
const light = Color(0xFFF2F5F8);
const line = Color(0xFFDCE3EA);
const muted = Color(0xFF5B6B7F);
const green = Color(0xFF1E8E3E);
const red = Color(0xFFC62828);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: navy, primary: navy, secondary: orange, surface: Colors.white);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: light,
    useMaterial3: true,
    appBarTheme: const AppBarTheme(backgroundColor: Colors.white, foregroundColor: navy, elevation: 0, centerTitle: false,
        titleTextStyle: TextStyle(color: navy, fontSize: 19, fontWeight: FontWeight.w800)),
    textTheme: const TextTheme(
      headlineSmall: TextStyle(color: navy, fontWeight: FontWeight.w800),
      titleMedium: TextStyle(color: navy, fontWeight: FontWeight.w700),
      bodyMedium: TextStyle(color: navy, fontSize: 15, height: 1.35),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(backgroundColor: orange, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(54),
          shape: shape, textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: navy, minimumSize: const Size.fromHeight(50), shape: shape,
          side: const BorderSide(color: navy, width: 1.5), textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
    ),
    cardTheme: CardThemeData(
      color: Colors.white, elevation: 0, margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: line)),
    ),
    chipTheme: ChipThemeData(
      selectedColor: navy, backgroundColor: Colors.white, side: const BorderSide(color: line),
      labelStyle: const TextStyle(fontWeight: FontWeight.w600), secondaryLabelStyle: const TextStyle(color: Colors.white),
      checkmarkColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: line)),
    ),
  );
}

FilledButton navyButton({required VoidCallback? onPressed, required Widget child}) => FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(backgroundColor: navy),
      child: child,
    );
