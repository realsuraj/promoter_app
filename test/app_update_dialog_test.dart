import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:promoter_kiosk/core/updates/app_update_dialog.dart';
import 'package:promoter_kiosk/core/updates/app_version.dart';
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
                        barrierDismissible: false,
                        builder:
                            (_) => AppUpdateDialog(
                              updates: updates,
                              release: release,
                              installedVersion: const AppVersion('0.1.1', '2'),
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
    expect(find.text('App update required'), findsOneWidget);
    expect(find.text('Installed version: 0.1.1 (build 2)'), findsOneWidget);
    expect(
      find.text('Latest Android version: 0.1.2 (build 3)'),
      findsOneWidget,
    );
    await tester.tap(find.text('Download full APK'));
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

    await tester.tapAt(const Offset(5, 5));
    updates.downloadFinished.complete();
    await tester.pumpAndSettle();
    expect(updates.installerLaunches, 1);

    await tester.tapAt(const Offset(5, 5));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('App update required'), findsOneWidget);
    expect(find.text('Later'), findsNothing);
    expect(find.textContaining('Update downloaded'), findsOneWidget);

    await tester.tap(find.text('Install update'));
    await tester.pumpAndSettle();
    expect(updates.installerLaunches, 2);
  });

  testWidgets('keeps the update visible and downloading across app pages', (
    tester,
  ) async {
    final updates = _TestUpdates()..permissionGranted = true;
    addTearDown(updates.close);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('Splash')),
        ),
        GoRoute(
          path: '/sales',
          builder: (_, _) => const Scaffold(body: Text('Home')),
        ),
        GoRoute(
          path: '/history',
          builder: (_, _) => const Scaffold(body: Text('History')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder:
            (_, child) => AppUpdateOverlay(
              child: child!,
              dialog: AppUpdateDialog(
                updates: updates,
                release: release,
                installedVersion: const AppVersion('0.1.1', '2'),
              ),
            ),
      ),
    );
    expect(find.text('Splash'), findsOneWidget);
    expect(find.text('App update required'), findsOneWidget);
    await tester.tap(find.text('Download full APK'));
    await tester.pump();

    for (final (path, label) in [('/sales', 'Home'), ('/history', 'History')]) {
      router.go(path);
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(find.text('App update required'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
    }

    updates.downloadFinished.complete();
    await tester.pumpAndSettle();
    expect(updates.installerLaunches, 1);
    expect(find.text('Install update'), findsOneWidget);
  });
}

class _TestUpdates extends GitHubAppUpdates {
  final downloadFinished = Completer<void>();
  int installerLaunches = 0;
  bool permissionGranted = false;
  AndroidAppRelease? downloaded;

  @override
  Future<bool> prepareInstall() async => permissionGranted;

  @override
  Future<bool> canInstall() async => permissionGranted;

  @override
  Future<void> downloadFull(
    AndroidAppRelease release,
    void Function(double?) onProgress,
  ) {
    downloaded = release;
    onProgress(0.5);
    return downloadFinished.future;
  }

  @override
  Future<void> openInstaller(AndroidAppRelease release) async {
    installerLaunches++;
  }
}
