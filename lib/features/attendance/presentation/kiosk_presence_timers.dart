import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../sales/data/offline_sales_queue.dart';
import '../domain/kiosk_presence_time.dart';

class KioskPresenceTimers extends StatefulWidget {
  const KioskPresenceTimers({
    super.key,
    required this.queue,
    required this.ownerId,
    required this.presenceId,
    required this.punchedAt,
    required this.punchEnd,
  });

  final Future<OfflineSalesQueue> queue;
  final Future<String?> ownerId;
  final String? presenceId;
  final DateTime punchedAt;
  final DateTime punchEnd;

  @override
  State<KioskPresenceTimers> createState() => _KioskPresenceTimersState();
}

class _KioskPresenceTimersState extends State<KioskPresenceTimers>
    with WidgetsBindingObserver {
  List<KioskPresenceSample> _samples = const [];
  Timer? _timer;
  bool _reading = false;
  bool _readFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadSamples());
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      setState(() {});
      if (timer.tick % 5 == 0) unawaited(_loadSamples());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_loadSamples());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadSamples() async {
    if (_reading) return;
    _reading = true;
    try {
      final owner = await widget.ownerId;
      if (owner == null || !mounted) return;
      final queue = await widget.queue;
      final events = await queue.locationEvents(
        owner,
        capturedSince: widget.punchedAt,
      );
      if (!mounted) return;
      final samples =
          events
              .map(
                (fix) => KioskPresenceSample.forPunch(
                  fix.event,
                  fix.serverStatus,
                  presenceId: widget.presenceId,
                  punchedAt: widget.punchedAt,
                ),
              )
              .nonNulls
              .toList()
            ..sort((a, b) {
              final time = a.capturedAt.compareTo(b.capturedAt);
              return time == 0 ? a.sequence.compareTo(b.sequence) : time;
            });
      setState(() {
        _samples = samples;
        _readFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _readFailed = true);
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final time = KioskPresenceTime.at(
      _samples,
      now: DateTime.now().toUtc(),
      punchEnd: widget.punchEnd,
    );
    final status = switch (time.current) {
      KioskPresence.inside => 'GPS status: Inside kiosk',
      KioskPresence.outside => 'GPS status: Outside kiosk',
      KioskPresence.unknown =>
        _readFailed
            ? 'Could not read saved GPS samples'
            : 'Waiting for a GPS sample',
    };
    return Tooltip(
      message: status,
      child: Semantics(
        label: status,
        child: KioskTimerRow(inside: time.inside, outside: time.outside),
      ),
    );
  }
}

class KioskTimerRow extends StatelessWidget {
  const KioskTimerRow({
    super.key,
    this.inside = Duration.zero,
    this.outside = Duration.zero,
  });
  final Duration inside;
  final Duration outside;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: _TimerValue('Kiosk in', inside)),
      Container(width: 1, height: 20, color: const Color(0xFFE4DEDC)),
      Expanded(child: _TimerValue('Kiosk out', outside)),
    ],
  );
}

class _TimerValue extends StatelessWidget {
  const _TimerValue(this.label, this.duration);

  final String label;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(child: Text(label, style: const TextStyle(fontSize: 11))),
        const SizedBox(width: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$hours:$minutes',
            semanticsLabel:
                '${duration.inHours} hours ${duration.inMinutes % 60} minutes',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontSize: 16,
              fontFeatures: const [FontFeature.tabularFigures()],
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }
}
