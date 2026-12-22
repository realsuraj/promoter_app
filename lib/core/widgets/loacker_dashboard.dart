import 'package:flutter/material.dart';

import 'loacker_brand.dart';

/// Keep dashboard controls together, followed by details in one scroll view.
class LoackerHomeLayout extends StatelessWidget {
  const LoackerHomeLayout({
    super.key,
    required this.headerBuilder,
    required this.punchBuilder,
    required this.summary,
    required this.action,
  });

  final Widget Function(bool compact) headerBuilder;
  final Widget Function(double tileHeight, bool compact) punchBuilder;
  final Widget summary;
  final Widget action;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final wide =
          bounds.maxWidth >= 600 && bounds.maxWidth > bounds.maxHeight * 1.2;
      final compact = bounds.maxHeight < 560;
      final gap = compact ? 6.0 : 10.0;
      final padding = bounds.maxWidth < 600 ? 11.0 : 24.0;
      final summaryHeight = compact ? 58.0 : 76.0;
      final tileHeight = compact ? 68.0 : 100.0;
      final buttonHeight = compact ? 44.0 : 54.0;
      if (wide) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: ClampingScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: bounds.maxHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: padding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            headerBuilder(true),
                            const SizedBox(height: 4),
                            SizedBox(height: 48, child: summary),
                          ],
                        ),
                      ),
                      SizedBox(width: padding),
                      Expanded(
                        child: Column(
                          children: [
                            punchBuilder(72, true),
                            const SizedBox(height: 6),
                            SizedBox(
                              height: 48,
                              width: double.infinity,
                              child: action,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: bounds.maxHeight),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              padding,
              compact ? 2 : 10,
              padding,
              compact ? 0 : 12,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                KeyedSubtree(
                  key: const ValueKey('home-location-section'),
                  child: headerBuilder(compact),
                ),
                Padding(
                  padding: EdgeInsets.only(top: gap),
                  child: punchBuilder(tileHeight, compact),
                ),
                Padding(
                  padding: EdgeInsets.only(top: gap),
                  child: SizedBox(
                    key: const ValueKey('home-summary-section'),
                    height: summaryHeight,
                    child: summary,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(top: gap),
                  child: SizedBox(
                    key: const ValueKey('home-action-section'),
                    height: buttonHeight,
                    width: double.infinity,
                    child: action,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class LoackerGreeting extends StatelessWidget {
  const LoackerGreeting({
    super.key,
    required this.name,
    required this.kiosk,
    this.compact = false,
  });
  final String name;
  final String kiosk;
  final bool compact;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(4, 0, 4, compact ? 4 : 12),
    child: Row(
      children: [
        CircleAvatar(
          radius: compact ? 18 : 23,
          backgroundColor: loackerRed,
          child: Icon(
            Icons.person,
            size: compact ? 26 : 30,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hello, $name',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 16 : 18,
                  fontWeight: FontWeight.w700,
                  color: loackerInk,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Promoter · $kiosk',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF6E7181), fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class LoackerLocationRow extends StatelessWidget {
  const LoackerLocationRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.trailing,
  });
  final IconData icon;
  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 25, color: loackerRed),
      const SizedBox(width: 13),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Color(0xFF737686)),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: loackerInk,
              ),
            ),
          ],
        ),
      ),
      if (trailing != null) trailing!,
    ],
  );
}

class LoackerPunchTile extends StatelessWidget {
  const LoackerPunchTile({
    super.key,
    required this.filled,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onPressed,
    this.height = 104,
    this.subtitleWidget,
  });
  final bool filled;
  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback? onPressed;
  final double height;
  final Widget? subtitleWidget;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: height),
    child: FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: Size.fromHeight(height),
        padding: EdgeInsets.symmetric(
          horizontal: 6,
          vertical: height < 90 ? 3 : 12,
        ),
        backgroundColor: filled ? loackerRed : Colors.white,
        foregroundColor: filled ? Colors.white : loackerRed,
        disabledBackgroundColor:
            filled ? const Color(0xFFF2CBCB) : Colors.white,
        disabledForegroundColor: const Color(0xFFAD8282),
        side: const BorderSide(color: loackerRed),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: height < 90 ? 20 : 23),
          SizedBox(height: height < 90 ? 3 : 6),
          Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 3),
          subtitleWidget ??
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                ),
              ),
        ],
      ),
    ),
  );
}

class LoackerShortcut extends StatelessWidget {
  const LoackerShortcut({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.description,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final String? description;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: description ?? label,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: loackerRed,
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        minimumSize: const Size(0, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 21),
          const SizedBox(height: 3),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    ),
  );
}

class LoackerShortcutRow extends StatelessWidget {
  const LoackerShortcutRow({super.key, required this.actions});
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('home-shortcuts'),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: const Color(0xFFE4DEDC)),
    ),
    child: Row(
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0)
            Container(width: 1, height: 36, color: const Color(0xFFE4DEDC)),
          Expanded(child: actions[i]),
        ],
      ],
    ),
  );
}
