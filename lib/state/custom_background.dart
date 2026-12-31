import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Built-in preset wallpaper identifiers (work offline on Web, Windows & Android).
enum AuraPresetWallpaper {
  mountain('preset:mountain', 'Mountain Night'),
  cyberpunk('preset:cyberpunk', 'Cyberpunk Neon'),
  forest('preset:forest', 'Emerald Forest'),
  sunset('preset:sunset', 'Sunset Track');

  const AuraPresetWallpaper(this.id, this.label);
  final String id;
  final String label;

  static AuraPresetWallpaper? byId(String? value) {
    for (final p in values) {
      if (p.id == value) return p;
    }
    return null;
  }
}

/// Extracted adaptive colors from the user's custom background image.
class AdaptiveBgColors {
  const AdaptiveBgColors({
    required this.accent,
    required this.scrimTint,
    required this.borderTint,
    required this.isImageBright,
  });

  final Color accent;
  final Color scrimTint;
  final Color borderTint;
  final bool isImageBright;
}

class CustomBackgroundState {
  const CustomBackgroundState({
    this.imagePath,
    this.adaptive,
    this.lockImagePath,
    this.lockAdaptive,
    this.scrimOpacity = 0.78,
  });

  final String? imagePath;
  final AdaptiveBgColors? adaptive;
  final String? lockImagePath;
  final AdaptiveBgColors? lockAdaptive;
  final double scrimOpacity;

  bool get hasImage => imagePath != null && imagePath!.isNotEmpty;
  bool get hasLockImage => lockImagePath != null && lockImagePath!.isNotEmpty;
  String? get effectiveLockImagePath => hasLockImage ? lockImagePath : imagePath;
  AdaptiveBgColors? get effectiveLockAdaptive => hasLockImage ? lockAdaptive : adaptive;

  CustomBackgroundState copyWith({
    String? imagePath,
    bool clearImage = false,
    AdaptiveBgColors? adaptive,
    bool clearAdaptive = false,
    String? lockImagePath,
    bool clearLockImage = false,
    AdaptiveBgColors? lockAdaptive,
    bool clearLockAdaptive = false,
    double? scrimOpacity,
  }) =>
      CustomBackgroundState(
        imagePath: clearImage ? null : (imagePath ?? this.imagePath),
        adaptive: clearAdaptive ? null : (adaptive ?? this.adaptive),
        lockImagePath: clearLockImage ? null : (lockImagePath ?? this.lockImagePath),
        lockAdaptive: clearLockAdaptive ? null : (lockAdaptive ?? this.lockAdaptive),
        scrimOpacity: scrimOpacity ?? this.scrimOpacity,
      );
}

final customBackgroundProvider =
    NotifierProvider<CustomBackgroundNotifier, CustomBackgroundState>(
  CustomBackgroundNotifier.new,
);

class CustomBackgroundNotifier extends Notifier<CustomBackgroundState> {
  static const _prefPathKey = 'aura_custom_bg_path';
  static const _prefLockPathKey = 'aura_custom_lock_bg_path';
  static const _prefOpacityKey = 'aura_custom_bg_scrim_opacity';

  static final Map<String, Uint8List> _presetCache = {};

  /// Returns in-memory BMP bytes for a built-in preset wallpaper.
  static Uint8List? presetBytesFor(String? id) {
    final preset = AuraPresetWallpaper.byId(id);
    if (preset == null) return null;
    return _presetCache.putIfAbsent(preset.id, () => _generatePresetBmp(preset));
  }

