import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lumen_studio/app/models/photographer_profile.dart';
import 'package:lumen_studio/app/models/photographer_review.dart';
import 'package:lumen_studio/app/models/user.dart';
import 'package:lumen_studio/app/providers/auth_provider.dart';
import 'package:lumen_studio/app/screens/reviews/photographer_reviews_section.dart';
import 'package:lumen_studio/app/screens/reviews/review_editor_sheet.dart';
import 'package:lumen_studio/app/services/api_service.dart';
import 'package:lumen_studio/app/services/review_service.dart';
import 'package:lumen_studio/app/widgets/star_rating.dart';
import 'package:provider/provider.dart';

const me = User(id: 'me_1', username: 'me', phone: '9000000000', studioName: 'My Studio');

Map<String, dynamic> reviewJson({
  String id = 'r1',
  int rating = 5,
  String comment = 'Great Drone Work',
  String reviewerId = 'other_1',
  String studio = 'Lens & Light',
}) =>
    {
      'id': id,
      'rating': rating,
      'comment': comment,
      'createdAt': '2026-11-20T10:00:00.000Z',
      'updatedAt': '2026-11-20T10:00:00.000Z',
      'edited': false,
      'reviewer': {'id': reviewerId, 'username': 'u', 'studioName': studio, 'ownerName': '', 'logoUrl': ''},
    };

Map<String, dynamic> summaryJson(double avg, int count, Map<String, int> b) =>
    {'average': avg, 'count': count, 'breakdown': b};

/// Fake reviews backend; records requests.
class FakeReviewsBackend {
  final requests = <http.Request>[];
  Map<String, dynamic>? myReview;
  final List<Map<String, dynamic>> others = [reviewJson(), reviewJson(id: 'r2', rating: 4, comment: '', studio: 'Frame Co')];

  Map<String, dynamic> get summary {
    final all = [...others, ?myReview];
    final b = {for (var s = 1; s <= 5; s++) '$s': all.where((r) => r['rating'] == s).length};
    final total = all.fold<int>(0, (t, r) => t + (r['rating'] as int));
    return summaryJson(all.isEmpty ? 0 : total / all.length, all.length, b);
  }

  late final client = MockClient((request) async {
    requests.add(request);
    http.Response ok(Map<String, dynamic> body, [int status = 200]) =>
        http.Response.bytes(utf8.encode(jsonEncode({'success': true, ...body})), status);
    switch (request.method) {
      case 'GET':
        return ok({
          'summary': summary,
          'reviews': [?myReview, ...others],
          'myReview': myReview,
          'hasMore': false,
        });
      case 'PUT':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = myReview == null;
        myReview = reviewJson(id: 'mine', rating: body['rating'] as int, comment: body['comment'] as String, reviewerId: me.id, studio: me.studioName);
        return ok({'review': myReview, 'summary': summary}, created ? 201 : 200);
      case 'DELETE':
        myReview = null;
        return ok({'summary': summary});
    }
    return http.Response('{}', 404);
  });

  ReviewService get service => ReviewService(api: ApiService(client: client));
}

