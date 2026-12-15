import 'package:flutter/material.dart';

import '../../../core/widgets/loacker_page.dart';

class CoordinateApprovalBadge extends StatelessWidget {
  const CoordinateApprovalBadge({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: const LoackerBadge(
      label: 'Kiosk coordinates approved by admin',
      icon: Icons.check_circle,
      color: Color(0xFF276720),
      background: Color(0xFFE4F4DE),
      fontSize: 11,
    ),
  );
}
