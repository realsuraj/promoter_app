import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _repository = 'realsuraj/promoter_app';
const _apkName = 'Promoter-Presence.apk';

class AndroidAppRelease {
  const AndroidAppRelease._(this.version, this.build, this.url, this.digest);

  final String version;
  final int build;
  final Uri url;
  final String digest;

  static AndroidAppRelease? fromGitHub(
    Map<String, dynamic> release,
    int installedBuild,
  ) {
    if (release['draft'] != false || release['prerelease'] != false) {
      return null;
    }
    final tag = release['tag_name'];
    final assets = release['assets'];
    if (tag is! String || assets is! List) return null;
    final match = RegExp(r'^v(\d+\.\d+\.\d+)\+([1-9]\d*)$').firstMatch(tag);
    if (match == null) return null;
    final build = int.tryParse(match.group(2)!);
    if (build == null || build <= installedBuild || build > 2100000000) {
      return null;
    }

    for (final asset in assets.whereType<Map>()) {
      if (asset['name'] != _apkName || asset['state'] != 'uploaded') continue;
      final download = asset['browser_download_url'];
      final digest = asset['digest'];
      if (download is! String ||
          digest is! String ||
          !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
        continue;
      }
      final expected = Uri.https(
        'github.com',
        '/$_repository/releases/download/$tag/$_apkName',
      );
      final url = Uri.tryParse(download);
      if (url == null ||
          url.scheme != 'https' ||
          url.authority != expected.authority ||
          url.pathSegments.join('/') != expected.pathSegments.join('/') ||
          url.hasQuery ||
          url.hasFragment) {
        continue;
      }
      return AndroidAppRelease._(match.group(1)!, build, expected, digest);
    }
    return null;
  }
}

class GitHubAppUpdates {
  GitHubAppUpdates({
    Dio? http,
    Future<Directory> Function() cacheDirectory = getTemporaryDirectory,
  }) : _cacheDirectory = cacheDirectory,
       _http =
           http ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 30),
             ),
           );

  static const _android = MethodChannel('promoter_kiosk/app_updates');
  final Dio _http;
  final Future<Directory> Function() _cacheDirectory;

  Future<AndroidAppRelease?> check() async {
    final build = await _android.invokeMethod<int>('installedBuild');
    if (build == null) throw StateError('Android version code is unavailable');
    final response = await _http.get<Map<String, dynamic>>(
      'https://api.github.com/repos/$_repository/releases/latest',
      options: Options(headers: {'Accept': 'application/vnd.github+json'}),
    );
    return AndroidAppRelease.fromGitHub(response.data!, build);
  }

  Future<bool> prepareInstall() async =>
      await _android.invokeMethod<bool>('prepareInstall') ?? false;

  Future<bool> canInstall() async =>
      await _android.invokeMethod<bool>('canInstall') ?? false;

  Future<String?> takeInstalledUpdate() =>
      _android.invokeMethod<String>('takeInstalledUpdate');

  Future<void> download(
    AndroidAppRelease release,
    void Function(double?) onProgress,
  ) async {
    final cache = await _cacheDirectory();
    final directory = await Directory('${cache.path}/updates').create();
    final file = File('${directory.path}/$_apkName');
    if (await file.exists() && await _matchesDigest(file, release.digest)) {
      return;
    }

    final partial = File('${file.path}.part');
    try {
      await _http.downloadUri(
        release.url,
        partial.path,
        onReceiveProgress:
            (received, total) =>
                onProgress(total > 0 ? received / total : null),
      );
      onProgress(null);
      if (!await _matchesDigest(partial, release.digest)) {
        throw const FormatException('The APK checksum does not match');
      }
      await partial.rename(file.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> openInstaller(AndroidAppRelease release) =>
      _android.invokeMethod<void>('install', release.build);

  Future<bool> _matchesDigest(File file, String digest) async {
    final sink = Sha256().newHashSink();
    await for (final chunk in file.openRead()) {
      sink.add(chunk);
    }
    sink.close();
    final hash = await sink.hash();
    final hex =
        hash.bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return 'sha256:$hex' == digest;
  }

  void close() => _http.close(force: true);
}
