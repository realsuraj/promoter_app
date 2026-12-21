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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: _TimerValue('Inside kiosk', time.inside)),
              Expanded(child: _TimerValue('Outside kiosk', time.outside)),
            ],
          ),
          const SizedBox(height: 4),
          Text(status, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class _TimerValue extends StatelessWidget {
  const _TimerValue(this.label, this.duration);

  final String label;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return Column(
      children: [
        Text(label, textAlign: TextAlign.center),
        Text(
          '$hours:$minutes:$seconds',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
