import 'dart:io';
import 'package:flutter/material.dart';
import 'studio.dart';
import 'scan_home.dart';

const mint = Color(0xff65ebc3);
const ink = Color(0xff101518);
const muted = Color(0xffa3b2b9);
const panel = Color(0xff182024);
const line = Color(0xff304045);

void main() => runApp(const LidarScan());

class LidarScan extends StatelessWidget {
  const LidarScan({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LidarScan',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: ink,
      colorScheme: const ColorScheme.dark(
        primary: mint,
        onPrimary: ink,
        surface: panel,
      ),
      dividerColor: line,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: const BorderSide(color: line),
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
    ),
    home: Platform.isIOS ? const ScanHome() : const Studio(),
  );
}

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.view_in_ar_rounded, size: 29, color: mint),
      SizedBox(width: 9),
      Text(
        'LidarScan',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -.8,
        ),
      ),
    ],
  );
}
