import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const loackerRed = Color(0xFFC81020);
const loackerInk = Color(0xFF192134);
const loackerPaper = Color(0xFFFFFCFA);

class UdiEmployerLogo extends StatelessWidget {
  const UdiEmployerLogo({super.key, this.width = 130});

  final double width;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/branding/udi_kiosk_wordmark.png',
    width: width,
    fit: BoxFit.contain,
    semanticLabel: 'UDI Kiosk',
  );
}

/// Separate artwork layers keep the brand full bleed at any phone aspect ratio.
class LoackerLandscape extends StatelessWidget {
  const LoackerLandscape({super.key, this.fit = BoxFit.cover});
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback:
        (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.white, Colors.white],
          stops: [0, .08, 1],
        ).createShader(bounds),
    child: Image.asset(
      'assets/loacker/mountains.png',
      fit: fit,
      alignment: Alignment.bottomCenter,
      excludeFromSemantics: true,
    ),
  );
}

class LoackerWaves extends StatelessWidget {
  const LoackerWaves({super.key, this.cream = false});

  final bool cream;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _BrandWavesPainter(cream: cream),
    size: Size.infinite,
  );
}

class _BrandWavesPainter extends CustomPainter {
  const _BrandWavesPainter({required this.cream});

  final bool cream;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final back =
        Path()
          ..moveTo(0, h * .48)
          ..cubicTo(w * .27, -h * .1, w * .6, h * .94, w, h * .08)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(back, Paint()..color = const Color(0xFFF9D3A8));
    final front =
        Path()
          ..moveTo(0, cream ? h * .72 : h * .18)
          ..cubicTo(w * .38, h * 1.1, w * .63, h * .97, w, h * .4)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
    canvas.drawPath(
      front,
      Paint()..color = cream ? const Color(0xFFF6E1C4) : loackerRed,
    );
    if (!cream) {
      canvas.drawPath(
        Path()
          ..moveTo(0, h * .18)
          ..cubicTo(w * .38, h * 1.1, w * .63, h * .97, w, h * .4),
        Paint()
          ..color = const Color(0xFFFFDEA5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_BrandWavesPainter oldDelegate) =>
      oldDelegate.cream != cream;
}

class LoackerSplash extends StatelessWidget {
  const LoackerSplash({super.key});

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: const Color(0xFF98060A),
    ),
    child: Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF98060A), Color(0xFFD6000D), Color(0xFF9C060B)],
            stops: [0, .55, 1],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final w = bounds.maxWidth;
            final h = bounds.maxHeight;
            final wide = w > h * 1.2;
            final waferWidth = math.min(w * .90, h * (wide ? .65 : .58));
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: h * (wide ? .13 : .245),
                  left: 0,
                  right: 0,
                  height: h * (wide ? .53 : .35),
                  child: const CustomPaint(
                    foregroundPainter: _SplashLandscapeTrim(),
                    child: ClipPath(
                      clipper: _SplashLandscapeClipper(),
                      child: LoackerLandscape(fit: BoxFit.fill),
                    ),
                  ),
                ),
                const Positioned.fill(
                  child: CustomPaint(painter: _SplashRibbons()),
                ),
                Positioned(
                  top: h * (wide ? .36 : .422),
                  left: (w - waferWidth) / 2,
                  width: waferWidth,
                  height: h * (wide ? .40 : .29),
                  child: Image.asset(
                    'assets/loacker/wafers.png',
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                  ),
                ),
                Positioned(
                  top: h * .845,
                  left: (w - 84) / 2,
                  width: 84,
                  child: const LinearProgressIndicator(
                    minHeight: 4,
                    borderRadius: BorderRadius.all(Radius.circular(2)),
                    color: Colors.white,
                    backgroundColor: Color(0x59FFFFFF),
                    semanticsLabel: 'Loading',
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

Path _splashLandscapeEdge(Size size) =>
    Path()
      ..moveTo(0, size.height * .98)
      ..cubicTo(
        size.width * .36,
        size.height * .92,
        size.width * .72,
        size.height * .87,
        size.width,
        size.height * .83,
      );

class _SplashLandscapeClipper extends CustomClipper<Path> {
  const _SplashLandscapeClipper();

  @override
  Path getClip(Size size) =>
      _splashLandscapeEdge(size)
        ..lineTo(size.width, 0)
        ..lineTo(0, 0)
        ..close();

  @override
  bool shouldReclip(_SplashLandscapeClipper oldClipper) => false;
}

class _SplashLandscapeTrim extends CustomPainter {
  const _SplashLandscapeTrim();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    _splashLandscapeEdge(size),
    Paint()
      ..color = const Color(0xFFF4BD72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2,
  );

  @override
  bool shouldRepaint(_SplashLandscapeTrim oldDelegate) => false;
}

class _SplashRibbons extends CustomPainter {
  const _SplashRibbons();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final top =
        Path()
          ..moveTo(0, h * .134)
          ..cubicTo(w * .12, h * .17, w * .48, h * .05, w * .81, 0)
          ..cubicTo(w * .47, h * .056, w * .14, h * .16, 0, h * .192)
          ..close();
    final bottom =
        Path()
          ..moveTo(0, h * .902)
          ..cubicTo(w * .30, h * .974, w * .64, h * .919, w, h * .822)
          ..lineTo(w, h * .876)
          ..cubicTo(w * .68, h * .904, w * .46, h * 1.016, 0, h * .905)
          ..close();

    final gold =
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xFFFFB44E), Color(0xFFFFEBBE), Color(0xFFFFB04A)],
          ).createShader(Offset.zero & size);
    canvas.drawPath(top, gold);
    canvas.drawPath(bottom, gold);
  }

  @override
  bool shouldRepaint(_SplashRibbons oldDelegate) => false;
}

