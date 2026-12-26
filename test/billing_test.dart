import 'package:flutter_test/flutter_test.dart';
import 'package:monthtally/src/billing.dart';
import 'package:monthtally/src/models.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

void main() {
  test('round2 rounds half away from zero', () {
    expect(round2(1.005), 1.01);
    expect(round2(2.675), 2.68);
    expect(round2(-1.005), -1.01);
    expect(round2(10), 10);
  });

  group('Period', () {
    test('first, last, days, key, label', () {
      const p = Period(2026, 2);
      expect(p.first, DateTime(2026, 2, 1));
      expect(p.last, DateTime(2026, 2, 28));
      expect(p.days, 28);
      expect(const Period(2028, 2).days, 29);
      expect(p.key, '2026-02');
      expect(const Period(2026, 11).label, 'November 2026');
    });

    test('next and previous cross years', () {
      expect(const Period(2026, 12).next, const Period(2027, 1));
      expect(const Period(2027, 1).previous, const Period(2026, 12));
    });
  });

  test('sortByDate keeps the order of same-day entries', () {
    final sorted = sortByDate(sampleEntries('c'));
    expect(sorted.map((e) => e.description),
        ['Board debugging', 'Yocto build', 'Kernel update', 'Client meeting']);
  });

  group('InvoiceTotals', () {
    test('all hours as one line: hours x rate', () {
      final t = InvoiceTotals.compute(sampleClient(), sampleEntries('c'));
      expect(t.totalHours, 10.5);
      expect(t.rate, 480);
      expect(t.subtotal, 5040);
      expect(t.hasTax, isFalse);
      expect(t.total, 5040);
    });

    test('a month like November 2026: 105 h x 480 = 50,400', () {
      final entries = [
        for (var i = 0; i < 42; i++)
          TimeEntry(clientId: 'c', date: DateTime(2026, 11, 1 + i % 28), hours: 2.5),
      ];
      final t = InvoiceTotals.compute(sampleClient(), entries);
      expect(t.totalHours, 105);
      expect(t.total, 50400);
      expect(formatMoney(t.total, 'INR'), '₹50,400.00');
    });

    test('hour sums stay exact', () {
      final t = InvoiceTotals.compute(sampleClient(rate: 1), [
        for (var i = 0; i < 10; i++)
          TimeEntry(clientId: 'c', date: DateTime(2026, 1, 1), hours: 0.1),
      ]);
      expect(t.totalHours, 1.0);
    });

    test('tax line when the client has a rate', () {
      final t = InvoiceTotals.compute(sampleClient(tax: 18), sampleEntries('c'));
      expect(t.hasTax, isTrue);
      expect(t.taxAmount, 907.2);
      expect(t.total, 5947.2);
      expect(t.taxLabel, 'GST');
    });
  });

  group('invoice numbers', () {
    test('carry on from an older system: INV-000039 -> INV-000040', () {
      final s = Settings(nextInvoiceNumber: 40);
      expect(peekInvoiceNumber(s), 'INV-000040');
      expect(peekInvoiceNumber(s), 'INV-000040');
      expect(takeInvoiceNumber(s), 'INV-000040');
      expect(takeInvoiceNumber(s), 'INV-000041');
      expect(s.nextInvoiceNumber, 42);
    });

    test('prefix and digits are settings', () {
      final s = Settings(invoicePrefix: 'RJ/', invoiceNumberDigits: 3, nextInvoiceNumber: 7);
      expect(takeInvoiceNumber(s), 'RJ/007');
      expect(formatInvoiceNumber('X', 12345, 3), 'X12345');
    });
  });

  test('subject', () {
    expect(invoiceSubject(sampleClient(), const Period(2026, 11)),
        'Software Development work done for November 2026');
  });

  group('dates', () {
    test('issue date is never before the end of the month', () {
      const p = Period(2026, 11);
      expect(issueDateFor(p, DateTime(2026, 11, 15, 13)), DateTime(2026, 11, 30));
      expect(issueDateFor(p, DateTime(2026, 12, 3, 9)), DateTime(2026, 12, 3));
    });

    test('Net 15', () {
      expect(dueDateFor(DateTime(2026, 12, 3), 15), DateTime(2026, 12, 18));
    });

    test('invoice dates are dd/MM/yyyy', () {
      expect(formatInvoiceDate(DateTime(2026, 12, 3)), '03/12/2026');
    });
  });

  group('file names and folders', () {
    test('safeFileName', () {
      expect(safeFileName('Example Energy Pvt. Ltd.'), 'Example-Energy-Pvt.-Ltd');
      expect(safeFileName('a/b\\c:d*e?'), 'a-b-c-d-e');
      expect(safeFileName('  ..  '), 'client');
    });

    test('same names as your earlier files, in client/month folders', () {
      final f = outputFilesFor('/out', const Period(2026, 11), sampleClient(), 'INV-000040');
      // p.join, so this also holds on Windows, where the separator is \.
      final folder = p.join('/out', 'Example-Energy-Pvt.-Ltd', '2026-11');
      expect(f.folder, folder);
      expect(f.timesheet, p.join(folder, 'Timesheet_November_2026.xlsx'));
      expect(f.invoice, p.join(folder, 'INV-000040.pdf'));
    });

    test('remoteFolderFor', () {
      const p = Period(2026, 11);
      final c = sampleClient();
      expect(remoteFolderFor(Settings(), c, p), '/my-files/Invoices/Example-Energy-Pvt.-Ltd/2026-11');
      expect(remoteFolderFor(Settings(protonFolder: 'my-files/Work/'), c, p),
          '/my-files/Work/Example-Energy-Pvt.-Ltd/2026-11');
      expect(remoteFolderFor(Settings(protonSubfolders: false), c, p), '/my-files/Invoices');
    });
  });

  group('formatting', () {
    test('money and amounts', () {
      expect(formatMoney(50400, 'INR'), '₹50,400.00');
      expect(formatAmount(50400, 'INR'), '50,400.00');
      expect(formatAmount(480, 'INR'), '480.00');
      expect(formatAmount(150000, 'INR'), '1,50,000.00');
      expect(formatAmount(150000, 'GBP'), '150,000.00');
      expect(formatMoney(80, 'GBP'), '£80.00');
      expect(formatMoney(95, 'CHF'), 'CHF 95.00');
    });

    test('hours', () {
      expect(formatHours(8), '8');
      expect(formatHours(7.5), '7.5');
      expect(formatHours(10), '10');
    });
  });
}
