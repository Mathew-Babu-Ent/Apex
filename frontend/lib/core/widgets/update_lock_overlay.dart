import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/apex_store.dart';
import '../services/update_service.dart';
import '../theme/app_colors.dart';

/// Top warning banner displayed during the Days 0-3 grace period (or pending shift close).
class UpdateGraceBanner extends StatelessWidget {
  final UpdateService updateService;

  const UpdateGraceBanner({super.key, required this.updateService});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updateService,
      builder: (context, _) {
        final manifest = updateService.activeManifest;
        if (manifest == null || !updateService.shouldShowUpdateBanner) {
          return const SizedBox.shrink();
        }

        final isPendingAfterShift = updateService.hasPendingLockAfterShift;
        final remaining = updateService.remainingGraceDuration;
        final remainingLabel = remaining == null
            ? 'soon'
            : remaining.isNegative
                ? 'expired — finishes after this open shift'
                : remaining.inHours >= 24
                    ? '${remaining.inDays}d ${remaining.inHours % 24}h left'
                    : '${remaining.inHours}h ${remaining.inMinutes % 60}m left';

        final isCritical = manifest.severity == 'CRITICAL';
        final bgColor = isPendingAfterShift
            ? const Color(0xFF991B1B)
            : isCritical
                ? const Color(0xFF92400E)
                : AppColors.primaryAccent;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: bgColor,
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isCritical ? Icons.warning_amber_rounded : Icons.system_update_alt_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      isPendingAfterShift
                          ? 'CRITICAL update v${manifest.version} overdue — you can finish your open POS shift, then update before starting a new shift.'
                          : isCritical
                              ? 'CRITICAL security update v${manifest.version} required ($remainingLabel before lock).'
                              : 'Update v${manifest.version} is available (${manifest.releaseNotes ?? 'Improvements & fixes'}).',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (updateService.statusMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(
                        updateService.statusMessage!,
                        style: const TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black87,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    onPressed: updateService.isDownloading
                        ? null
                        : () async {
                            final res = await updateService.downloadVerifyAndInstall();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(res.message)),
                              );
                            }
                          },
                    icon: updateService.isDownloading
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded, size: 16),
                    label: Text(updateService.isDownloading ? 'Downloading...' : 'Update Now'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Full-screen natural-boundary lock shown after the 3-day critical update deadline expires
/// (at App Launch, Sign-In, or Opening a New Shift — NEVER during an active checkout).
class UpdateLockOverlay extends StatelessWidget {
  final UpdateService updateService;
  final ApexStore apexStore;

  const UpdateLockOverlay({
    super.key,
    required this.updateService,
    required this.apexStore,
  });

  @override
  Widget build(BuildContext context) {
    final manifest = updateService.activeManifest;
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Card(
            color: const Color(0xFF1E293B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.security_update_warning_rounded,
                            color: Color(0xFFFCA5A5), size: 28),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Critical Security Update Required',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Installed v${updateService.apiClient.appVersion} -> Required v${manifest?.version ?? 'Latest'}',
                              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'The 3-day mandatory update window has expired. To protect your financial ledger and tax data, new sessions and shifts are paused until the verified update is installed.',
                    style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 13, height: 1.5),
                  ),
                  if (manifest?.releaseNotes != null && manifest!.releaseNotes!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        manifest.releaseNotes!,
                        style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 12),
                      ),
                    ),
                  ],
                  if (updateService.statusMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      updateService.statusMessage!,
                      style: const TextStyle(color: Color(0xFFFDE047), fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4F46E5),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: updateService.isDownloading
                          ? null
                          : () async {
                              final res = await updateService.downloadVerifyAndInstall();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context)
                                    .showSnackBar(SnackBar(content: Text(res.message)));
                              }
                            },
                      icon: updateService.isDownloading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Icon(Icons.verified_user_rounded, size: 18),
                      label: Text(
                        updateService.isDownloading
                            ? 'Downloading & Verifying SHA-256...'
                            : 'Download, Verify & Install Update',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final savedPath = await apexStore.exportOfflineBackupFile();
                          await Clipboard.setData(
                            ClipboardData(text: apexStore.buildOfflineBackupJson()),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Offline JSON ledger backup copied & saved to $savedPath'),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.download_for_offline_outlined, size: 16),
                        label: const Text('Export Offline JSON Backup'),
                      ),
                      TextButton.icon(
                        onPressed: updateService.isChecking ? null : () => updateService.checkForUpdates(),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Re-check Status'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
