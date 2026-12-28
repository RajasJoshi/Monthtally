import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/analytics.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/models.dart';

import 'helpers.dart';

void main() {
  const nov = Period(2026, 11);
  const dec = Period(2026, 12);

  AppData sample() {
    final acme = sampleClient()..personRates['p1'] = 600;
    final globex = Client(id: 'client2', name: 'Globex', currency: 'GBP', hourlyRate: 50);
    return AppData(
      settings: Settings(timesheetUserName: 'Sam', people: [Person(id: 'p1', name: 'Asha')]),
      clients: [acme, globex],
      entries: [
        ...sampleEntries('client1'), // Nov: 10.5 h for Sam
        TimeEntry(clientId: 'client1', date: DateTime(2026, 11, 6), hours: 4,
            project: 'Alpha', activity: 'Development', personId: 'p1'),
        TimeEntry(clientId: 'client2', date: DateTime(2026, 12, 1), hours: 2, activity: 'Meeting'),
        TimeEntry(clientId: 'client1', date: DateTime(2026, 12, 2), hours: 3),
        TimeEntry(clientId: 'client1', date: DateTime(2026, 10, 30), hours: 8),
      ],
      invoices: [
        InvoiceRecord(
          number: 'INV-000040', clientId: 'client1', year: 2026, month: 11,
          issueDate: DateTime(2026, 11, 30), dueDate: DateTime(2026, 12, 15),
          currency: 'INR', total: 7440, timesheetPath: '', invoicePath: '',
          status: InvoiceStatus.issued,
        ),
        InvoiceRecord(
          number: 'INV-000041', clientId: 'client2', year: 2026, month: 11,
          issueDate: DateTime(2026, 11, 30), dueDate: DateTime(2026, 12, 15),
          currency: 'GBP', total: 100, timesheetPath: '', invoicePath: '',
          status: InvoiceStatus.issued, creditedBy: 'CN-000001',
        ),
        InvoiceRecord(
          number: 'INV-000042', clientId: 'client1', year: 2026, month: 12,
          issueDate: DateTime(2026, 12, 31), dueDate: DateTime(2027, 1, 15),
          currency: 'INR', total: 1440, timesheetPath: '', invoicePath: '',
        ),
      ],
    );
  }

  test('hours by type of task, project, client and person, most first', () {
    final a = Analytics.compute(sample(), const AnalyticsFilter(from: nov, to: dec));
    expect(a.total.hours, 19.5);
    expect(a.entries, 7);
    expect(a.daysWorked, 6);
    expect(a.hoursPerDay, 3.25);
    expect([for (final s in a.byActivity) (s.label, s.hours)], [
      ('Development', 13.5),
      ('(no activity)', 3.0),
      ('Meeting', 2.5),
      ('Support', 0.5),
    ]);
    expect([for (final s in a.byProject) s.label], ['Alpha', '(no project)', 'Beta']);
    expect([for (final s in a.byClient) (s.label, s.hours)],
        [('Example Energy Pvt. Ltd.', 17.5), ('Globex', 2.0)]);
    expect([for (final s in a.byPerson) (s.label, s.hours)], [('Sam', 15.5), ('Asha', 4.0)]);
    expect(a.share(a.byActivity.first), closeTo(13.5 / 19.5, 1e-9));
  });

  test('worth uses each person\'s rate in the client\'s currency', () {
    final a = Analytics.compute(sample(), const AnalyticsFilter(from: nov, to: dec));
    expect(a.total.value, {'INR': 10.5 * 480 + 4 * 600 + 3 * 480, 'GBP': 100});
    expect(a.byPerson.last.value, {'INR': 2400});
  });

  test('months are listed even without hours; invoiced counts only issued, uncancelled ones', () {
    final a = Analytics.compute(sample(), const AnalyticsFilter(from: Period(2026, 9), to: dec));
    expect([for (final m in a.byMonth) (m.period.key, m.hours)],
        [('2026-09', 0.0), ('2026-10', 8.0), ('2026-11', 14.5), ('2026-12', 5.0)]);
    expect(a.byMonth[2].invoiced, {'INR': 7440});
    expect(a.byMonth[3].invoiced, isEmpty, reason: 'INV-000042 is a draft');
    expect(a.invoiced, {'INR': 7440});
  });

  test('filters by client and by person', () {
    final data = sample();
    final globex = Analytics.compute(data, const AnalyticsFilter(from: nov, to: dec, clientId: 'client2'));
    expect(globex.total.hours, 2);
    expect(globex.invoiced, isEmpty);
    final asha = Analytics.compute(data, const AnalyticsFilter(from: nov, to: dec, personId: 'p1'));
    expect(asha.total.hours, 4);
    final me = Analytics.compute(data, const AnalyticsFilter(from: nov, to: dec, personId: ''));
    expect(me.total.hours, 15.5);
  });

  test('hours by day of the week', () {
    final a = Analytics.compute(sample(), const AnalyticsFilter(from: nov, to: nov));
    // 2 Nov 2026 is a Monday.
    expect(a.byWeekday, [2.5, 7.5, 0.5, 0, 4, 0, 0]);
  });

  test('ranges', () {
    final today = DateTime(2026, 12, 27);
    expect(AnalyticsRange.thisMonth.months(today, []), (dec, dec));
    expect(AnalyticsRange.lastMonth.months(today, []), (nov, nov));
    expect(AnalyticsRange.last3.months(today, []), (const Period(2026, 10), dec));
    expect(AnalyticsRange.last12.months(today, []), (const Period(2026, 1), dec));
    expect(AnalyticsRange.financialYear.months(today, []), (const Period(2026, 4), dec));
    expect(AnalyticsRange.financialYear.months(DateTime(2027, 2, 1), []),
        (const Period(2026, 4), const Period(2027, 2)));
    expect(AnalyticsRange.allTime.months(today, sample().entries), (const Period(2026, 10), dec));
  });
}
