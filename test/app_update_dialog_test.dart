import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/updates/app_update_dialog.dart';
import 'package:promoter_kiosk/core/updates/github_app_updates.dart';

void main() {
  final release =
      AndroidAppRelease.fromGitHub({
        'tag_name': 'v0.1.2+3',
        'draft': false,
        'prerelease': false,
        'assets': [
          {
            'name': 'Promoter-Presence.apk',
            'state': 'uploaded',
            'browser_download_url':
                'https://github.com/realsuraj/promoter_app/'
                'releases/download/v0.1.2%2B3/Promoter-Presence.apk',
            'digest': 'sha256:${'a' * 64}',
          },
        ],
      }, 2)!;

  testWidgets('resumes the download after Android grants install access', (
    tester,
  ) async {
    final updates = _TestUpdates();
    addTearDown(updates.close);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => showDialog<void>(
                        context: context,
                        builder:
                            (_) => AppUpdateDialog(
                              updates: updates,
                              release: release,
                            ),
                      ),
                  child: const Text('Show update'),
                ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show update'));
    await tester.pumpAndSettle();
    expect(find.text('App update available'), findsOneWidget);
    expect(find.textContaining('Version 0.1.2'), findsOneWidget);
    await tester.tap(find.text('Download and install'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Allow installs'), findsOneWidget);
    expect(updates.downloaded, isNull);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    updates.permissionGranted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(updates.downloaded?.build, 3);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );

    updates.installerOpened.complete();
    await tester.pumpAndSettle();
    expect(find.text('App update available'), findsNothing);
  });
}

class _TestUpdates extends GitHubAppUpdates {
  final installerOpened = Completer<void>();
  bool permissionGranted = false;
  AndroidAppRelease? downloaded;

  @override
  Future<bool> prepareInstall() async => permissionGranted;

  @override
  Future<bool> canInstall() async => permissionGranted;

  @override
  Future<void> install(
    AndroidAppRelease release,
    void Function(double?) onProgress,
  ) {
    downloaded = release;
    onProgress(0.5);
    return installerOpened.future;
  }
}
