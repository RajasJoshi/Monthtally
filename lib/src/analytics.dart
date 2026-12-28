import 'billing.dart';
import 'models.dart';

/// Analytics worked out from your own data file. Nothing leaves your
/// computer: there is no tracking and no telemetry.

/// Which hours to look at.
class AnalyticsFilter {
  const AnalyticsFilter({
    required this.from,
    required this.to,
    this.clientId,
    this.personId,
  });

  /// First and last month, both included.
  final Period from;
  final Period to;

  /// Null means every client, archived ones included.
  final String? clientId;

  /// Null means everyone; an empty string means you.
  final String? personId;

  List<Period> get months => [
        for (var p = from; p.compareTo(to) <= 0; p = p.next) p,
      ];

  bool includes(TimeEntry e) =>
      (clientId == null || e.clientId == clientId) &&
      (personId == null || e.personId == personId) &&
      !e.date.isBefore(from.first) &&
      !e.date.isAfter(to.last);
}

/// Ranges offered on the Analytics page.
enum AnalyticsRange { thisMonth, lastMonth, last3, last6, last12, financialYear, allTime }

extension AnalyticsRangeLabel on AnalyticsRange {
  String get label => switch (this) {
        AnalyticsRange.thisMonth => 'This month',
        AnalyticsRange.lastMonth => 'Last month',
        AnalyticsRange.last3 => 'Last 3 months',
        AnalyticsRange.last6 => 'Last 6 months',
        AnalyticsRange.last12 => 'Last 12 months',
        AnalyticsRange.financialYear => 'This financial year (Apr to Mar)',
        AnalyticsRange.allTime => 'All time',
      };

  /// First and last month of the range on [today]. "All time" starts at the
  /// earliest month in [entries] (or this month when there are none).
  (Period, Period) months(DateTime today, Iterable<TimeEntry> entries) {
    final now = Period.of(today);
    Period back(int n) {
      var p = now;
      for (var i = 0; i < n; i++) {
        p = p.previous;
      }
      return p;
    }

    return switch (this) {
      AnalyticsRange.thisMonth => (now, now),
      AnalyticsRange.lastMonth => (now.previous, now.previous),
      AnalyticsRange.last3 => (back(2), now),
      AnalyticsRange.last6 => (back(5), now),
      AnalyticsRange.last12 => (back(11), now),
      AnalyticsRange.financialYear => (Period(now.month >= 4 ? now.year : now.year - 1, 4), now),
      AnalyticsRange.allTime => (
          entries.isEmpty
              ? now
              : Period.of(entries.map((e) => e.date).reduce((a, b) => a.isBefore(b) ? a : b)),
          now
        ),
    };
  }
}

/// Hours and their value for one group (an activity, project, client,
/// person or month).
class Slice {
  Slice(this.key, this.label);

  final String key;
  final String label;
  int _hundredths = 0;

  /// Hours x rate, by currency (a client's hours are in its currency).
  final Map<String, double> value = {};

  double get hours => _hundredths / 100;

  void _add(TimeEntry e, Client? client) {
    _hundredths += (e.hours * 100).round();
    if (client != null) {
      value[client.currency] =
          (value[client.currency] ?? 0) + e.hours * client.rateFor(e.personId);
    }
  }
}

/// One month in the hours-per-month chart.
class MonthSlice extends Slice {
  MonthSlice(this.period) : super(period.key, period.label);
  final Period period;

  /// Issued invoices for this month that no credit note cancelled, by
  /// currency.
  final Map<String, double> invoiced = {};
}

/// Everything the Analytics page shows.
class Analytics {
  Analytics._(this.filter);

  factory Analytics.compute(AppData data, AnalyticsFilter filter) {
    final a = Analytics._(filter);
    final clients = {for (final c in data.clients) c.id: c};
    for (final p in filter.months) {
      a.byMonth.add(MonthSlice(p));
    }
    final months = {for (final m in a.byMonth) m.period: m};
    final days = <DateTime>{};
    for (final e in data.entries) {
      if (!filter.includes(e)) continue;
      final client = clients[e.clientId];
      a.total._add(e, client);
      a.entries++;
      days.add(e.date);
      months[Period.of(e.date)]?._add(e, client);
      a._slice(a._activity, e.activity, e.activity.isEmpty ? '(no activity)' : e.activity)
          ._add(e, client);
      a._slice(a._project, e.project, e.project.isEmpty ? '(no project)' : e.project)
          ._add(e, client);
      a._slice(a._client, e.clientId, client?.name ?? '(deleted client)')._add(e, client);
      a._slice(a._person, e.personId, data.settings.nameOf(e.personId).isEmpty
              ? 'You'
              : data.settings.nameOf(e.personId))
          ._add(e, client);
      a._weekday[e.date.weekday - 1] += (e.hours * 100).round();
    }
    a.daysWorked = days.length;

    // Invoiced: issued invoices that are still in force, by their month.
    for (final r in data.invoices) {
      if (!r.isIssued || !r.isActiveInvoice) continue;
      if (filter.clientId != null && r.clientId != filter.clientId) continue;
      final m = months[Period(r.year, r.month)];
      if (m == null) continue;
      m.invoiced[r.currency] = (m.invoiced[r.currency] ?? 0) + r.total;
    }
    return a;
  }

  final AnalyticsFilter filter;
  final total = Slice('', 'Total');
  int entries = 0;
  int daysWorked = 0;
  final List<MonthSlice> byMonth = [];
  final _activity = <String, Slice>{};
  final _project = <String, Slice>{};
  final _client = <String, Slice>{};
  final _person = <String, Slice>{};
  final _weekday = List<int>.filled(7, 0);

  Slice _slice(Map<String, Slice> m, String key, String label) =>
      m.putIfAbsent(key, () => Slice(key, label));

  static List<Slice> _sorted(Map<String, Slice> m) => m.values.toList()
    ..sort((a, b) {
      final c = b._hundredths.compareTo(a._hundredths);
      return c != 0 ? c : a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });

  /// Most hours first. Activity is the type of task.
  List<Slice> get byActivity => _sorted(_activity);
  List<Slice> get byProject => _sorted(_project);
  List<Slice> get byClient => _sorted(_client);
  List<Slice> get byPerson => _sorted(_person);

  /// Hours on Monday to Sunday.
  List<double> get byWeekday => [for (final h in _weekday) h / 100];

  double get hoursPerDay => daysWorked == 0 ? 0 : round2(total.hours / daysWorked);

  /// Invoiced over the whole range, by currency.
  Map<String, double> get invoiced {
    final out = <String, double>{};
    for (final m in byMonth) {
      m.invoiced.forEach((cur, v) => out[cur] = round2((out[cur] ?? 0) + v));
    }
    return out;
  }

  /// Share of all hours, 0 to 1.
  double share(Slice s) => total._hundredths == 0 ? 0 : s._hundredths / total._hundredths;
}