  @override
  CustomBackgroundState build() {
    _loadSaved();
    return const CustomBackgroundState();
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString(_prefPathKey);
    final lockPath = prefs.getString(_prefLockPathKey);
    final opacity = prefs.getDouble(_prefOpacityKey) ?? 0.78;

    AdaptiveBgColors? adaptive;
    String? validPath;
    if (path != null && path.isNotEmpty && await _isSourceAvailable(path)) {
      validPath = path;
      adaptive = await extractAdaptiveColors(path);
    }

    AdaptiveBgColors? lockAdaptive;
    String? validLockPath;
    if (lockPath != null && lockPath.isNotEmpty && await _isSourceAvailable(lockPath)) {
      validLockPath = lockPath;
      lockAdaptive = await extractAdaptiveColors(lockPath);
    }

    state = CustomBackgroundState(
      imagePath: validPath,
      adaptive: adaptive,
      lockImagePath: validLockPath,
      lockAdaptive: lockAdaptive,
      scrimOpacity: opacity,
    );
  }

  Future<bool> _isSourceAvailable(String source) async {
    if (AuraPresetWallpaper.byId(source) != null) return true;
    if (source.startsWith('http://') || source.startsWith('https://') || source.startsWith('data:image/')) {
      return true;
    }
    if (kIsWeb) return false;
    return File(source).exists();
  }

  Future<void> setImagePath(String path) async {
    if (!await _isSourceAvailable(path)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefPathKey, path);
    final adaptive = await extractAdaptiveColors(path);
    state = state.copyWith(imagePath: path, adaptive: adaptive);
  }

