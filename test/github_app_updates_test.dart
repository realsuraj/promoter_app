import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/updates/app_version.dart';
import 'package:promoter_kiosk/core/updates/github_app_updates.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic> release({String tag = 'v0.10.0+10'}) => {
    'draft': false,
    'prerelease': false,
    'tag_name': tag,
    'assets': [
      <String, Object?>{
        'name': 'Promoter-Presence.apk',
        'state': 'uploaded',
        'digest': 'sha256:${'a' * 64}',
        'browser_download_url':
            'https://github.com/realsuraj/promoter_app/'
            'releases/download/${tag.replaceAll('+', '%2B')}/Promoter-Presence.apk',
      },
    ],
  };

  test('offers a newer Android version code', () {
    final update = AndroidAppRelease.fromGitHub(release(), 9);
    expect(update?.version, '0.10.0');
    expect(update?.build, 10);
  });

  test('ignores installed, older, malformed, draft and preview releases', () {
    expect(AndroidAppRelease.fromGitHub(release(), 10), isNull);
    expect(AndroidAppRelease.fromGitHub(release(), 11), isNull);
    expect(AndroidAppRelease.fromGitHub(release(tag: 'v1.0.0'), 9), isNull);
    expect(
      AndroidAppRelease.fromGitHub(release()..['draft'] = true, 9),
      isNull,
    );
    expect(
      AndroidAppRelease.fromGitHub(release()..['prerelease'] = true, 9),
      isNull,
    );
  });

  test('reads the installed version name and build from the device', () async {
    const channel = MethodChannel('promoter_kiosk/app_updates');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'installedVersion');
      return {'version': '0.10.0', 'build': '10'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect((await AppVersion.installed())?.label, '0.10.0 (build 10)');
  });

  test(
    'checks the published version even when the installed build is current',
    () async {
      final http = Dio();
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest:
              (options, handler) => handler.resolve(
                Response(
                  requestOptions: options,
                  data: release(),
                  statusCode: 200,
                ),
              ),
        ),
      );
      final updates = GitHubAppUpdates(http: http);
      addTearDown(updates.close);
      final latest = await updates.check(10);
      expect(latest.appVersion.label, '0.10.0 (build 10)');
    },
  );

  test('requires the release APK and digest from the expected repository', () {
    for (final invalidField
        in {
          'name': 'source.zip',
          'state': 'new',
          'digest': null,
          'browser_download_url': 'https://example.com/Promoter-Presence.apk',
        }.entries) {
      final metadata = release();
      metadata['assets'][0][invalidField.key] = invalidField.value;
      expect(AndroidAppRelease.fromGitHub(metadata, 9), isNull);
    }
  });

  test(
    'reuses a verified APK after reopening and replaces an invalid cache',
    () async {
      final cache = await Directory.systemTemp.createTemp(
        'promoter-update-test-',
      );
      addTearDown(() => cache.delete(recursive: true));
      final bytes = [1, 2, 3];
      final metadata = release();
      metadata['assets'][0]['digest'] =
          'sha256:039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81';
      final update = AndroidAppRelease.fromGitHub(metadata, 9)!;
      var downloadRequests = 0;

      GitHubAppUpdates openUpdater() {
        final http = Dio();
        http.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              downloadRequests++;
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: ResponseBody.fromBytes(bytes, 200),
                ),
              );
            },
          ),
        );
        final updates = GitHubAppUpdates(
          http: http,
          cacheDirectory: () async => cache,
        );
        addTearDown(updates.close);
        return updates;
      }

      await openUpdater().downloadFull(update, (_) {});
      final reopened = openUpdater();
      await reopened.downloadFull(update, (_) {});
      expect(downloadRequests, 1);

      final cachedApk = File('${cache.path}/updates/Promoter-Presence.apk');
      await cachedApk.writeAsBytes([0]);
      await reopened.downloadFull(update, (_) {});
      expect(downloadRequests, 2);
      expect(await cachedApk.readAsBytes(), bytes);
    },
  );

  test('downloads only the matching patch and reconstructs the APK', () async {
    final cache = await Directory.systemTemp.createTemp('promoter-patch-test-');
    final installed = await File(
      '${cache.path}/installed.apk',
    ).writeAsBytes(List.filled(128, 7));
    final updatedBytes = [...List.filled(128, 7), 3, 4];
    final instructions =
        ByteData(12)
          ..setInt32(0, -128)
          ..setInt32(8, 2);
    final patch = gzip.encode([
      0x50,
      0x41,
      0x50,
      0x01,
      ...instructions.buffer.asUint8List(),
      3,
      4,
    ]);
    final baseHash = await _digest(await installed.readAsBytes());
    final name = 'Promoter-Presence-from-9-${baseHash.substring(7)}.patch';
    final metadata = release();
    metadata['assets'][0]['digest'] = await _digest(updatedBytes);
    metadata['assets'][0]['size'] = updatedBytes.length;
    metadata['assets'].add({
      'name': name,
      'state': 'uploaded',
      'digest': await _digest(patch),
      'size': patch.length,
      'browser_download_url':
          'https://github.com/realsuraj/promoter_app/releases/download/v0.10.0%2B10/$name',
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('promoter_kiosk/app_updates');
    messenger.setMockMethodCallHandler(channel, (call) async => installed.path);
    final http = Dio();
    final requested = <String>[];
    var responseBytes = patch;
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requested.add(options.uri.pathSegments.last);
          handler.resolve(
            Response(
              requestOptions: options,
              data: ResponseBody.fromBytes(responseBytes, 200),
            ),
          );
        },
      ),
    );
    final updates = GitHubAppUpdates(
      http: http,
      cacheDirectory: () async => cache,
    );
    addTearDown(() async {
      updates.close();
      messenger.setMockMethodCallHandler(channel, null);
      await cache.delete(recursive: true);
    });

    final update = AndroidAppRelease.fromGitHub(metadata, 9)!;
    expect(update.hasPatch, isTrue);
    expect(AndroidAppRelease.fromGitHub(metadata, 8)?.hasPatch, isFalse);
    await updates.download(update, (_) {});
    expect(requested, [name]);
    final rebuilt = File('${cache.path}/updates/Promoter-Presence.apk');
    expect(await rebuilt.readAsBytes(), updatedBytes);

    await rebuilt.delete();
    await installed.writeAsBytes([0]);
    await expectLater(
      updates.download(update, (_) {}),
      throwsA(isA<ApkPatchUnavailable>()),
    );
    expect(requested, [name]);

    await installed.writeAsBytes(List.filled(128, 7));
    responseBytes = [...patch]..[0] = 0;
    await expectLater(updates.download(update, (_) {}), throwsFormatException);
    expect(await rebuilt.exists(), isFalse);
  });
}

Future<String> _digest(List<int> bytes) async {
  final hash = await Sha256().hash(bytes);
  return 'sha256:${hash.bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}';
}
