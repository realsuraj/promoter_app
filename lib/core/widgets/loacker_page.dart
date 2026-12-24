import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'loacker_brand.dart';

const loackerAccent = Color(0xFFDF000C);
const loackerBlush = Color(0xFFFFE3E5);
const loackerPageInk = Color(0xFF111226);
const loackerHeaderHeight = 54.0;
const loackerContentRadius = 22.0;
const loackerPagePadding = EdgeInsets.fromLTRB(12, 12, 12, 24);

/// Shared compact masthead and curved content surface for the main pages.
class LoackerPage extends StatelessWidget {
  const LoackerPage({
    super.key,
    required this.title,
    required this.child,
    this.actions,
    this.subtitle,
    this.leading,
  });

  final String title;
  final Widget child;
  final List<Widget>? actions;
  final String? subtitle;
  final Widget? leading;

  void _showUpdates(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder:
          (context) => const SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Updates',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Your administrator supplies product and profile updates. Import their latest access file to refresh your app.',
                  ),
                ],
              ),
            ),
          ),
    );
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
    child: Scaffold(
      backgroundColor: const Color(0xFFFFFCFC),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient:
              subtitle == null
                  ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment(-1, -.65),
                    colors: [Color(0xFFB6000C), Color(0xFFE60012)],
                  )
                  : const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Color(0xFFA90012),
                      Color(0xFFD50018),
                      Color(0xFFF01833),
                    ],
                  ),
        ),
        child: Column(
          children: [
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: SizedBox(
                  key: const ValueKey('loacker-header'),
                  height: subtitle == null ? loackerHeaderHeight : 64,
                  child: IconButtonTheme(
                    data: IconButtonThemeData(
                      style: IconButton.styleFrom(
                        foregroundColor: Colors.white,
                      ),
                    ),
                    child: IconTheme(
                      data: const IconThemeData(color: Colors.white),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.start,
                        children: [
                          if (leading != null) ...[
                            leading!,
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child:
                                subtitle == null
                                    ? const Align(
                                      alignment: Alignment.centerLeft,
                                      child: UdiEmployerLogo(width: 132),
                                    )
                                    : Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 20,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        Text(
                                          subtitle!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFFFFD5DA),
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                          ),
                          if (actions != null)
                            ...actions!
                          else
                            IconButton(
                              tooltip: 'Updates',
                              onPressed: () => _showUpdates(context),
                              icon: const Icon(
                                Icons.notifications_none_rounded,
                                size: 29,
                                color: Colors.white,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _ScrollSurface(
                child: ColoredBox(
                  color: const Color(0xFFFFFCFC),
                  child: Semantics(
                    label: title,
                    explicitChildNodes: true,
                    child: DefaultTextStyle.merge(
                      style: const TextStyle(color: loackerPageInk),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ScrollSurface extends StatefulWidget {
  const _ScrollSurface({required this.child});

  final Widget child;

  @override
  State<_ScrollSurface> createState() => _ScrollSurfaceState();
}

class _ScrollSurfaceState extends State<_ScrollSurface> {
  double _radius = loackerContentRadius;

  bool _updateRadius(ScrollMetrics metrics, int depth) {
    if (depth == 0 && metrics.axis == Axis.vertical) {
      final offset = metrics.pixels - metrics.minScrollExtent;
      final radius =
          (loackerContentRadius - offset)
              .clamp(0.0, loackerContentRadius)
              .toDouble();
      if (radius != _radius) setState(() => _radius = radius);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) => _updateRadius(event.metrics, event.depth),
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) => _updateRadius(event.metrics, event.depth),
          child: ClipRRect(
            key: const ValueKey('loacker-content'),
            borderRadius: BorderRadius.vertical(top: Radius.circular(_radius)),
            child: widget.child,
          ),
        ),
      );
}

class LoackerBoxIcon extends StatelessWidget {
  const LoackerBoxIcon({super.key, this.size = 27});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _BoxPainter()),
  );
}

class _BoxPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final outline =
        Path()
          ..moveTo(w * .5, h * .06)
          ..lineTo(w * .94, h * .28)
          ..lineTo(w * .94, h * .75)
          ..lineTo(w * .5, h * .98)
          ..lineTo(w * .06, h * .75)
          ..lineTo(w * .06, h * .28)
          ..close()
          ..moveTo(w * .06, h * .28)
          ..lineTo(w * .5, h * .51)
          ..lineTo(w * .94, h * .28)
          ..moveTo(w * .5, h * .51)
          ..lineTo(w * .5, h * .98);
    canvas.drawPath(
      outline,
      Paint()
        ..color = loackerAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_BoxPainter oldDelegate) => false;
}

class LoackerCard extends StatelessWidget {
  const LoackerCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.color = Colors.white,
    this.clipBehavior = Clip.antiAlias,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: clipBehavior,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(17),
      border: Border.all(color: const Color(0xFFE0DADA)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x09000000),
          blurRadius: 3,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: Padding(padding: padding, child: child),
  );
}

class LoackerBadge extends StatelessWidget {
  const LoackerBadge({
    super.key,
    required this.label,
    this.color = const Color(0xFFC00009),
    this.background = loackerBlush,
    this.icon,
    this.fontSize = 13,
  });

  final String label;
  final Color color;
  final Color background;
  final IconData? icon;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, color: color, size: 16),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class LoackerProductImage extends StatelessWidget {
  const LoackerProductImage({
    super.key,
    this.imageUrl,
    this.size = 74,
    this.fit = BoxFit.cover,
  });

  final String? imageUrl;
  final double size;
  final BoxFit fit;

  Widget _placeholder() => Container(
    width: size,
    height: size * 1.08,
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFF5F5F7), Color(0xFFEDEDEF)],
      ),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(
      Icons.image_outlined,
      size: size * .55,
      color: const Color(0xFFACACAF),
      semanticLabel: 'No product image',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(imageUrl ?? '');
    if (uri == null ||
        !uri.hasAuthority ||
        !['http', 'https'].contains(uri.scheme)) {
      return _placeholder();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: CachedNetworkImage(
        imageUrl: uri.toString(),
        width: size,
        height: size * 1.08,
        fit: fit,
        placeholder: (_, _) => _placeholder(),
        errorWidget: (_, _, _) => _placeholder(),
      ),
    );
  }
}
