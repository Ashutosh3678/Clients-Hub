import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumen_studio/app/models/invoice.dart';
import 'package:lumen_studio/app/models/user.dart';
import 'package:lumen_studio/app/services/invoice_pdf_service.dart';

/// Number of pages in a generated PDF (reads the page-tree /Count).
int pageCount(Uint8List bytes) {
  final text = String.fromCharCodes(bytes);
  final counts = RegExp(
    r'/Type\s*/Pages[^>]*?/Count\s+(\d+)|/Count\s+(\d+)[^>]*?/Type\s*/Pages',
  ).allMatches(text).map((m) => int.parse(m.group(1) ?? m.group(2)!)).toList();
  if (counts.isNotEmpty) return counts.reduce((a, b) => a > b ? a : b);
  return RegExp(r'/Type\s*/Page(?!s)').allMatches(text).length;
}

void main() {
  // Mirrors the INV-1023 that previously rendered on two pages: a long
  // address, Instagram link with a tracking query string, YouTube + website.
  const studio = User(
    id: 'u1',
    username: 'yuvaphotography',
    phone: '9063333221',
    studioName: 'Yuvaphotography',
    email: 'venkeyphotography@gmail.com',
    address: 'High tension line slum, Miyapur, Ward 108 Miyapur',
    city: 'Hyderabad',
    specialties: 'Weddings',
    instagram:
        'https://instagram.com/yuvaphotography_?dmpr=cnRlNTdtOGlxd3k%3D&utm_source=qr',
    youtube: 'https://youtube.com/@yuvaphotography8550',
    website: 'https://www.yuvaphotography.com',
  );

  Invoice invoice(int items, {String upi = 'yuva@upi'}) => Invoice(
    id: 'inv',
    number: 'INV-1023',
    eventName: 'Wedding',
    contactName: 'Namrata Kanchana',
    phone: '9819940060',
    address: 'Studio / On Location',
    issuedOn: DateTime(2026, 12, 1),
    dueDate: DateTime(2027, 2, 23),
    upiId: upi,
    amountReceived: 5000,
    deliverables: [
      if (items <= 2) ...const [
        InvoiceDeliverable(
          id: 'a',
          name:
              '50 Sheets None Terable Glossy Album & 4K Cinematic Vidiography & Two Teaser',
          cost: 90000,
        ),
        InvoiceDeliverable(id: 'b', name: 'Haldi & Sangeet & Wedding', cost: 0),
      ] else
        for (var i = 0; i < items; i++)
          InvoiceDeliverable(
            id: 'i$i',
            name:
                'Deliverable number ${i + 1} with a fairly descriptive package name',
            cost: 2500.0 + i,
          ),
    ],
  );

  final outDir = Platform.environment['INVOICE_PDF_OUT'];

  Future<Uint8List> build(String name, Invoice inv) async {
    final bytes = await InvoicePdfService.buildBytes(
      invoice: inv,
      studio: studio,
    );
    if (outDir != null && outDir.isNotEmpty) {
      File('$outDir/$name.pdf').writeAsBytesSync(bytes);
    }
    return bytes;
  }

  test('the INV-1023 layout fits on exactly one page', () async {
    expect(pageCount(await build('inv1023', invoice(2))), 1);
  });

  test(
    'an invoice with 40 line items still renders as a single page',
    () async {
      expect(pageCount(await build('inv_40_items', invoice(40))), 1);
    },
  );

  test('without UPI details the invoice is still one page', () async {
    expect(pageCount(await build('inv_no_upi', invoice(2, upi: ''))), 1);
  });
}
