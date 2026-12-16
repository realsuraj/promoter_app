import 'package:flutter/services.dart';

class AppVersion {
  const AppVersion(this.version, this.build);

  final String version;
  final String build;

  String get label => '$version (build $build)';

  static Future<AppVersion?> installed() async {
    const channel = MethodChannel('promoter_kiosk/app_updates');
    try {
      final info = await channel.invokeMapMethod<String, String>(
        'installedVersion',
      );
      final version = info?['version'];
      final build = info?['build'];
      if (version == null ||
          version.isEmpty ||
          build == null ||
          build.isEmpty) {
        return null;
      }
      return AppVersion(version, build);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
