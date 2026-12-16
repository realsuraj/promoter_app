import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/updates/github_app_updates.dart';

void main() {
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
}
