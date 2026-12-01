import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/offline_provider.dart';
import '../providers/connectivity_provider.dart';
import '../utils/constants.dart';

/// Replaces the entire app (see MyApp's MaterialApp.builder in main.dart)
/// once something has sat unsynced past OfflineProvider.lockoutThreshold.
/// A device can only get back here by actually reaching the server -- the
/// only action on this screen is "sync now", and it disappears on its own
/// the instant OfflineProvider.isLockedOut goes false, since the Consumer
/// wrapping it rebuilds on every notifyListeners() this provider fires.
class OfflineLockoutScreen extends StatefulWidget {
  const OfflineLockoutScreen({super.key});

  @override
  State<OfflineLockoutScreen> createState() => _OfflineLockoutScreenState();
}

class _OfflineLockoutScreenState extends State<OfflineLockoutScreen> {
  bool _isSyncing = false;

  Future<void> _sync(OfflineProvider offline) async {
    setState(() => _isSyncing = true);
    await offline.triggerSync();
    if (mounted) setState(() => _isSyncing = false);
  }

  String _formatAge(Duration age) {
    if (age.inDays >= 1) {
      final hours = age.inHours % 24;
      return hours > 0 ? '${age.inDays}d ${hours}h' : '${age.inDays}d';
    }
    return '${age.inHours}h ${age.inMinutes % 60}m';
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<OfflineProvider, ConnectivityProvider>(
      builder: (context, offline, connectivity, _) {
        final age = offline.oldestPendingAge;
        final isOnline = connectivity.isOnline;

        return Scaffold(
          backgroundColor: AppColors.darkBackground,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.cloud_off, size: 56, color: AppColors.error),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Sync required to continue',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      age != null
                          ? 'Some data has been waiting ${_formatAge(age)} without reaching the server '
                              '(over the ${OfflineProvider.lockoutThreshold.inHours}h limit). '
                              'Connect to the internet to continue using the app.'
                          : 'Connect to the internet to sync your data and continue.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14, height: 1.4),
                    ),
                    const SizedBox(height: 24),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isOnline ? Icons.wifi : Icons.wifi_off,
                            size: 18,
                            color: isOnline ? AppColors.success : Colors.white70,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            isOnline ? 'Connected -- tap Sync Now' : 'No connection',
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                          ),
                          const SizedBox(width: 16),
                          const Icon(Icons.hourglass_empty, size: 18, color: Colors.orange),
                          const SizedBox(width: 6),
                          Text(
                            '${offline.pendingSyncCount} pending',
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                          ),
                          if (offline.failedSyncCount > 0) ...[
                            const SizedBox(width: 16),
                            const Icon(Icons.error_outline, size: 18, color: AppColors.error),
                            const SizedBox(width: 6),
                            Text(
                              '${offline.failedSyncCount} failed',
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _isSyncing ? null : () => _sync(offline),
                        icon: _isSyncing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.sync),
                        label: Text(_isSyncing ? 'Syncing...' : 'Sync Now'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                      ),
                    ),
                    if (offline.failedSyncCount > 0) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _isSyncing
                              ? null
                              : () async {
                                  setState(() => _isSyncing = true);
                                  await offline.retryFailedSync();
                                  if (mounted) setState(() => _isSyncing = false);
                                },
                          icon: const Icon(Icons.replay, color: Colors.white),
                          label: const Text('Retry Failed Items', style: TextStyle(color: Colors.white)),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.white54),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
