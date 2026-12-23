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

  static const artwork = AssetImage('assets/loacker/splash_welcome.png');
  static const _splashRed = Color(0xFF390605);

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: _splashRed,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
    child: Scaffold(
      backgroundColor: _splashRed,
      body: LayoutBuilder(
        builder: (context, bounds) {
          final wide = bounds.maxWidth > bounds.maxHeight * 1.2;
          final scene = Image(
            image: artwork,
            fit: BoxFit.cover,
            alignment: Alignment(0, wide ? .46 : .30),
            excludeFromSemantics: true,
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              if (wide)
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: bounds.maxWidth * .40,
                  right: 0,
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback:
                        (bounds) => const LinearGradient(
                          colors: [Colors.transparent, Colors.white],
                          stops: [0, .20],
                        ).createShader(bounds),
                    child: scene,
                  ),
                )
              else
                Transform.scale(scale: 1.08, child: scene),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x20390605),
                      Colors.transparent,
                      Color(0xB3390605),
                    ],
                    stops: [0, .71, 1],
                  ),
                ),
              ),
              Positioned.fill(
                right: wide ? bounds.maxWidth * .55 : 0,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Align(
                      alignment: Alignment(0, wide ? -.32 : -.66),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _SplashUdiWordmark(
                            width: math.min(
                              bounds.maxWidth * (wide ? .20 : .37),
                              148,
                            ),
                          ),
                          const SizedBox(height: 14),
                          const ExcludeSemantics(
                            child: Text(
                              'Workspace loading',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFFFFE5DB),
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                letterSpacing: .5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Align(
                      alignment: Alignment(0, wide ? .42 : .86),
                      child: const SizedBox(
                        width: 84,
                        child: LinearProgressIndicator(
                          minHeight: 4,
                          borderRadius: BorderRadius.all(Radius.circular(2)),
                          color: Colors.white,
                          backgroundColor: Color(0x59FFFFFF),
                          semanticsLabel: 'Workspace loading',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class _SplashUdiWordmark extends StatelessWidget {
  const _SplashUdiWordmark({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'UDI',
    image: true,
    child: SizedBox(
      width: width,
      child: const FittedBox(
        child: ClipPath(
          clipper: _SplashUdiClipper(),
          child: SizedBox(
            width: 610,
            height: 256,
            child: Stack(
              children: [
                Positioned(
                  top: -112,
                  left: 0,
                  width: 1472,
                  height: 579,
                  child: Image(
                    image: AssetImage('assets/branding/udi_kiosk_wordmark.png'),
                    excludeFromSemantics: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _SplashUdiClipper extends CustomClipper<Path> {
  const _SplashUdiClipper();

  @override
  Path getClip(Size size) =>
      Path()
        // Trace the gap between the original UDI lettering and its underline.
        ..addPolygon(const [
          Offset(0, 0),
          Offset(610, 0),
          Offset(610, 232),
          Offset(330, 247),
          Offset(215, 256),
          Offset(0, 256),
        ], true);

  @override
  bool shouldReclip(_SplashUdiClipper oldClipper) => false;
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
