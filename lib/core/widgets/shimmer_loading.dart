import 'package:flutter/material.dart';

import 'loacker_page.dart';

class ShimmerLoading extends StatefulWidget {
  const ShimmerLoading({super.key, this.label, required this.child});

  final String? label;
  final Widget child;

  @override
  State<ShimmerLoading> createState() => _ShimmerLoadingState();
}

class _ShimmerLoadingState extends State<ShimmerLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context)) {
      _animation.stop();
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _animation,
        child: widget.child,
        builder: (context, child) {
          if (!_animation.isAnimating) return child!;
          final sweep = _animation.value * 4 - 2;
          return ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback:
                (bounds) => LinearGradient(
                  begin: Alignment(sweep - 1, -.4),
                  end: Alignment(sweep + 1, .4),
                  colors: const [
                    Color(0xFFEDE4E5),
                    Color(0xFFF9F4F5),
                    Color(0xFFEDE4E5),
                  ],
                ).createShader(bounds),
            child: child,
          );
        },
      ),
    ),
  );
}

class ShimmerBar extends StatelessWidget {
  const ShimmerBar({
    super.key,
    required this.height,
    this.width,
    this.radius = 8,
  });

  final double height;
  final double? width;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    width: width ?? double.infinity,
    decoration: BoxDecoration(
      color: const Color(0xFFEDE4E5),
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

class ShimmerCardRows extends StatelessWidget {
  const ShimmerCardRows({super.key, required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Column(
      children: [
        for (var index = 0; index < count; index++)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : 10),
            child: const LoackerCard(
              child: ShimmerLoading(
                child: Row(
                  children: [
                    ShimmerBar(width: 46, height: 46, radius: 12),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FractionallySizedBox(
                            widthFactor: .75,
                            child: ShimmerBar(height: 14),
                          ),
                          SizedBox(height: 9),
                          FractionallySizedBox(
                            widthFactor: .45,
                            child: ShimmerBar(height: 10),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