class LoackerLoginLayout extends StatelessWidget {
  const LoackerLoginLayout({
    super.key,
    required this.form,
    this.title = "Promoter Login",
    this.employeeLogin = false,
  });
  final Widget form;
  final String title;
  final bool employeeLogin;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final wide =
          bounds.maxWidth > bounds.maxHeight * 1.2 && bounds.maxWidth >= 600;
      final compact = bounds.maxHeight < 620;
      final headerHeight = (bounds.maxHeight * (compact ? .26 : .30)).clamp(
        92.0,
        290.0,
      );
      final horizontalPadding = (bounds.maxWidth * .06).clamp(18.0, 36.0);
      final footerHeight = (bounds.maxHeight * .14).clamp(32.0, 145.0);
      final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            this.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 21 : 23,
              fontWeight: FontWeight.w700,
              color: loackerInk,
              letterSpacing: -.4,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter your credentials to continue',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Color(0xFF626578)),
          ),
          SizedBox(height: compact ? 16 : 24),
          form,
        ],
      );
      Widget header(double height, {bool side = false}) => SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFA90615), Color(0xFFE51A24)],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: height * .61,
                child: const LoackerLandscape(fit: BoxFit.fill),
              ),
              Positioned(
                top: height * (side ? .10 : .035),
                left: 0,
                right: 0,
                child: Center(
                  child: Image.asset(
                    employeeLogin
                        ? 'assets/branding/udi_employer_logo.png'
                        : 'assets/branding/udi_kiosk_logo.png',
                    width: math.min(
                      side
                          ? bounds.maxWidth * .36
                          : math.min(bounds.maxWidth * .76, height * 1.55),
                      320,
                    ),
                    fit: BoxFit.contain,
                    semanticLabel: employeeLogin ? 'UDI Employer' : 'UDI Kiosk',
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (wide) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  header(bounds.maxHeight, side: true),
                  Positioned(
                    bottom: 14,
                    left: 12,
                    right: 12,
                    height: bounds.maxHeight * .32,
                    child: Image.asset(
                      'assets/loacker/wafers.png',
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 6,
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: bounds.maxHeight),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 6,
                      ),
                      child: title,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      }
      return SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: bounds.maxHeight),
          child: IntrinsicHeight(
            child: Column(
              children: [
                // The white panel overlaps only the artwork, never the form.
                SizedBox(
                  height: headerHeight,
                  child: Stack(
                    children: [
                      Positioned.fill(child: header(headerHeight)),
                      Positioned(
                        bottom: -1,
                        left: 0,
                        right: 0,
                        height: 22,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: loackerPaper,
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(28),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    compact ? 8 : 16,
                    horizontalPadding,
                    0,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 410),
                      child: title,
                    ),
                  ),
                ),
                if (!keyboardOpen) ...[
                  const Spacer(),
                  SizedBox(
                    height: footerHeight,
                    width: double.infinity,
                    child: Stack(
                      children: [
                        const Positioned.fill(child: LoackerWaves(cream: true)),
                        Positioned(
                          right: bounds.maxWidth * .015,
                          bottom: 0,
                          width: math.min(bounds.maxWidth * .64, 280),
                          height: footerHeight,
                          child: Image.asset(
                            'assets/loacker/wafers.png',
                            fit: BoxFit.contain,
                            alignment: Alignment.bottomRight,
                            excludeFromSemantics: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else
                  const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      );
    },
  );
}
