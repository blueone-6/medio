import 'package:flutter/material.dart';

/// 首页全幅主舞台标题：优先展示 Emby 透明横版艺术字 Logo（受 maxWidth/maxHeight 约束，
/// 遵循轻流量服务器按需降采样红线），无 Logo 或加载失败时无缝回退至高对比文本标题。
class HomeHeroLogoOrTitle extends StatelessWidget {
  const HomeHeroLogoOrTitle({
    super.key,
    required this.title,
    required this.logoUrl,
    required this.headers,
    required this.textStyle,
    this.maxHeight = 58,
    this.maxWidth = 340,
    this.alignment = Alignment.centerLeft,
    this.textAlign = TextAlign.left,
    this.maxLines = 2,
  });

  final String title;
  final String? logoUrl;
  final Map<String, String>? headers;
  final TextStyle textStyle;
  final double maxHeight;
  final double maxWidth;
  final Alignment alignment;
  final TextAlign textAlign;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final fallback = Text(
      title,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      style: textStyle,
    );

    final url = logoUrl?.trim();
    if (url == null || url.isEmpty) return fallback;

    final dpr = MediaQuery.devicePixelRatioOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: maxHeight,
        maxWidth: maxWidth,
      ),
      child: Image.network(
        url,
        headers: headers,
        fit: BoxFit.contain,
        alignment: alignment,
        cacheWidth: (maxWidth * dpr).round(),
        cacheHeight: (maxHeight * dpr).round(),
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return fallback;
        },
      ),
    );
  }
}
