import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_service.dart';
import '../utils/constants.dart';

/// App Store numeric ID (App Store Connect → App Information → Apple ID),
/// not the bundle ID -- used to build the iOS store listing URL, which
/// (unlike Play Store) has no package-name-based lookup.
const _appleAppId = '6793882165';

/// Checks `/api/app/version` against the installed build and, if the
/// backend is ahead, shows a dismissible "update available" dialog once per
/// new version (a user who taps "Later" won't see the same version nagged
/// again, but will see it once more for the next release).
class AppUpdateReminder {
  static const _dismissedVersionKey = 'app_update_dismissed_version';

  static Future<void> checkAndShow(BuildContext context) async {
    try {
      final response = await ApiService().getAppVersionInfo();
      if (!response.isSuccess || response.data == null) return;

      final latestVersion = (response.data!['latest_version'] as String?)?.trim();
      if (latestVersion == null || latestVersion.isEmpty) return;

      final packageInfo = await PackageInfo.fromPlatform();
      if (_compareVersions(packageInfo.version, latestVersion) >= 0) {
        return; // already on the latest (or newer, e.g. a test build) version
      }

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_dismissedVersionKey) == latestVersion) {
        return; // user already said "later" for this exact version
      }

      final updateMessage = (response.data!['update_message'] as String?)?.trim();

      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => _UpdateDialog(
          latestVersion: latestVersion,
          message: updateMessage,
          onLater: () async {
            await prefs.setString(_dismissedVersionKey, latestVersion);
            if (dialogContext.mounted) Navigator.of(dialogContext).pop();
          },
        ),
      );
    } catch (_) {
      // Best-effort: never let a version-check failure affect app startup.
    }
  }

  /// Returns -1/0/1 comparing dotted version strings segment by segment
  /// (e.g. "1.2" < "1.10"), treating a missing trailing segment as 0.
  static int _compareVersions(String a, String b) {
    final partsA = a.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final partsB = b.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final length = partsA.length > partsB.length ? partsA.length : partsB.length;

    for (var i = 0; i < length; i++) {
      final valueA = i < partsA.length ? partsA[i] : 0;
      final valueB = i < partsB.length ? partsB[i] : 0;
      if (valueA != valueB) return valueA.compareTo(valueB);
    }
    return 0;
  }
}

class _UpdateDialog extends StatelessWidget {
  final String latestVersion;
  final String? message;
  final VoidCallback onLater;

  const _UpdateDialog({
    required this.latestVersion,
    required this.message,
    required this.onLater,
  });

  Future<void> _openStoreListing() async {
    if (Platform.isIOS) {
      final webUri = Uri.parse('https://apps.apple.com/app/id$_appleAppId');
      await launchUrl(webUri, mode: LaunchMode.externalApplication);
      return;
    }

    // A plain https Play Store link opens via the Play Store app automatically
    // when it's installed (Android App Links) and falls back to a browser
    // otherwise -- no market:// scheme (and no extra manifest <queries>) needed.
    final packageInfo = await PackageInfo.fromPlatform();
    final webUri = Uri.parse('https://play.google.com/store/apps/details?id=${packageInfo.packageName}');
    await launchUrl(webUri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AlertDialog(
      icon: Icon(Icons.system_update_rounded, color: AppColors.primary, size: 32),
      title: const Text('Toleo jipya linapatikana'),
      content: Text(
        (message?.isNotEmpty ?? false)
            ? '$message\n\nToleo: $latestVersion'
            : 'Kuna toleo jipya la app (v$latestVersion) lenye maboresho na marekebisho.',
        style: TextStyle(color: isDark ? Colors.grey[300] : Colors.grey[800]),
      ),
      actions: [
        TextButton(onPressed: onLater, child: const Text('Baadaye')),
        ElevatedButton(
          onPressed: () async {
            Navigator.of(context).pop();
            await _openStoreListing();
          },
          child: const Text('Sasisha sasa'),
        ),
      ],
    );
  }
}
