import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class KioskIcon extends StatelessWidget {
  const KioskIcon(this.name, {super.key, this.size = 24, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/$name.svg',
    width: size,
    height: size,
    fit: BoxFit.contain,
    colorFilter:
        color == null ? null : ColorFilter.mode(color!, BlendMode.srcIn),
    semanticsLabel: name.replaceAll('_', ' '),
  );
}
