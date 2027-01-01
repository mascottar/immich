import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/utils/bytes_units.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// GitHub repository (`owner/repo`) queried for In-App Updates.
/// Can be overridden at build time via `--dart-define=UPDATE_REPO=owner/repo`.
const String kUpdateGitHubRepo = String.fromEnvironment('UPDATE_REPO', defaultValue: 'mascottar/immich');

/// Current multi-account release build tag (embedded at build time via
/// `--dart-define=MULTI_BUILD_TAG=v3.4.2-multi.1`).
const String kMultiBuildTag = String.fromEnvironment('MULTI_BUILD_TAG', defaultValue: 'v3.4.2-multi.1');

class GitHubReleaseInfo {
  final String tagName;
  final String title;
  final String changelog;
  final String htmlUrl;
  final String? apkDownloadUrl;
  final String? apkFileName;
  final int? apkSizeBytes;
  final String? ipaDownloadUrl;
  final String? ipaFileName;
  final int? ipaSizeBytes;
  final bool isNewer;

  const GitHubReleaseInfo({
    required this.tagName,
    required this.title,
    required this.changelog,
    required this.htmlUrl,
    this.apkDownloadUrl,
    this.apkFileName,
    this.apkSizeBytes,
    this.ipaDownloadUrl,
    this.ipaFileName,
    this.ipaSizeBytes,
    required this.isNewer,
  });
}

class InAppUpdaterService {
  static const MethodChannel _channel = MethodChannel('app.immich.multi/updater');
  static final _log = Logger('InAppUpdaterService');

  static Future<GitHubReleaseInfo?> checkLatestRelease() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final uri = Uri.parse('https://api.github.com/repos/$kUpdateGitHubRepo/releases/latest');
      final response = await http
          .get(
            uri,
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': Platform.isIOS ? 'immich-multi-account-ios' : 'immich-multi-account-android',
            },
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        _log.fine('GitHub release check returned HTTP ${response.statusCode}');
        return null;
      }

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final tagName = (json['tag_name'] as String?)?.trim() ?? '';
      if (tagName.isEmpty) {
        return null;
      }

      final title = (json['name'] as String?)?.trim();
      final body = (json['body'] as String?)?.trim() ?? '';
      final htmlUrl = (json['html_url'] as String?) ?? 'https://github.com/$kUpdateGitHubRepo/releases';
      final assets = (json['assets'] as List<dynamic>?)?.whereType<Map<String, dynamic>>().toList() ?? const [];

      // Prefer universal APK, then arm64-v8a APK, then any APK
      Map<String, dynamic>? chosenApk;
      for (final asset in assets) {
        final name = ((asset['name'] as String?) ?? '').toLowerCase();
        if (!name.endsWith('.apk')) {
          continue;
        }
        if (name.contains('universal') || (!name.contains('armeabi') && !name.contains('x86'))) {
          chosenApk = asset;
          if (name.contains('universal')) {
            break;
          }
        }
        chosenApk ??= asset;
      }

      Map<String, dynamic>? chosenIpa;
      for (final asset in assets) {
        final name = ((asset['name'] as String?) ?? '').toLowerCase();
        if (!name.endsWith('.ipa')) {
          continue;
        }
        chosenIpa ??= asset;
        if (name.contains('unsigned')) {
          chosenIpa = asset;
          break;
        }
      }

      final newer = _isRemoteNewer(
        remoteTag: tagName,
        currentVersion: packageInfo.version,
        currentTag: kMultiBuildTag,
      );

      return GitHubReleaseInfo(
        tagName: tagName,
        title: (title != null && title.isNotEmpty) ? title : tagName,
        changelog: body,
        htmlUrl: htmlUrl,
        apkDownloadUrl: chosenApk?['browser_download_url'] as String?,
        apkFileName: chosenApk?['name'] as String?,
        apkSizeBytes: chosenApk?['size'] as int?,
        ipaDownloadUrl: chosenIpa?['browser_download_url'] as String?,
        ipaFileName: chosenIpa?['name'] as String?,
        ipaSizeBytes: chosenIpa?['size'] as int?,
        isNewer: newer,
      );
    } catch (error, stack) {
      _log.warning('Failed to check GitHub updates', error, stack);
      return null;
    }
  }

  /// Compares version tags like `v3.4.2-multi.2` against `v3.4.2-multi.1` or `3.4.2`.
  static bool _isRemoteNewer({
    required String remoteTag,
    required String currentVersion,
    required String currentTag,
  }) {
    final normalizedRemote = remoteTag.trim().toLowerCase();
    final normalizedCurrent = currentTag.trim().toLowerCase();
    if (normalizedRemote == normalizedCurrent) {
      return false;
    }

    final remoteParsed = _parseVersionTuple(normalizedRemote);
    final currentParsed = _parseVersionTuple(normalizedCurrent.isNotEmpty ? normalizedCurrent : currentVersion);

    for (var i = 0; i < 4; i++) {
      if (remoteParsed[i] > currentParsed[i]) {
        return true;
      }
      if (remoteParsed[i] < currentParsed[i]) {
        return false;
      }
    }
    return false;
  }

  /// Returns `[major, minor, patch, multiRevision]`.
  static List<int> _parseVersionTuple(String raw) {
    final cleaned = raw.startsWith('v') ? raw.substring(1) : raw;
    final parts = cleaned.split('-');
    final semver = parts.first.split('.');
    final major = semver.isNotEmpty ? int.tryParse(semver[0]) ?? 0 : 0;
    final minor = semver.length > 1 ? int.tryParse(semver[1]) ?? 0 : 0;
    final patch = semver.length > 2 ? int.tryParse(semver[2]) ?? 0 : 0;

    int multiRev = 0;
    if (parts.length > 1) {
      final match = RegExp(r'(\d+)$').firstMatch(parts.sublist(1).join('-'));
      if (match != null) {
        multiRev = int.tryParse(match.group(1)!) ?? 0;
      }
    }
    return [major, minor, patch, multiRev];
  }

  static Future<String> downloadApk(
    GitHubReleaseInfo release, {
    required void Function(double progress, int received, int total) onProgress,
  }) async {
    final url = release.apkDownloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError('ไม่พบไฟล์ .apk ใน Release นี้');
    }

    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));
      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw HttpException('ดาวน์โหลดไม่สำเร็จ (HTTP ${response.statusCode})');
      }

      final total = response.contentLength ?? release.apkSizeBytes ?? 0;
      final tempDir = await getTemporaryDirectory();
      final updateDir = Directory(p.join(tempDir.path, 'app_updates'));
      if (!updateDir.existsSync()) {
        await updateDir.create(recursive: true);
      }

      final safeName = (release.apkFileName ?? 'immich-multi-update.apk').replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final targetFile = File(p.join(updateDir.path, safeName));
      final sink = targetFile.openWrite();

      int received = 0;
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          final progress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
          onProgress(progress, received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      return targetFile.path;
    } finally {
      client.close();
    }
  }

  /// Launches the Android native package installer for [filePath].
  /// Returns `'started'` if installer opened, or `'permission_required'` if
  /// Android settings opened to grant "Install unknown apps".
  static Future<String> installApk(String filePath) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('การติดตั้งไฟล์ .apk รองรับเฉพาะ Android');
    }
    final result = await _channel.invokeMethod<String>('installApk', {'filePath': filePath});
    return result ?? 'started';
  }
}

