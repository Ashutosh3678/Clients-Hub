import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lumen_studio/app/utils/title_case_formatter.dart';
import 'package:lumen_studio/app/widgets/studio_text_field.dart';

void main() {
  group('TitleCaseTextFormatter.apply', () {
    test('capitalises the first letter of every word', () {
      expect(TitleCaseTextFormatter.apply('wedding at taj falaknuma palace'),
          'Wedding At Taj Falaknuma Palace');
      expect(TitleCaseTextFormatter.apply('  two  spaces\nnew line'), '  Two  Spaces\nNew Line');
    });

    test('keeps the rest of each word as typed (acronyms, brands)', () {
      expect(TitleCaseTextFormatter.apply('pay via UPI in 4K quality'), 'Pay Via UPI In 4K Quality');
      expect(TitleCaseTextFormatter.apply('mcDonald and DJI mavic'), 'McDonald And DJI Mavic');
    });

    test('starts new words after hyphens, slashes, brackets and ampersands', () {
      expect(TitleCaseTextFormatter.apply('pre-wedding photo/video (candid) haldi&mehendi'),
          'Pre-Wedding Photo/Video (Candid) Haldi&Mehendi');
    });

    test('leaves links, emails and handles untouched', () {
      expect(TitleCaseTextFormatter.apply('see maps.app.goo.gl/abc or mail name@gmail.com'),
          'See maps.app.goo.gl/abc Or Mail name@gmail.com');
      expect(TitleCaseTextFormatter.apply('portfolio https://www.site.com and @yuva_photo'),
          'Portfolio https://www.site.com And @yuva_photo');
    });

    test('never changes the text length (cursor stays in place)', () {
      const input = 'straße ß ﬁne';
      expect(TitleCaseTextFormatter.apply(input).length, input.length);
    });

    test('keeps the selection when formatting a keystroke', () {
      const formatter = TitleCaseTextFormatter();
      final result = formatter.formatEditUpdate(
        TextEditingValue.empty,
        const TextEditingValue(text: 'john d', selection: TextSelection.collapsed(offset: 6)),
      );
      expect(result.text, 'John D');
      expect(result.selection.baseOffset, 6);
    });
  });

  group('TitleCasePolicy', () {
    test('title-cases ordinary fields', () {
      for (final label in ['Client Name *', 'Event Name', 'Studio address *', 'Notes (Optional)', 'About']) {
        expect(TitleCasePolicy.shouldTitleCase(label: label), isTrue, reason: label);
      }
    });

    test('keeps credentials, identifiers, numbers and links exactly as typed', () {
      for (final label in [
        'Username', 'Email or username', 'Email Address', 'Create password', 'Verification Code',
        'UPI ID', 'Instagram', 'Website (optional)', 'Phone Number *', 'Mobile number *',
        'Amount (₹)', 'Total Package (₹)', 'Reference / Txn ID (Optional)', 'Number of Shoots',
      ]) {
        expect(TitleCasePolicy.shouldTitleCase(label: label), isFalse, reason: label);
      }
      expect(TitleCasePolicy.shouldTitleCase(label: 'Name', obscureText: true), isFalse);
      expect(TitleCasePolicy.shouldTitleCase(label: 'X', keyboardType: TextInputType.emailAddress), isFalse);
      expect(TitleCasePolicy.shouldTitleCase(label: 'X', keyboardType: TextInputType.number), isFalse);
      expect(TitleCasePolicy.shouldTitleCase(label: 'X', autofillHints: const [AutofillHints.username]), isFalse);
    });
  });

  testWidgets('StudioTextField title-cases names but not emails', (tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    final name = TextEditingController();
    final email = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          StudioTextField(label: 'Client Name *', controller: name),
          StudioTextField(label: 'Email Address', controller: email, keyboardType: TextInputType.emailAddress),
        ]),
      ),
    ));
    await tester.enterText(find.byType(TextFormField).at(0), 'priya sharma');
    await tester.enterText(find.byType(TextFormField).at(1), 'priya.sharma@gmail.com');
    expect(name.text, 'Priya Sharma');
    expect(email.text, 'priya.sharma@gmail.com');
  });
}
