import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'apk_patch.dart';
import 'app_version.dart';

const _repository = 'realsuraj/promoter_app';
const _apkName = 'Promoter-Presence.apk';
final _sha256 = RegExp(r'^sha256:[a-f0-9]{64}$');

class ApkPatchUnavailable implements Exception {
  const ApkPatchUnavailable();
}

typedef _ReleaseAsset = ({Uri url, String digest, int? size});

class AndroidAppRelease {
  const AndroidAppRelease._(
    this.version,
    this.build,
    this._apk,
    this._patch,
    this._baseDigest,
  );

  final String version;
  final int build;
  final _ReleaseAsset _apk;
  final _ReleaseAsset? _patch;
  final String? _baseDigest;

  bool get hasPatch => _patch != null;
  AppVersion get appVersion => AppVersion(version, build.toString());

  static AndroidAppRelease? fromGitHub(
    Map<String, dynamic> release,
    int installedBuild, {
    bool includeCurrentOrOlder = false,
  }) {
    if (release['draft'] != false || release['prerelease'] != false) {
      return null;
    }
    final tag = release['tag_name'];
    final assets = release['assets'];
    if (tag is! String || assets is! List) return null;
    final match = RegExp(r'^v(\d+\.\d+\.\d+)\+([1-9]\d*)$').firstMatch(tag);
    if (match == null) return null;
    final build = int.tryParse(match.group(2)!);
    if (build == null ||
        build > 2100000000 ||
        (!includeCurrentOrOlder && build <= installedBuild)) {
      return null;
    }

    _ReleaseAsset? apk;
    _ReleaseAsset? patch;
    String? baseDigest;
    final patchName = RegExp(
      '^Promoter-Presence-from-$installedBuild-([a-f0-9]{64})[.]patch\$',
    );
    for (final asset in assets.whereType<Map>()) {
      final name = asset['name'];
      if (name is! String) continue;
      if (name == _apkName) {
        apk = _readAsset(asset, tag, name);
      } else if (patchName.firstMatch(name) case final base?) {
        final candidate = _readAsset(asset, tag, name);
        if (candidate?.size != null) {
          patch = candidate;
          baseDigest = 'sha256:${base.group(1)}';
        }
      }
    }
    if (apk == null) return null;
    final smallerPatch =
        apk.size != null && patch != null && patch.size! < apk.size!;
    return AndroidAppRelease._(
      match.group(1)!,
      build,
      apk,
      smallerPatch ? patch : null,
      smallerPatch ? baseDigest : null,
    );
  }

  static _ReleaseAsset? _readAsset(Map asset, String tag, String name) {
    final download = asset['browser_download_url'];
    final digest = asset['digest'];
    final size = asset['size'];
    if (asset['state'] != 'uploaded' ||
        download is! String ||
        digest is! String ||
        !_sha256.hasMatch(digest)) {
      return null;
    }
    final expected = Uri.https(
      'github.com',
      '/$_repository/releases/download/$tag/$name',
    );
    final url = Uri.tryParse(download);
    if (url == null ||
        url.scheme != 'https' ||
        url.authority != expected.authority ||
        url.pathSegments.join('/') != expected.pathSegments.join('/') ||
        url.hasQuery ||
        url.hasFragment) {
      return null;
    }
    return (
      url: expected,
      digest: digest,
      size: size is int && size > 0 ? size : null,
    );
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

  Future<AndroidAppRelease> check(int installedBuild) async {
    final response = await _http.get<Map<String, dynamic>>(
      'https://api.github.com/repos/$_repository/releases/latest',
      options: Options(headers: {'Accept': 'application/vnd.github+json'}),
    );
    final metadata = response.data;
    final release =
        metadata == null
            ? null
            : AndroidAppRelease.fromGitHub(
              metadata,
              installedBuild,
              includeCurrentOrOlder: true,
            );
    if (release == null)
      throw StateError('Android release metadata is unavailable');
    return release;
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
  ) => _downloadUpdate(release, onProgress, full: false);

  Future<void> downloadFull(
    AndroidAppRelease release,
    void Function(double?) onProgress,
  ) => _downloadUpdate(release, onProgress, full: true);

  Future<void> _downloadUpdate(
    AndroidAppRelease release,
    void Function(double?) onProgress, {
    required bool full,
  }) async {
    final cache = await _cacheDirectory();
    final directory = await Directory('${cache.path}/updates').create();
    final file = File('${directory.path}/$_apkName');
    if (await file.exists() &&
        await _matchesDigest(file, release._apk.digest)) {
      return;
    }

    final partial = File('${file.path}.part');
    try {
      if (full) {
        await _fetch(release._apk, partial, onProgress);
      } else {
        await _downloadPatch(release, directory, partial, onProgress);
        if (!await _matchesDigest(partial, release._apk.digest)) {
          throw const FormatException(
            'The rebuilt APK checksum does not match',
          );
        }
      }
      await partial.rename(file.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> _downloadPatch(
    AndroidAppRelease release,
    Directory directory,
    File output,
    void Function(double?) onProgress,
  ) async {
    final asset = release._patch;
    if (asset == null) throw const ApkPatchUnavailable();
    final source = await _android.invokeMethod<String>('installedApkPath');
    if (source == null) throw const ApkPatchUnavailable();
    final installedApk = File(source);
    if (!await installedApk.exists() ||
        !await _matchesDigest(installedApk, release._baseDigest!)) {
      throw const ApkPatchUnavailable();
    }

    final patch = File('${directory.path}/update.patch.part');
    try {
      await _fetch(asset, patch, onProgress);
      await applyApkPatch(
        base: installedApk,
        patch: patch,
        output: output,
        outputSize: release._apk.size!,
      );
    } finally {
      if (await patch.exists()) await patch.delete();
    }
  }

  Future<void> _fetch(
    _ReleaseAsset asset,
    File file,
    void Function(double?) onProgress,
  ) async {
    await _http.downloadUri(
      asset.url,
      file.path,
      onReceiveProgress:
          (received, total) => onProgress(total > 0 ? received / total : null),
    );
    onProgress(null);
    if ((asset.size != null && await file.length() != asset.size) ||
        !await _matchesDigest(file, asset.digest)) {
      throw const FormatException(
        'The update download checksum does not match',
      );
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