final latestAppReleaseProvider = FutureProvider<GitHubReleaseInfo?>((ref) {
  return InAppUpdaterService.checkLatestRelease();
});

Future<void> showAppUpdateDialog(BuildContext context, {GitHubReleaseInfo? initialRelease}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _AppUpdateDialog(initialRelease: initialRelease),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  final GitHubReleaseInfo? initialRelease;

  const _AppUpdateDialog({this.initialRelease});

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  GitHubReleaseInfo? _release;
  bool _checking = false;
  bool _downloading = false;
  double _progress = 0;
  String _statusText = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _release = widget.initialRelease;
    if (_release == null) {
      unawaited(_checkNow());
    }
  }

  Future<void> _checkNow() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    final info = await InAppUpdaterService.checkLatestRelease();
    if (!mounted) {
      return;
    }
    setState(() {
      _checking = false;
      _release = info;
      if (info == null) {
        _error = 'ไม่สามารถตรวจสอบอัปเดตจาก GitHub ($kUpdateGitHubRepo) ได้ในขณะนี้';
      }
    });
  }

  Future<void> _startDownloadAndInstall() async {
    final release = _release;
    if (release == null || _downloading) {
      return;
    }
    setState(() {
      _downloading = true;
      _progress = 0;
      _error = null;
      _statusText = 'กำลังดาวน์โหลดไฟล์ติดตั้ง (.apk)...';
    });

    try {
      final apkPath = await InAppUpdaterService.downloadApk(
        release,
        onProgress: (progress, received, total) {
          if (!mounted) {
            return;
          }
          setState(() {
            _progress = progress;
            final recText = formatBytes(received);
            final totText = total > 0 ? ' / ${formatBytes(total)}' : '';
            _statusText = 'กำลังดาวน์โหลด $recText$totText';
          });
        },
      );

      if (!mounted) {
        return;
      }
      setState(() {
        _progress = 1.0;
        _statusText = 'กำลังเปิดหน้าติดตั้งของ Android...';
      });

      final installStatus = await InAppUpdaterService.installApk(apkPath);
      if (!mounted) {
        return;
      }
      setState(() {
        _downloading = false;
        _statusText = installStatus == 'permission_required'
            ? 'กรุณาเปิดสิทธิ์ "ติดตั้งแอปที่ไม่รู้จัก" แล้วกดปุ่มอัปเดตอีกครั้ง'
            : 'เปิดหน้าติดตั้งแล้ว ข้อมูลทุกบัญชีจะอยู่ครบครับ';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _downloading = false;
        _error = 'อัปเดตไม่สำเร็จ: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    final hasUpdate = release?.isNewer == true;
    final isIOS = Platform.isIOS;
    final colorScheme = context.colorScheme;

    return AlertDialog(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
      title: const Text('อัปเดตแอป Immich Multi'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('รุ่นปัจจุบัน: $kMultiBuildTag', style: context.textTheme.bodySmall),
              const SizedBox(height: 10),
              if (_checking)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Row(
                    children: [
                      SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      SizedBox(width: 12),
                      Text('กำลังตรวจสอบรุ่นใหม่จาก GitHub...'),
                    ],
                  ),
                )
              else if (_error != null)
                Text(_error!, style: context.textTheme.bodyMedium?.copyWith(color: colorScheme.error))
              else if (release != null) ...[
                Text(
                  hasUpdate ? 'พบรุ่นใหม่: ${release.tagName}' : 'คุณใช้รุ่นล่าสุดแล้ว (${release.tagName})',
                  style: context.textTheme.titleSmall?.copyWith(
                    color: hasUpdate ? Colors.green : colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if ((isIOS ? release.ipaSizeBytes : release.apkSizeBytes) != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'ขนาดไฟล์: ${formatBytes((isIOS ? release.ipaSizeBytes : release.apkSizeBytes)!)}',
                    style: context.textTheme.bodySmall,
                  ),
                ],
                if (release.changelog.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest.withAlpha(120),
                      borderRadius: const BorderRadius.all(Radius.circular(10)),
                    ),
                    child: Text(release.changelog, style: context.textTheme.bodySmall),
                  ),
                ],
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.green.withAlpha(28),
                    borderRadius: const BorderRadius.all(Radius.circular(10)),
                  ),
                  child: Text(
                    isIOS
                        ? 'ดาวน์โหลดไฟล์ .ipa แล้วลงทับผ่าน SideStore / Sideloadly ข้อมูลและบัญชีที่ล็อกอินไว้ทุกบัญชีจะอยู่ครบ ไม่ต้องล็อกอินใหม่'
                        : 'ข้อมูลและบัญชีที่ล็อกอินไว้ทุกบัญชีจะอยู่ครบ ไม่ต้องล็อกอินใหม่',
                    style: context.textTheme.bodySmall?.copyWith(color: Colors.green.shade400),
                  ),
                ),
              ],
              if (_downloading || _statusText.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(_statusText, style: context.textTheme.bodySmall),
                if (_downloading) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: _progress > 0 ? _progress : null),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!_downloading && release != null)
          TextButton(
            onPressed: () => unawaited(launchUrl(Uri.parse(release.htmlUrl), mode: LaunchMode.externalApplication)),
            child: const Text('ดูบน GitHub'),
          ),
        TextButton(
          onPressed: _downloading ? null : () => Navigator.of(context).pop(),
          child: const Text('ปิด'),
        ),
        if (!_checking && !_downloading && release != null && hasUpdate && isIOS)
          FilledButton(
            onPressed: () => unawaited(
              launchUrl(
                Uri.parse(release.ipaDownloadUrl ?? release.htmlUrl),
                mode: LaunchMode.externalApplication,
              ),
            ),
            child: const Text('ดาวน์โหลด .ipa'),
          )
        else if (!_checking && !_downloading && release != null && release.apkDownloadUrl != null && hasUpdate && !isIOS)
          FilledButton(
            onPressed: _startDownloadAndInstall,
            child: const Text('ดาวน์โหลดและติดตั้ง'),
          )
        else if (!_checking && !_downloading)
          TextButton(
            onPressed: _checkNow,
            child: const Text('เช็กอีกครั้ง'),
          ),
      ],
    );
  }
}
