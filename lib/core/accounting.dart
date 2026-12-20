import 'package:netconfig/core/models.dart';

/// Daily usage history per subnet, fed by cumulative connector counters.
class UsageLedger {
  UsageLedger({
    Map<String, Map<String, List<int>>>? days,
    Map<String, List<int>>? last,
  }) : days = days ?? {},
       last = last ?? {};

  factory UsageLedger.fromJson(Map<String, dynamic> j) {
    Map<String, List<int>> inner(dynamic m) => (m as Map).map(
      (k, v) => MapEntry(k as String, (v as List).cast<int>().toList()),
    );
    return UsageLedger(
      days: (j['days'] as Map?)?.map((k, v) => MapEntry(k as String, inner(v))),
      last: j['last'] == null ? null : inner(j['last']),
    );
  }

  /// day (yyyy-MM-dd) → subnetId → [down, up] bytes.
  final Map<String, Map<String, List<int>>> days;

  /// Last raw value seen for each counter key.
  final Map<String, List<int>> last;

  Map<String, dynamic> toJson() => {'days': days, 'last': last};

  /// Records new readings. A counter going backwards means it was reset
  /// (reboot, rules re-applied, client reconnected): its new value is then
  /// counted as fresh traffic. The first reading of a counter only sets the
  /// baseline, so traffic from before netconfig watched is not billed.
  void record(List<CounterReading> readings, DateTime now) {
    final day = days.putIfAbsent(dayKey(now), () => {});
    for (final r in readings) {
      final prev = last[r.key];
      last[r.key] = [r.traffic.down, r.traffic.up];
      if (prev == null) continue;
      final down = r.traffic.down >= prev[0]
          ? r.traffic.down - prev[0]
          : r.traffic.down;
      final up = r.traffic.up >= prev[1]
          ? r.traffic.up - prev[1]
          : r.traffic.up;
      if (down == 0 && up == 0) continue;
      final slot = day.putIfAbsent(r.subnetId, () => [0, 0]);
      slot[0] += down;
      slot[1] += up;
    }
  }

  void add(String subnetId, DateTime day, Traffic t) {
    final slot = days
        .putIfAbsent(dayKey(day), () => {})
        .putIfAbsent(subnetId, () => [0, 0]);
    slot[0] += t.down;
    slot[1] += t.up;
  }

  Traffic onDay(String subnetId, DateTime day) {
    final v = days[dayKey(day)]?[subnetId];
    return v == null ? const Traffic() : Traffic(v[0], v[1]);
  }

  /// Usage of each subnet between [from] (inclusive) and [to] (exclusive).
  Map<String, Traffic> between(DateTime from, DateTime to) {
    final out = <String, Traffic>{};
    final a = dayKey(from);
    final b = dayKey(to);
    days.forEach((day, subs) {
      if (day.compareTo(a) < 0 || day.compareTo(b) >= 0) return;
      subs.forEach((id, v) {
        out[id] = (out[id] ?? const Traffic()) + Traffic(v[0], v[1]);
      });
    });
    return out;
  }
}

/// A billing period `[start, end)`.
class Period {
  const Period(this.start, this.end);
  final DateTime start;
  final DateTime end;

  /// The period containing [now] for a subscription renewed on [billingDay].
  factory Period.current(DateTime now, int billingDay) {
    final day = billingDay.clamp(1, 28);
    var start = DateTime(now.year, now.month, day);
    if (now.isBefore(start)) start = DateTime(now.year, now.month - 1, day);
    return Period(start, DateTime(start.year, start.month + 1, day));
  }

  Period get previous =>
      Period(DateTime(start.year, start.month - 1, start.day), start);

  int get days => end.difference(start).inDays;
}

/// Splits the fixed monthly fee between subnets.
///
/// Returns subnetId → amount. With [CostSplit.fixed], the part of the fee not
/// covered by the percentages is returned under the `''` key.
Map<String, double> splitCost(
  Plan plan,
  List<Subnet> subnets,
  Map<String, Traffic> usage,
) {
  final out = <String, double>{};
  if (subnets.isEmpty) return out;
  switch (plan.split) {
    case CostSplit.equal:
      for (final s in subnets) {
        out[s.id] = plan.monthlyCost / subnets.length;
      }
    case CostSplit.fixed:
      var used = 0.0;
      for (final s in subnets) {
        final pct = (s.sharePct ?? 0).clamp(0, 100).toDouble();
        out[s.id] = plan.monthlyCost * pct / 100;
        used += pct;
      }
      if (used < 100) out[''] = plan.monthlyCost * (100 - used) / 100;
    case CostSplit.usage:
      final total = subnets.fold<int>(
        0,
        (sum, s) => sum + (usage[s.id]?.total ?? 0),
      );
      for (final s in subnets) {
        out[s.id] = total == 0
            ? plan.monthlyCost / subnets.length
            : plan.monthlyCost * (usage[s.id]?.total ?? 0) / total;
      }
  }
  return out;
}

const int gigabyte = 1000 * 1000 * 1000;

bool overQuota(Subnet s, Traffic used) =>
    s.quotaGb != null && used.total >= s.quotaGb! * gigabyte;

String formatBytes(num bytes) {
  const units = ['o', 'ko', 'Mo', 'Go', 'To'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return '${v.toStringAsFixed(v >= 100 || i == 0 ? 0 : 1)} ${units[i]}';
}

String formatRate(int? kbps) {
  if (kbps == null || kbps <= 0) return 'illimité';
  if (kbps >= 1000) {
    final m = kbps / 1000;
    return '${m.toStringAsFixed(m == m.roundToDouble() ? 0 : 1)} Mbit/s';
  }
  return '$kbps kbit/s';
}

String formatMoney(double v, String currency) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b $currency';
}
