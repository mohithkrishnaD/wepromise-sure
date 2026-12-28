import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api_config.dart';

class LaptopAppUpdate {
  final bool available;
  final bool hasNewerBuild;
  final String version;
  final int remoteBuildNumber;
  final int installedBuildNumber;
  final int sizeBytes;
  final String sha256;
  final String downloadUrl;

  const LaptopAppUpdate({
    required this.available,
    required this.hasNewerBuild,
    required this.version,
    required this.remoteBuildNumber,
    required this.installedBuildNumber,
    required this.sizeBytes,
    required this.sha256,
    required this.downloadUrl,
  });

  String get sizeLabel => '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class AppUpdateService {
  static const String _dismissedShaPref = 'laptop_apk_dismissed_sha_v1';

  Future<LaptopAppUpdate?> checkForLaptopUpdate({bool respectDismissed = true}) async {
    try {
      final base = ApiConfig.baseUrl;
      if (base.isEmpty) return null;

      final uri = Uri.parse('$base/mobile/latest');
      final response = await http.get(uri).timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return null;

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['available'] != true) return null;

      final pkg = await PackageInfo.fromPlatform();
      final installedBuild = int.tryParse(pkg.buildNumber) ?? 0;
      final remoteBuild = int.tryParse(json['build_number']?.toString() ?? '') ?? 0;
      final remoteSha = json['sha256']?.toString() ?? '';
      final remoteVersion = json['version']?.toString() ?? '1.2.0';
      final sizeBytes = int.tryParse(json['size_bytes']?.toString() ?? '') ?? 0;
      final downloadPath = json['download_path']?.toString() ?? '/mobile/sure-mobile.apk';

      if (respectDismissed && remoteSha.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(_dismissedShaPref) == remoteSha) {
          return null;
        }
      }

      final hasNewer = remoteBuild > installedBuild;

      return LaptopAppUpdate(
        available: true,
        hasNewerBuild: hasNewer,
        version: remoteVersion,
        remoteBuildNumber: remoteBuild,
        installedBuildNumber: installedBuild,
        sizeBytes: sizeBytes,
        sha256: remoteSha,
        downloadUrl: '$base$downloadPath',
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> dismissForSha(String sha256) async {
    if (sha256.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dismissedShaPref, sha256);
  }

  Future<bool> openDownloadInBrowser(String url) async {
    final uri = Uri.parse(url);
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
