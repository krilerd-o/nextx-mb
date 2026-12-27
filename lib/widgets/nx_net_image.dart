import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// A picture from the network inside a page (chat, documents, forms): kept on disk between
/// launches and decoded no larger than it can be shown — a 12 MP photo decoded in full takes
/// ~48 MB, enough of them make a low-end phone stutter while scrolling.
class NxNetImage extends StatelessWidget {
  const NxNetImage(this.url, {super.key, this.width, this.height, this.fit, required this.errorBuilder});

  final String url;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final ImageErrorWidgetBuilder errorBuilder;

  @override
  Widget build(BuildContext context) {
    final w = width;
    // Twice the box for a cropped thumbnail (a wide photo fills it by its height);
    // without a width it can be as wide as the screen.
    final shown = w == null ? MediaQuery.sizeOf(context).width : math.max(w, height ?? 0) * 2;
    final px = (shown * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(16, 2560);
    return Image(
      image: ResizeImage(CachedNetworkImageProvider(url), width: px),
      width: w,
      height: height,
      fit: fit,
      errorBuilder: errorBuilder,
    );
  }
}
