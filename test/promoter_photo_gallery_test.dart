import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/profile/presentation/promoter_photo_gallery.dart';
import 'package:promoter_kiosk/features/profile/presentation/promoter_photo_upload.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';

class _PhotoApi extends ApiClient {
  _PhotoApi() : super(TokenStore(const FlutterSecureStorage()));
  final previews = <bool>[];

  @override
  Future<({List<PromoterPhoto> items, String? nextBefore})> getMyPhotos({
    String? before,
  }) async => (
    items: [
      PromoterPhoto.fromJson({
        'id': before ?? 'one',
        'imageUrl': '/photos/${before ?? 'one'}',
        'kind': before == null ? 'WORK' : 'PROFILE',
        'uploadedAt': '2026-12-15T10:00:00Z',
      }),
    ],
    nextBefore: before == null ? 'next' : null,
  );

  @override
  Future<Uint8List> promoterPhoto(String url, {bool thumbnail = false}) async {
    previews.add(thumbnail);
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jIh0AAAAASUVORK5CYII=',
    );
  }
}

void main() {
  testWidgets('attendance photos use the camera without an issue report', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => Navigator.of(context).push<String>(
                        MaterialPageRoute(
                          builder:
                              (_) => const PromoterPhotoUpload.attendance(
                                owner: 'promoter',
                                punchId: 'punch',
                              ),
                        ),
                      ),
                  child: const Text('Open punch photo'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open punch photo'));
    await tester.pumpAndSettle();
    expect(find.text('Attendance photos'), findsOneWidget);
    expect(find.text('Take store photo'), findsOneWidget);
    expect(find.text('Gallery'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Send report'), findsNothing);
    expect(find.textContaining('GPS location'), findsOneWidget);
    expect(find.text('Upload 0 photos'), findsNothing);
    expect(find.text('Take store photo').hitTestable(), findsOneWidget);

    await tester.tap(find.text('Add photos later'));
    await tester.pumpAndSettle();
    expect(find.text('Open punch photo'), findsOneWidget);
  });

  testWidgets('issue report uses only the camera and requires a description', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PromoterPhotoUpload(owner: 'owner', profile: false, issue: true),
      ),
    );
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Gallery'), findsNothing);
    expect(find.text('Describe the issue'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('lists uploads, loads another page and opens the full photo', (
    tester,
  ) async {
    final api = _PhotoApi();
    await tester.pumpWidget(
      RepositoryProvider<ApiClient>.value(
        value: api,
        child: const MaterialApp(home: PromoterPhotoGallery()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Work photo'), findsOneWidget);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('Profile photo'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);

    await tester.tap(find.text('Work photo'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(api.previews, containsAllInOrder([true, false]));
  });
}
