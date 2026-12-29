import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'app_motion.dart';

/// 详情页氛围底光（Ambient Tint）提取与克制钳位工具。
///
/// 遵循 DESIGN v2.0「私人影院」10% Accent 上限：
/// 仅从剧照/海报提取代表色相并钳位至低饱和、中等明度区间，最终叠加透明度严格 ≤ 0.10，
/// 避免出现艳俗彩色背景或破坏正文字体可读性。
abstract final class AmbientTint {
  static const int _maxCacheEntries = 48;
  static final LinkedHashMap<String, Color?> _cache =
      LinkedHashMap<String, Color?>();

  /// 将任意原始采样色钳位为极克制的影院暗场氛围色（低饱和、柔和明度）。
  static Color clampAmbientTint(Color raw) {
    final hsl = HSLColor.fromColor(raw);
    final sat = hsl.saturation < 0.08
        ? hsl.saturation
        : hsl.saturation.clamp(0.14, 0.34);
    final light = hsl.lightness.clamp(0.38, 0.54);
    return hsl.withSaturation(sat).withLightness(light).toColor();
  }

  /// 从 RGBA 像素缓冲区提取低饱和代表色；全黑/全白/透明图返回 `null`。
  static Color? extractFromRgba(Uint8List rgba, int width, int height) {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return null;
    }

    // 12-bin 色相直方图：对中等明度且有一定饱和度的像素按饱和度加权，
    // 避开暗场黑边与过曝高光。
    const binCount = 12;
    final binWeight = List<double>.filled(binCount, 0);
    final binR = List<double>.filled(binCount, 0);
    final binG = List<double>.filled(binCount, 0);
    final binB = List<double>.filled(binCount, 0);

    var fallbackWeight = 0.0;
    var fallbackR = 0.0;
    var fallbackG = 0.0;
    var fallbackB = 0.0;

    final totalPixels = width * height;
    final stride = totalPixels > 900 ? (totalPixels ~/ 900) : 1;

    for (var i = 0; i < totalPixels; i += stride) {
      final offset = i * 4;
      final a = rgba[offset + 3];
      if (a < 160) continue;

      final r = rgba[offset];
      final g = rgba[offset + 1];
      final b = rgba[offset + 2];
      final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));

      if (hsl.lightness < 0.12 || hsl.lightness > 0.90) continue;

      fallbackWeight += 1.0;
      fallbackR += r;
      fallbackG += g;
      fallbackB += b;

      if (hsl.saturation < 0.10) continue;

      final bin = ((hsl.hue / 30.0).floor()) % binCount;
      // 偏向中明度（~0.48）和有一定饱和度的影院主题色
      final lumFactor = 1.0 - (hsl.lightness - 0.48).abs();
      final weight = (0.35 + hsl.saturation) * (0.4 + lumFactor);
      binWeight[bin] += weight;
      binR[bin] += r * weight;
      binG[bin] += g * weight;
      binB[bin] += b * weight;
    }

    var bestBin = -1;
    var bestWeight = 0.0;
    for (var i = 0; i < binCount; i++) {
      if (binWeight[i] > bestWeight) {
        bestWeight = binWeight[i];
        bestBin = i;
      }
    }

    Color? raw;
    if (bestBin >= 0 && bestWeight > 0) {
      raw = Color.fromARGB(
        255,
        (binR[bestBin] / bestWeight).round().clamp(0, 255),
        (binG[bestBin] / bestWeight).round().clamp(0, 255),
        (binB[bestBin] / bestWeight).round().clamp(0, 255),
      );
    } else if (fallbackWeight > 0) {
      raw = Color.fromARGB(
        255,
        (fallbackR / fallbackWeight).round().clamp(0, 255),
        (fallbackG / fallbackWeight).round().clamp(0, 255),
        (fallbackB / fallbackWeight).round().clamp(0, 255),
      );
    }

    if (raw == null) return null;
    return clampAmbientTint(raw);
  }

  /// 读取已缓存的提取色（同步命中，零闪烁）。
  static Color? cachedForUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    return _cache[url];
  }

  /// 从缓存网络图异步采样低分辨率缩略图提取氛围底光，失败静默返回 `null`。
  static Future<Color?> extractFromNetwork(
    String? url, {
    Map<String, String>? headers,
  }) async {
    final normalized = url?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    if (_cache.containsKey(normalized)) {
      final hit = _cache.remove(normalized);
      _cache[normalized] = hit;
      return hit;
    }

    try {
      final provider = ResizeImage(
        CachedNetworkImageProvider(normalized, headers: headers),
        width: 24,
        height: 24,
        allowUpscaling: false,
      );
      final completer = Completer<ui.Image?>();
      final stream = provider.resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.complete(info.image);
        },
        onError: (_, __) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      stream.addListener(listener);

      final image = await completer.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          stream.removeListener(listener);
          return null;
        },
      );
      if (image == null) return null;

      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final w = image.width;
      final h = image.height;
      image.dispose();
      if (bytes == null) return null;

      final color = extractFromRgba(bytes.buffer.asUint8List(), w, h);
      _putCache(normalized, color);
      return color;
    } catch (_) {
      return null;
    }
  }

  static void _putCache(String url, Color? color) {
    _cache.remove(url);
    _cache[url] = color;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }
}

/// 详情页顶部的极克制低饱和氛围底光层（最大透明度 ≤ 0.095，纯黑 OLED 自动跳过）。
class DetailAmbientTintLayer extends StatefulWidget {
  const DetailAmbientTintLayer({
    super.key,
    required this.imageUrl,
    this.headers,
  });

  final String? imageUrl;
  final Map<String, String>? headers;

  @override
  State<DetailAmbientTintLayer> createState() => _DetailAmbientTintLayerState();
}

class _DetailAmbientTintLayerState extends State<DetailAmbientTintLayer> {
  Color? _tint;

  @override
  void initState() {
    super.initState();
    _tint = AmbientTint.cachedForUrl(widget.imageUrl);
    _resolve();
  }

  @override
  void didUpdateWidget(covariant DetailAmbientTintLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _tint = AmbientTint.cachedForUrl(widget.imageUrl);
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final url = widget.imageUrl;
    if (url == null || url.isEmpty) return;
    final extracted = await AmbientTint.extractFromNetwork(
      url,
      headers: widget.headers,
    );
    if (!mounted || widget.imageUrl != url) return;
    if (extracted != _tint) {
      setState(() => _tint = extracted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 尊重纯黑 OLED 主题与亮色主题，不叠加脏色
    if (cs.surface == Colors.black || cs.brightness != Brightness.dark) {
      return const SizedBox.shrink();
    }
    final color = _tint;
    final duration = AppMotion.effectiveDuration(context, AppMotion.slow);

    return IgnorePointer(
      child: AnimatedContainer(
        duration: duration,
        curve: AppMotion.decelerate,
        decoration: BoxDecoration(
          gradient: color == null
              ? null
              : RadialGradient(
                  center: const Alignment(-0.55, -0.35),
                  radius: 1.15,
                  colors: [
                    color.withValues(alpha: 0.095),
                    color.withValues(alpha: 0.045),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.48, 1.0],
                ),
        ),
      ),
    );
  }
}
