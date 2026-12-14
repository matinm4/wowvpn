import 'package:flutter/material.dart';

/// Color tokens mirrored verbatim from the approved wowVPN mobile HTML design.
abstract final class WowColors {
  static const obsidian = Color(0xFF0B0F17);
  static const obsidianCard = Color(0xFF131A26);
  static const obsidianElevated = Color(0xFF1B2434);
  static const obsidianBorder = Color(0xFF273449);
  static const ink = Color(0xFFF1F5F9);
  static const inkMuted = Color(0xFF94A3B8);
  static const mint = Color(0xFF00E5A3);
  static const mintDim = Color(0xFF0D3B32);
  static const onMint = Color(0xFF042F24);
  static const cyanAccent = Color(0xFF38BDF8);
  static const cyanDim = Color(0xFF0C2D42);
  static const danger = Color(0xFFF87171);
}

ThemeData buildWowDarkTheme() {
  const scheme = ColorScheme.dark(
    primary: WowColors.mint,
    onPrimary: WowColors.onMint,
    primaryContainer: WowColors.mintDim,
    onPrimaryContainer: WowColors.mint,
    secondary: WowColors.cyanAccent,
    onSecondary: WowColors.obsidian,
    secondaryContainer: WowColors.cyanDim,
    onSecondaryContainer: WowColors.cyanAccent,
    surface: WowColors.obsidian,
    onSurface: WowColors.ink,
    surfaceContainer: WowColors.obsidianCard,
    surfaceContainerHigh: WowColors.obsidianElevated,
    onSurfaceVariant: WowColors.inkMuted,
    outline: WowColors.obsidianBorder,
    outlineVariant: WowColors.obsidianBorder,
    error: WowColors.danger,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: WowColors.obsidian,
    canvasColor: WowColors.obsidian,
    dividerColor: WowColors.obsidianBorder,
    appBarTheme: const AppBarTheme(
      backgroundColor: WowColors.obsidian,
      foregroundColor: WowColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardColor: WowColors.obsidianCard,
    dialogTheme: DialogThemeData(
      backgroundColor: WowColors.obsidianCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: WowColors.obsidianBorder),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: WowColors.obsidianElevated,
      contentTextStyle: const TextStyle(color: WowColors.ink, fontSize: 13),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: WowColors.obsidianBorder),
      ),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Geometric Wave-W emblem matching the HTML SVG (`viewBox="0 0 24 24"`).
class WowLogo extends StatelessWidget {
  const WowLogo({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _WowLogoPainter(color),
    );
  }
}

class _WowLogoPainter extends CustomPainter {
  const _WowLogoPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * sx
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(3.5 * sx, 6.5 * sy)
      ..lineTo(7.5 * sx, 17.5 * sy)
      ..lineTo(12.0 * sx, 9.5 * sy)
      ..lineTo(16.5 * sx, 17.5 * sy)
      ..lineTo(20.5 * sx, 6.5 * sy);

    canvas.drawPath(path, stroke);
    canvas.drawCircle(Offset(12.0 * sx, 5.5 * sy), 1.5 * sx, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_WowLogoPainter oldDelegate) => oldDelegate.color != color;
}
