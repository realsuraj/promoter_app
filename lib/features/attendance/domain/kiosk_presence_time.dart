enum KioskPresence { inside, outside, unknown }

class KioskPresenceSample {
  const KioskPresenceSample(
    this.capturedAt,
    this.interval,
    this.presence, {
    this.sequence = 0,
  });

  final DateTime capturedAt;
  final Duration interval;
  final KioskPresence presence;
  final int sequence;

  static KioskPresenceSample? forPunch(
    Map<String, Object?> event,
    String? serverStatus, {
    required String? presenceId,
    required DateTime punchedAt,
  }) {
    if (serverStatus == 'DUPLICATE_SEQUENCE') return null;
    final id = event['presenceId'];
    final eventPunchTime = DateTime.tryParse('${event['punchedAt']}');
    final samePunch =
        id != null && presenceId != null
            ? id == presenceId
            : eventPunchTime?.millisecondsSinceEpoch ==
                punchedAt.millisecondsSinceEpoch;
    final capturedAt = DateTime.tryParse('${event['capturedAt']}');
    if (!samePunch || capturedAt == null || capturedAt.isBefore(punchedAt)) {
      return null;
    }
    final day = event['attendanceDay'];
    final minutes = day is Map ? day['presence_interval_minutes'] : null;
    final cadence =
        const [1, 5, 10, 15, 30].contains(minutes)
            ? (minutes as num).toInt()
            : 15;
    final accuracy = event['accuracyMeters'];
    final usable =
        event['mockLocation'] != true &&
        accuracy is num &&
        accuracy.isFinite &&
        accuracy > 0 &&
        accuracy <= 10000;
    final presence =
        !usable
            ? KioskPresence.unknown
            : switch (serverStatus) {
              'WITHIN_GEOFENCE' => KioskPresence.inside,
              'OUTSIDE_GEOFENCE' => KioskPresence.outside,
              null || 'OUTSIDE_SHIFT' => switch (event['presenceStatus']) {
                'IN' => KioskPresence.inside,
                'OUT' => KioskPresence.outside,
                _ => KioskPresence.unknown,
              },
              _ => KioskPresence.unknown,
            };
    final sequence = event['sequence'];
    return KioskPresenceSample(
      capturedAt,
      Duration(minutes: cadence),
      presence,
      sequence: sequence is int ? sequence : 0,
    );
  }
}

class KioskPresenceTime {
  const KioskPresenceTime(this.inside, this.outside, this.current);

  final Duration inside;
  final Duration outside;
  final KioskPresence current;

  /// Samples must be in capture order. Each fix lasts at most one sampling interval.
  static KioskPresenceTime at(
    List<KioskPresenceSample> samples, {
    required DateTime now,
    required DateTime punchEnd,
  }) {
    final limit = now.isBefore(punchEnd) ? now : punchEnd;
    var inside = Duration.zero;
    var outside = Duration.zero;
    var current = KioskPresence.unknown;
    for (var i = 0; i < samples.length; i++) {
      final sample = samples[i];
      final from = sample.capturedAt;
      if (from.isAfter(limit)) break;
      final expiry = from.add(sample.interval);
      DateTime end = expiry.isBefore(limit) ? expiry : limit;
      if (i + 1 < samples.length && samples[i + 1].capturedAt.isBefore(end)) {
        end = samples[i + 1].capturedAt;
      }
      final duration = end.difference(from);
      switch (sample.presence) {
        case KioskPresence.inside:
          inside += duration;
        case KioskPresence.outside:
          outside += duration;
        case KioskPresence.unknown:
          break;
      }
      current =
          now.isBefore(punchEnd) && now.isBefore(expiry)
              ? sample.presence
              : KioskPresence.unknown;
    }
    return KioskPresenceTime(inside, outside, current);
  }
}
