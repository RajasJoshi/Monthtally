import 'package:material_ui/material_ui.dart';

import '../analytics.dart';
import '../app_controller.dart';
import '../billing.dart';
import 'common.dart';

/// Where your hours went: by type of task (activity), project, client,
/// person and month, with what they are worth and what was invoiced.
/// Worked out from your own data file only.
class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key, required this.controller});
  final AppController controller;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

/// Sentinel for "every client" and "everyone" in the dropdowns.
const _all = '\u0000all';

class _AnalyticsPageState extends State<AnalyticsPage> {
  AnalyticsRange range = AnalyticsRange.last6;
  String clientId = _all;
  String personId = _all;

  AppController get c => widget.controller;

  @override
  Widget build(BuildContext context) {
    final data = c.data;
    final today = c.clock();
    final (from, to) = range.months(today, data.entries);
    final filter = AnalyticsFilter(
      from: from,
      to: to,
      clientId: clientId == _all ? null : clientId,
      personId: personId == _all ? null : personId,
    );
    final a = Analytics.compute(data, filter);
    final before = Analytics.compute(
      data,
      AnalyticsFilter(
        from: to.previous,
        to: to.previous,
        clientId: filter.clientId,
        personId: filter.personId,
      ),
    );
    final thisMonth = a.byMonth.last;
    final allClients = [...c.clients, ...c.archivedClients];
    final people = c.settings.people;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Analytics')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 48),
        children: [
          PageBody(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 260,
                      child: DropdownButtonFormField<AnalyticsRange>(
                        initialValue: range,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Period'),
                        items: [
                          for (final r in AnalyticsRange.values)
                            DropdownMenuItem(value: r, child: Text(r.label)),
                        ],
                        onChanged: (v) => setState(() => range = v ?? range),
                      ),
                    ),
                    SizedBox(
                      width: 260,
                      child: DropdownButtonFormField<String>(
                        initialValue: allClients.any((x) => x.id == clientId)
                            ? clientId
                            : _all,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Client'),
                        items: [
                          const DropdownMenuItem(
                            value: _all,
                            child: Text('All clients'),
                          ),
                          for (final x in allClients)
                            DropdownMenuItem(
                              value: x.id,
                              child: Text(
                                x.archived ? '${x.name} (archived)' : x.name,
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => clientId = v ?? _all),
                      ),
                    ),
                    if (people.isNotEmpty)
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<String>(
                          initialValue: personId,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Who'),
                          items: [
                            const DropdownMenuItem(
                              value: _all,
                              child: Text('Everyone'),
                            ),
                            DropdownMenuItem(
                              value: '',
                              child: Text(
                                c.settings.nameOf('').isEmpty
                                    ? 'You'
                                    : '${c.settings.nameOf('')} (you)',
                              ),
                            ),
                            for (final x in people)
                              DropdownMenuItem(
                                value: x.id,
                                child: Text(x.name),
                              ),
                          ],
                          onChanged: (v) =>
                              setState(() => personId = v ?? _all),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    from == to ? from.label : '${from.label} to ${to.label}',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    StatTile(
                      'Hours',
                      formatHours(a.total.hours),
                      icon: Icons.schedule,
                    ),
                    StatTile(
                      'Days worked',
                      '${a.daysWorked}',
                      icon: Icons.event_available_outlined,
                    ),
                    StatTile(
                      'Hours per day worked',
                      formatHours(a.hoursPerDay),
                      icon: Icons.timelapse,
                    ),
                    StatTile(
                      'Worth (hours × rate)',
                      _money(a.total.value),
                      icon: Icons.payments_outlined,
                    ),
                    StatTile(
                      'Invoiced (issued)',
                      _money(a.invoiced),
                      icon: Icons.receipt_long_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '${thisMonth.period.label}${thisMonth.period == Period.of(today) ? ' so far' : ''}: '
                  '${formatHours(thisMonth.hours)} h, '
                  '${_money(thisMonth.value)}. ${to.previous.label}: '
                  '${formatHours(before.total.hours)} h, ${_money(before.total.value)}.'
                  // A month still in progress isn't compared in per cent.
            '${thisMonth.period == Period.of(today) ? '' : _change(thisMonth.hours, before.total.hours)}',
                  style: theme.textTheme.bodyMedium,
                ),
                if (a.entries == 0)
                  const Padding(
                    padding: EdgeInsets.only(top: 32),
                    child: Center(child: Text('No hours in this period yet.')),
                  )
                else ...[
                  if (a.byMonth.length > 1)
                    _Card(
                      title: 'Hours per month',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _MonthChart(months: a.byMonth),
                          Text(
                            'Paler months have no issued invoice yet. Hover over a month for '
                            'what it is worth and what was invoiced.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  _Card(
                    title: 'By type of task (activity)',
                    child: _Bars(analytics: a, slices: a.byActivity),
                  ),
                  _Card(
                    title: 'By project',
                    child: _Bars(analytics: a, slices: a.byProject),
                  ),
                  if (filter.clientId == null)
                    _Card(
                      title: 'By client',
                      child: _Bars(analytics: a, slices: a.byClient),
                    ),
                  if (people.isNotEmpty && filter.personId == null)
                    _Card(
                      title: 'By person',
                      child: _Bars(analytics: a, slices: a.byPerson),
                    ),
                  _Card(
                    title: 'By day of the week',
                    child: _Weekdays(hours: a.byWeekday),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'Worth is each person\'s hours at their rate for the client, in the client\'s '
                      'currency. Invoiced counts issued invoices for these months that no credit '
                      'note cancelled. Everything is worked out on this computer from your data file.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// `₹50,400.00`, or `₹50,400.00 + £800.00` for several currencies.
String _money(Map<String, double> byCurrency) {
  final parts = [
    for (final e in byCurrency.entries)
      if (round2(e.value) != 0) formatMoney(round2(e.value), e.key),
  ];
  return parts.isEmpty
      ? formatMoney(0, byCurrency.keys.firstOrNull ?? 'INR')
      : parts.join(' + ');
}

String _change(double now, double before) {
  if (before == 0) return '';
  final pct = ((now - before) / before * 100).round();
  if (pct == 0) return ' Same hours.';
  return pct > 0 ? ' $pct% more hours.' : ' ${-pct}% fewer hours.';
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [SectionTitle(title), child],
        ),
      ),
    ),
  );
}

/// One row per slice: name, a bar for its share of the hours, hours, share
/// and worth. A chart and a small table in one.
class _Bars extends StatelessWidget {
  const _Bars({required this.analytics, required this.slices});
  final Analytics analytics;
  final List<Slice> slices;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final top = slices.isEmpty ? 0.0 : analytics.share(slices.first);
    return Column(
      children: [
        for (final s in slices)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 200,
                  child: Text(s.label, overflow: TextOverflow.ellipsis),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 16,
                        width: top == 0
                            ? 0
                            : box.maxWidth * analytics.share(s) / top,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 80,
                  child: Text(
                    '${formatHours(s.hours)} h',
                    textAlign: TextAlign.right,
                  ),
                ),
                SizedBox(
                  width: 56,
                  child: Text(
                    '${(analytics.share(s) * 100).round()}%',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: Text(
                    _money(s.value),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A column per month: hours above, month below; the worth and what was
/// invoiced show on hover.
class _MonthChart extends StatelessWidget {
  const _MonthChart({required this.months});
  final List<MonthSlice> months;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final most = months
        .map((m) => m.hours)
        .fold<double>(0, (a, b) => b > a ? b : a);
    const chartHeight = 140.0;
    return SizedBox(
      height: chartHeight + 44,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final m in months)
            Expanded(
              child: Tooltip(
                message:
                    '${m.label}: ${formatHours(m.hours)} h, worth ${_money(m.value)}, '
                    'invoiced ${_money(m.invoiced)}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        formatHours(m.hours),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 2),
                      Container(
                        height: most == 0 ? 0 : chartHeight * m.hours / most,
                        decoration: BoxDecoration(
                          color: m.invoiced.isEmpty
                              ? theme.colorScheme.primary.withValues(
                                  alpha: 0.45,
                                )
                              : theme.colorScheme.primary,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${m.period.label.substring(0, 3)} ${m.period.year % 100}',
                        style: theme.textTheme.bodySmall,
                        overflow: TextOverflow.clip,
                        maxLines: 1,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Weekdays extends StatelessWidget {
  const _Weekdays({required this.hours});
  final List<double> hours;

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final most = hours.fold<double>(0, (a, b) => b > a ? b : a);
    return Row(
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                children: [
                  SizedBox(
                    height: 60,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        height: most == 0 ? 0 : 60 * hours[i] / most,
                        color: theme.colorScheme.secondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_names[i]} ${formatHours(hours[i])} h',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