Widget harness(Widget child) {
  final auth = AuthProvider()..setUserForTesting(me, 'tok_123');
  return ChangeNotifierProvider<AuthProvider>.value(
    value: auth,
    child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
  );
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('models', () {
    test('summary parses breakdown and formats labels', () {
      final s = ReviewSummary.fromJson(summaryJson(4.33, 3, {'5': 2, '3': 1}));
      expect(s.averageLabel, '4.3');
      expect(s.countLabel, '3 ratings');
      expect(s.breakdown[5], 2);
      expect(s.breakdown[1], 0);
      expect(s.share(5), closeTo(0.667, 0.001));
      expect(const ReviewSummary().hasRatings, isFalse);
    });

    test('Discover profiles carry ratings and can be refreshed', () {
      final p = PhotographerProfile.fromJson({'id': 'p1', 'username': 'x', 'phone': '', 'ratingAverage': 4.5, 'ratingCount': 8});
      expect(p.ratingAverage, 4.5);
      expect(p.ratingCount, 8);
      final updated = p.withRating(average: 4.2, count: 9);
      expect(updated.ratingCount, 9);
      expect(updated.id, 'p1');
      expect(PhotographerProfile.fromJson({'id': 'p2', 'username': 'y', 'phone': ''}).hasRatings, isFalse);
    });
  });

  testWidgets('RatingBadge shows average and count, or New', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Row(children: [RatingBadge(average: 4.56, count: 12), RatingBadge(average: 0, count: 0)]),
    ));
    expect(find.text('4.6 (12)'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
  });

  testWidgets('rate a photographer: stars + review, then edit, then delete', (tester) async {
    final backend = FakeReviewsBackend();
    ReviewSummary? reported;
    await tester.pumpWidget(harness(PhotographerReviewsSection(
      photographerId: 'p_bob',
      photographerName: 'Bob Weddings',
      service: backend.service,
      onSummaryChanged: (s) => reported = s,
    )));
    await tester.pumpAndSettle();

    // Existing reviews and summary are shown.
    expect(find.text('Lens & Light'), findsOneWidget);
    expect(find.text('Great Drone Work'), findsOneWidget);
    expect(find.text('4.5'), findsOneWidget);
    expect(find.text('2 ratings'), findsOneWidget);

    // Open the editor; submitting without stars is blocked.
    await tester.tap(find.text('Rate & review'));
    await tester.pumpAndSettle();
    expect(find.text('Rate Bob Weddings'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review_submit_button')));
    await tester.pump();
    expect(backend.requests.where((r) => r.method == 'PUT'), isEmpty);

    // Choose 3 stars, write a review (title-cased as typed), submit.
    await tester.tap(find.byKey(const ValueKey('star_input_3')));
    await tester.pump();
    expect(find.text('Good'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('review_comment_field')), 'on time, friendly crew');
    await tester.tap(find.byKey(const ValueKey('review_submit_button')));
    await tester.pumpAndSettle();

    final put = backend.requests.lastWhere((r) => r.method == 'PUT');
    expect(put.url.path, endsWith('/photographers/p_bob/reviews'));
    expect(put.headers['Authorization'], 'Bearer tok_123');
    expect(jsonDecode(put.body), {'rating': 3, 'comment': 'On Time, Friendly Crew'});
    expect(reported?.count, 3);
    expect(reported?.average, closeTo(4.0, 0.001));

    // The section now offers editing, and shows "(you)" on my review.
    expect(find.text('Edit your review (3★)'), findsOneWidget);
    expect(find.text('My Studio (you)'), findsOneWidget);

    // Edit: pre-filled with my rating; change to 5.
    await tester.tap(find.text('Edit your review (3★)'));
    await tester.pumpAndSettle();
    expect(find.text('Edit your review'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('review_comment_field')),
        matching: find.text('On Time, Friendly Crew'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('star_input_5')));
    await tester.tap(find.byKey(const ValueKey('review_submit_button')));
    await tester.pumpAndSettle();
    expect(find.text('Edit your review (5★)'), findsOneWidget);

    // Delete (with confirmation).
    await tester.tap(find.text('Edit your review (5★)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(backend.requests.last.method, 'GET'); // reloaded after DELETE
    expect(backend.requests.any((r) => r.method == 'DELETE'), isTrue);
    expect(find.text('Rate & review'), findsOneWidget);
    expect(reported?.count, 2);
    await tester.pump(const Duration(seconds: 11)); // let snackbars auto-dismiss
  });

  testWidgets('no rate button on your own profile', (tester) async {
    final backend = FakeReviewsBackend();
    await tester.pumpWidget(harness(PhotographerReviewsSection(
      photographerId: me.id,
      photographerName: 'My Studio',
      service: backend.service,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rate_photographer_button')), findsNothing);
    expect(find.text('2 ratings'), findsOneWidget);
  });

  testWidgets('shows server errors from the editor', (tester) async {
    final service = ReviewService(
      api: ApiService(
        client: MockClient((r) async => r.method == 'PUT'
            ? http.Response(jsonEncode({'success': false, 'message': 'Too many ratings in a short time.'}), 429)
            : http.Response(jsonEncode({'success': true, 'summary': summaryJson(0, 0, {}), 'reviews': [], 'myReview': null}), 200)),
      ),
    );
    await tester.pumpWidget(harness(Builder(
      builder: (context) => TextButton(
        onPressed: () => ReviewEditorSheet.show(context, photographerId: 'p', photographerName: 'P', service: service),
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('star_input_4')));
    await tester.tap(find.byKey(const ValueKey('review_submit_button')));
    await tester.pumpAndSettle();
    expect(find.text('Too many ratings in a short time.'), findsOneWidget);
    expect(find.text('Rate P'), findsOneWidget, reason: 'sheet stays open on error');
    await tester.pump(const Duration(seconds: 11)); // let the snackbar auto-dismiss
  });
}