  Future<void> clearImage() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefPathKey);
    state = state.copyWith(clearImage: true, clearAdaptive: true);
  }

  Future<void> setLockImagePath(String path) async {
    if (!await _isSourceAvailable(path)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLockPathKey, path);
    final adaptive = await extractAdaptiveColors(path);
    state = state.copyWith(lockImagePath: path, lockAdaptive: adaptive);
  }

  Future<void> clearLockImage() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefLockPathKey);
    state = state.copyWith(clearLockImage: true, clearLockAdaptive: true);
  }

  Future<void> setScrimOpacity(double opacity) async {
    final clamped = opacity.clamp(0.45, 0.95);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefOpacityKey, clamped);
    state = state.copyWith(scrimOpacity: clamped);
  }

  /// Extracts adaptive colors from preset bytes or local file bytes.
  static Future<AdaptiveBgColors?> extractAdaptiveColors(String source) async {
    try {
      Uint8List? bytes = presetBytesFor(source);
      if (bytes == null && !kIsWeb && !source.startsWith('http')) {
        bytes = await File(source).readAsBytes();
      }
      if (bytes == null) return null;

      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 48,
        targetHeight: 48,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (data == null) return null;

      return _analyzeRgba(data);
    } catch (_) {
      return null;
    }
  }

  static AdaptiveBgColors _analyzeRgba(ByteData data) {
    final length = data.lengthInBytes;
    var rSum = 0.0;
    var gSum = 0.0;
    var bSum = 0.0;
    var lumSum = 0.0;
    var count = 0;

    var bestScore = -1.0;
    var bestColor = const Color(0xFF38BDF8);

    for (var i = 0; i + 3 < length; i += 4) {
      final r = data.getUint8(i);
      final g = data.getUint8(i + 1);
      final b = data.getUint8(i + 2);
      final a = data.getUint8(i + 3);
      if (a < 128) continue;

      rSum += r;
      gSum += g;
      bSum += b;
      count++;

      final color = Color.fromARGB(255, r, g, b);
      final lum = color.computeLuminance();
      lumSum += lum;

      final hsl = HSLColor.fromColor(color);
      final lightnessPenalty = 1.0 - (hsl.lightness - 0.52).abs() * 1.4;
      final score = hsl.saturation * math.max(0.0, lightnessPenalty);
      if (score > bestScore) {
        bestScore = score;
        bestColor = hsl
            .withSaturation(hsl.saturation.clamp(0.55, 0.92))
            .withLightness(hsl.lightness.clamp(0.45, 0.65))
            .toColor();
      }
    }

    if (count == 0) {
      return const AdaptiveBgColors(
        accent: Color(0xFF38BDF8),
        scrimTint: Color(0xFF0E1420),
        borderTint: Color(0xFF283548),
        isImageBright: false,
      );
    }

    final avgLum = lumSum / count;
    final avgColor = Color.fromARGB(
      255,
      (rSum / count).round().clamp(0, 255),
      (gSum / count).round().clamp(0, 255),
      (bSum / count).round().clamp(0, 255),
    );
    final avgHsl = HSLColor.fromColor(avgColor);
    final isBright = avgLum > 0.45;

    final scrimTint = avgHsl
        .withSaturation((avgHsl.saturation * 0.45).clamp(0.05, 0.35))
        .withLightness(isBright ? 0.94 : 0.08)
        .toColor();

    final borderTint = HSLColor.fromColor(bestColor)
        .withSaturation(0.40)
        .withLightness(isBright ? 0.72 : 0.28)
        .toColor();

    return AdaptiveBgColors(
      accent: bestColor,
      scrimTint: scrimTint,
      borderTint: borderTint,
      isImageBright: isBright,
    );
  }

  /// Generates a smooth 160x96 24-bit BMP wallpaper in memory so built-in
  /// presets work offline on Web, Windows, and Android without asset files.
  static Uint8List _generatePresetBmp(AuraPresetWallpaper preset) {
    const w = 160;
    const h = 96;
    const rowSize = w * 3; // 480, already multiple of 4
    const pixelBytes = rowSize * h;
    const headerSize = 54;
    final bytes = Uint8List(headerSize + pixelBytes);
    final bd = ByteData.sublistView(bytes);

    // BMP File Header
    bytes[0] = 0x42; // 'B'
    bytes[1] = 0x4D; // 'M'
    bd.setUint32(2, headerSize + pixelBytes, Endian.little);
    bd.setUint32(10, headerSize, Endian.little);

    // DIB Header (BITMAPINFOHEADER)
    bd.setUint32(14, 40, Endian.little);
    bd.setInt32(18, w, Endian.little);
    bd.setInt32(22, h, Endian.little);
    bd.setUint16(26, 1, Endian.little);
    bd.setUint16(28, 24, Endian.little);
    bd.setUint32(34, pixelBytes, Endian.little);

    final (topLeft, topRight, botLeft, botRight) = switch (preset) {
      AuraPresetWallpaper.mountain => (
          const Color(0xFF0A192F),
          const Color(0xFF1E3A8A),
          const Color(0xFF0F172A),
          const Color(0xFF0EA5E9),
        ),
      AuraPresetWallpaper.cyberpunk => (
          const Color(0xFF1A0B2E),
          const Color(0xFF701A75),
          const Color(0xFF090D16),
          const Color(0xFF06B6D4),
        ),
      AuraPresetWallpaper.forest => (
          const Color(0xFF052E16),
          const Color(0xFF065F46),
          const Color(0xFF071A12),
          const Color(0xFF10B981),
        ),
      AuraPresetWallpaper.sunset => (
          const Color(0xFF2E1065),
          const Color(0xFFEA580C),
          const Color(0xFF1C1917),
          const Color(0xFFF59E0B),
        ),
    };

    for (var y = 0; y < h; y++) {
      final ty = 1.0 - (y / (h - 1)); // BMP is bottom-up
      for (var x = 0; x < w; x++) {
        final tx = x / (w - 1);
        final top = Color.lerp(topLeft, topRight, tx)!;
        final bot = Color.lerp(botLeft, botRight, tx)!;
        var c = Color.lerp(top, bot, ty)!;

        // Subtle mountain / horizon wave silhouette
        final ridge = 0.58 + 0.08 * math.sin(tx * 7.0) + 0.04 * math.cos(tx * 15.0);
        if (ty > ridge) {
          c = Color.lerp(c, const Color(0xFF05070B), 0.55)!;
        }

        final idx = headerSize + y * rowSize + x * 3;
        bytes[idx] = (c.b * 255).round().clamp(0, 255);
        bytes[idx + 1] = (c.g * 255).round().clamp(0, 255);
        bytes[idx + 2] = (c.r * 255).round().clamp(0, 255);
      }
    }
    return bytes;
  }
}
