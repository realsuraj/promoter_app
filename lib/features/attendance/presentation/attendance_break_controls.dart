import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/widgets/loacker_dashboard.dart';

class AttendanceBreakControls extends StatefulWidget {
  const AttendanceBreakControls({
    super.key,
    required this.api,
    required this.presenceId,
    required this.online,
    required this.punchBusy,
    this.trailingActions = const [],
  });

  final ApiClient api;
  final String presenceId;
  final bool online;
  final bool punchBusy;
  final List<Widget> trailingActions;

  @override
  State<AttendanceBreakControls> createState() =>
      _AttendanceBreakControlsState();
}

class _AttendanceBreakControlsState extends State<AttendanceBreakControls>
    with WidgetsBindingObserver {
  Map<String, dynamic>? _status;
  Timer? _poll;
  Timer? _tick;
  Stopwatch? _countdownClock;
  int? _remainingAtSync;
  bool _loading = false;
  bool _saving = false;
  int _actionRevision = 0;
  String? _loadError;
  String? _actionMessage;

  Map<String, dynamic>? get _active =>
      _status?['activeBreak'] as Map<String, dynamic>?;

  int? get _remainingSeconds {
    final remaining = _remainingAtSync;
    return remaining == null
        ? null
        : max(0, remaining - _countdownClock!.elapsed.inSeconds);
  }

  void _applyStatus(Map<String, dynamic> status) {
    final previousId = _active?['id'];
    final previousRemaining = _remainingSeconds;
    _status = status;
    final active = _active;
    final planned = active?['plannedMinutes'] as int?;
    final elapsed = active?['durationSeconds'] as int?;
    _tick?.cancel();
    _tick = null;
    _countdownClock?.stop();
    _remainingAtSync = null;
    if (planned == null || elapsed == null) return;

    final remaining = max(0, planned * 60 - elapsed);
    _remainingAtSync =
        active?['id'] == previousId && previousRemaining != null
            ? min(remaining, previousRemaining)
            : remaining;
    _countdownClock = clock.stopwatch()..start();
    if (_remainingAtSync == 0) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() {});
      if (_remainingSeconds == 0) timer.cancel();
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_refresh());
      }
    });
  }

  @override
  void didUpdateWidget(covariant AttendanceBreakControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!oldWidget.online && widget.online) ||
        (oldWidget.punchBusy && !widget.punchBusy)) {
      unawaited(_refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {});
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _tick?.cancel();
    _countdownClock?.stop();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!widget.online || widget.punchBusy || _loading || _saving) return;
    _loading = true;
    final revision = _actionRevision;
    try {
      final status = await widget.api.breakStatus(widget.presenceId);
      if (mounted && revision == _actionRevision) {
        setState(() {
          _applyStatus(status);
          _loadError = null;
        });
      }
    } catch (_) {
      if (mounted && revision == _actionRevision) {
        setState(() => _loadError = 'Could not load breaks. Try again.');
      }
    } finally {
      _loading = false;
      if (mounted && revision != _actionRevision && _loadError != null) {
        unawaited(_refresh());
      }
    }
  }

  Future<void> _changeBreak(
    Future<Map<String, dynamic>> Function() save,
    String confirmation,
  ) async {
    if (_saving || widget.punchBusy || !widget.online) return;
    _actionRevision++;
    setState(() {
      _saving = true;
      _actionMessage = null;
    });
    try {
      final status = await save();
      if (!mounted) return;
      setState(() {
        _applyStatus(status);
        _loadError = null;
        _actionMessage = confirmation;
      });
    } catch (error) {
      if (!mounted) return;
      final response = error is DioException ? error.response?.data : null;
      final message = response is Map ? response['message'] : null;
      setState(() {
        _loadError = 'Refresh breaks to confirm the current status.';
        _actionMessage =
            message is String && message.isNotEmpty
                ? message
                : 'Could not confirm the break update. Check the current status before trying again.';
      });
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        if (_loadError != null) unawaited(_refresh());
      }
    }
  }

  Future<void> _chooseType(List<Map<String, dynamic>> types) async {
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder:
          (context) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                const ListTile(title: Text('Choose a break')),
                for (final type in types)
                  ListTile(
                    title: Text(type['label'] as String),
                    subtitle: switch (type['durationMinutes']) {
                      final int minutes => Text(_formatDuration(minutes)),
                      _ => null,
                    },
                    onTap: () => Navigator.pop(context, type),
                  ),
              ],
            ),
          ),
    );
    if (!mounted || selected == null) return;
    final id = const Uuid().v4();
    await _changeBreak(
      () => widget.api.startBreak(
        widget.presenceId,
        selected['id'] as String,
        id,
      ),
      '${selected['label']} started.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    final remaining = _remainingSeconds;
    final types =
        (_status?['types'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        const <Map<String, dynamic>>[];
    final started = DateTime.tryParse(active?['startedAt'] as String? ?? '');
    final enabled = widget.online && !widget.punchBusy && !_saving;
    final String? statusText;
    if (!widget.online) {
      statusText = 'Connect to the internet to start or end a break.';
    } else if (_loadError != null) {
      statusText = _loadError;
    } else if (_status == null) {
      statusText = 'Loading breaks…';
    } else if (_status?['punchSynced'] != true) {
      statusText = 'Breaks will be available after your punch-in syncs.';
    } else if (active == null && types.isEmpty) {
      statusText = 'Your manager has no break types enabled for you.';
    } else {
      statusText = null;
    }

    final compact = widget.trailingActions.isNotEmpty;
    final label =
        _saving
            ? 'Saving…'
            : active == null
            ? 'Take Break'
            : 'End Break';
    final icon = active == null ? Icons.coffee_outlined : Icons.play_arrow;
    final VoidCallback? action =
        !enabled || _loadError != null || statusText != null
            ? null
            : active == null
            ? () => _chooseType(types)
            : () => _changeBreak(
              () => widget.api.endBreak(active['id'] as String),
              'Break ended.',
            );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (active != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              started == null
                  ? '${active['label']} in progress'
                  : '${active['label']} started at ${DateFormat.jm().format(started.toLocal())}',
            ),
          ),
        if (remaining != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                Text(
                  _formatCountdown(remaining),
                  style: Theme.of(context).textTheme.headlineMedium,
                  semanticsLabel:
                      'Break time remaining: ${_formatCountdown(remaining)}',
                ),
                if (remaining == 0)
                  Semantics(
                    liveRegion: true,
                    child: const Text(
                      'Time’s up. Tap End Break when you return.',
                    ),
                  ),
              ],
            ),
          ),
        if (compact)
          LoackerShortcutRow(
            actions: [
              LoackerShortcut(
                icon: icon,
                label: label,
                description: statusText,
                onPressed:
                    action ??
                    (enabled &&
                            (_loadError != null ||
                                _status?['punchSynced'] == false)
                        ? _refresh
                        : null),
              ),
              ...widget.trailingActions,
            ],
          )
        else if (active != null || types.isNotEmpty)
          OutlinedButton.icon(
            onPressed:
                !enabled || _loadError != null
                    ? null
                    : active == null
                    ? () => _chooseType(types)
                    : () => _changeBreak(
                      () => widget.api.endBreak(active['id'] as String),
                      'Break ended.',
                    ),
            icon: Icon(
              active == null ? Icons.coffee_outlined : Icons.play_arrow,
            ),
            label: Text(
              _saving
                  ? 'Saving break…'
                  : active == null
                  ? 'Take Break'
                  : 'End Break',
            ),
          ),
        if (statusText != null && (!compact || active != null))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(statusText),
          ),
        if (!compact &&
            enabled &&
            (_loadError != null || _status?['punchSynced'] == false))
          TextButton(onPressed: _refresh, child: const Text('Refresh breaks')),
        if (_actionMessage != null)
          Text(_actionMessage!, semanticsLabel: _actionMessage),
      ],
    );
  }
}

String _formatDuration(int totalMinutes) {
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  return [if (hours > 0) '${hours}h', if (minutes > 0) '${minutes}m'].join(' ');
}

String _formatCountdown(int seconds) {
  return [
    seconds ~/ 3600,
    seconds ~/ 60 % 60,
    seconds % 60,
  ].map((value) => value.toString().padLeft(2, '0')).join(':');
}
