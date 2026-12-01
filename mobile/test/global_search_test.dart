import 'package:flutter_test/flutter_test.dart';
import 'package:lumen_studio/app/models/client.dart';
import 'package:lumen_studio/app/models/invoice.dart';
import 'package:lumen_studio/app/models/monthly_summary.dart';
import 'package:lumen_studio/app/models/studio_event.dart';
import 'package:lumen_studio/app/services/global_search_service.dart';

void main() {
  // Always in the future, always in March (keeps "upcoming"/"march" stable).
  final nextMarch = DateTime(DateTime.now().year + 1, 3, 14);

  final wedding = StudioEvent(
    id: 'ev_wedding',
    clientId: 'cl_priya',
    title: 'Priya & Arjun Wedding',
    clientName: 'Priya Sharma',
    eventType: 'Wedding',
    startsAt: nextMarch,
    location: 'Jaipur Palace Grounds',
    status: EventStatus.upcoming,
    totalAmount: 45000,
    notes: 'Bring drone and extra batteries',
    payments: [
      PaymentRecord(
        id: 'pay_1',
        title: 'Advance',
        amount: 15000,
        paidAt: DateTime(2026, 12, 2),
        method: PaymentMethod.upi,
        reference: 'UTR778812',
      ),
    ],
    expenses: [
      ExpenseRecord(
        id: 'exp_1',
        title: 'Cab to venue',
        amount: 2200,
        category: 'Travel',
        incurredAt: nextMarch,
      ),
    ],
    deliverables: const [
      DeliverableTask(id: 'del_1', title: 'Wedding album design'),
    ],
  );

  final maternity = StudioEvent(
    id: 'ev_maternity',
    title: 'Maternity shoot',
    clientName: 'Kavya Rao',
    eventType: 'Maternity',
    startsAt: DateTime(2026, 6, 5),
    location: 'Bangalore studio',
    status: EventStatus.completed,
    totalAmount: 12000,
    notes: 'Client loved the wedding-style lighting',
  );

  const priya = Client(
    id: 'cl_priya',
    name: 'Priya Sharma',
    phone: '9876543210',
    email: 'priya@example.com',
    address: 'Malviya Nagar, Jaipur',
    status: ClientStatus.comingUp,
  );

  final overdueReceipt = Invoice(
    id: 'inv_1',
    number: 'INV-1003',
    eventName: 'Corporate Gala',
    contactName: 'Rahul Mehta',
    phone: '9123456780',
    address: 'Mumbai',
    issuedOn: DateTime(2026, 1, 10),
    dueDate: DateTime(2026, 1, 20),
    deliverables: const [InvoiceDeliverable(id: 'd1', name: 'Event coverage', cost: 30000)],
  );

  const march = MonthlySummary(
    id: 'ms_1',
    year: 2026,
    month: 3,
    shootCount: 6,
    totalBooked: 90000,
    totalExpenses: 20000,
  );

  List<GlobalSearchResult> run(String q, {bool features = true}) => GlobalSearchService.search(
        q,
        events: [wedding, maternity],
        clients: const [priya],
        invoices: [overdueReceipt],
        monthlySummaries: const [march],
        includeFeatures: features,
      );

  bool has(List<GlobalSearchResult> r, GlobalSearchType type, String id) =>
      r.any((x) => x.type == type && x.id == id);

  test('empty and nonsense queries return nothing', () {
    expect(run(''), isEmpty);
    expect(run('   '), isEmpty);
    expect(run('zzqxvk'), isEmpty);
  });

  test('client name finds the client and their event', () {
    final r = run('priya');
    expect(has(r, GlobalSearchType.client, 'cl_priya'), isTrue);
    expect(has(r, GlobalSearchType.event, 'ev_wedding'), isTrue);
  });

  test('tolerates spelling mistakes', () {
    expect(has(run('weding'), GlobalSearchType.event, 'ev_wedding'), isTrue);
    expect(has(run('jaipr'), GlobalSearchType.event, 'ev_wedding'), isTrue);
    expect(has(run('maternty'), GlobalSearchType.event, 'ev_maternity'), isTrue);
  });

  test('prefix of a word matches while typing', () {
    expect(has(run('wed'), GlobalSearchType.event, 'ev_wedding'), isTrue);
  });

  test('multi-word query needs both words and ranks the full match first', () {
    final r = run('priya wedding', features: false);
    expect(r.first.id, 'ev_wedding');
    expect(has(r, GlobalSearchType.event, 'ev_maternity'), isFalse);
  });

  test('title match outranks a notes-only match', () {
    final r = run('wedding', features: false).where((x) => x.type == GlobalSearchType.event).toList();
    expect(r.first.id, 'ev_wedding');
    expect(r.map((x) => x.id), contains('ev_maternity')); // via notes
  });

  test('months and dates in words', () {
    expect(has(run('march'), GlobalSearchType.event, 'ev_wedding'), isTrue);
    expect(has(run('march 2026'), GlobalSearchType.monthlySummary, 'ms_1'), isTrue);
  });

  test('numbers: phone, receipt number, amount', () {
    expect(has(run('98765'), GlobalSearchType.client, 'cl_priya'), isTrue);
    expect(has(run('INV-1003'), GlobalSearchType.invoice, 'inv_1'), isTrue);
    expect(has(run('1003'), GlobalSearchType.invoice, 'inv_1'), isTrue);
    expect(has(run('45000'), GlobalSearchType.event, 'ev_wedding'), isTrue);
    expect(has(run('₹15,000'), GlobalSearchType.payment, 'pay_1'), isTrue);
  });

  test('status words', () {
    expect(has(run('overdue'), GlobalSearchType.invoice, 'inv_1'), isTrue);
    expect(has(run('upcoming'), GlobalSearchType.event, 'ev_wedding'), isTrue);
    expect(has(run('upcoming'), GlobalSearchType.event, 'ev_maternity'), isFalse);
  });

  test('payments, expenses and deliverables', () {
    expect(has(run('upi'), GlobalSearchType.payment, 'pay_1'), isTrue);
    expect(has(run('UTR778812'), GlobalSearchType.payment, 'pay_1'), isTrue);
    expect(has(run('travel'), GlobalSearchType.expense, 'exp_1'), isTrue);
    expect(has(run('album'), GlobalSearchType.deliverable, 'del_1'), isTrue);
    final payment = run('advance').firstWhere((x) => x.type == GlobalSearchType.payment);
    expect(payment.event?.id, 'ev_wedding');
  });

  test('app shortcuts by name and by synonym', () {
    expect(run('calendar').first.feature, AppFeature.calendar);
    expect(run('settings').first.feature, AppFeature.profile);
    expect(run('post requirement').first.feature, AppFeature.requests);
    expect(run('chat').any((x) => x.feature == AppFeature.messages), isTrue);
  });

  test('results report which field matched', () {
    final r = run('jaipur', features: false).firstWhere((x) => x.type == GlobalSearchType.event);
    expect(r.matchedField, 'Location');
  });
}
