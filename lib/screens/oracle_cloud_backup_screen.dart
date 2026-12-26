import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_controller.dart';
import '../services/oracle_automatic_sync.dart';
import 'oracle_account_screen.dart';

class OracleCloudBackupScreen extends StatelessWidget {
  const OracleCloudBackupScreen({
    super.key,
    required this.controller,
    required this.arabic,
    required this.autoSync,
  });
  final AppController controller;
  final bool arabic;
  final OracleAutomaticSync autoSync;

  String t(String en, String ar) => arabic ? ar : en;

  Future<void> _openAccount(BuildContext context) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => OracleAccountScreen(arabic: arabic, autoSync: autoSync),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(t('Cloud backup & sync', 'النسخ والمزامنة السحابية')),
    ),
    body: ValueListenableBuilder<CloudState>(
      valueListenable: autoSync.status,
      builder: (context, state, child) {
        final message = switch (state) {
          CloudState.signedOut => t(
            'Sign in with Google to sync.',
            'سجّل الدخول عبر Google للمزامنة.',
          ),
          CloudState.waiting => t('Waiting to sync', 'بانتظار المزامنة'),
          CloudState.syncing => t('Syncing…', 'جارٍ المزامنة…'),
          CloudState.synced => t(
            'Connected · Up to date',
            'متصل · البيانات محدّثة',
          ),
          CloudState.offline => t(
            'Offline. Will retry automatically.',
            'لا يوجد اتصال. سنعيد المحاولة تلقائياً.',
          ),
          CloudState.invalid => t(
            'Invalid or oversized backup. Check your data.',
            'النسخة غير صالحة أو كبيرة جداً. راجع بياناتك.',
          ),
          CloudState.failed => t(
            'Sync failed. Check your account and connection.',
            'تعذرت المزامنة. تحقّق من الحساب والاتصال.',
          ),
          CloudState.conflict => t(
            'Another device updated the backup. Retrying soon.',
            'حدّث جهاز آخر النسخة. سنحاول مجدداً قريباً.',
          ),
        };
        final last = autoSync.lastSuccess?.toLocal();
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(
                state == CloudState.signedOut
                    ? t('Local only', 'محلي فقط')
                    : t('Masari account', 'حساب مساري'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openAccount(context),
            ),
            const Divider(),
            ListTile(
              leading: Icon(
                state == CloudState.offline
                    ? Icons.cloud_off_outlined
                    : Icons.cloud_sync_outlined,
              ),
              title: Text(message),
              subtitle: Text(
                '${t("Last successful sync", "آخر مزامنة ناجحة")} · ${last == null ? "—" : DateFormat(arabic ? "d MMMM y، h:mm a" : "MMM d, y, h:mm a", arabic ? "ar" : "en").format(last)}',
              ),
            ),
            if (state == CloudState.syncing) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              t(
                'Calendar links, Moodle API credentials, events, tasks, reminders, settings and course metadata are encrypted on the server. Local files stay on this device.',
                'تُشفّر روابط التقويم وبيانات Moodle API والأحداث والمهام والتذكيرات والإعدادات وبيانات المساقات على الخادم. تبقى الملفات المحلية على هذا الجهاز.',
              ),
            ),
            const SizedBox(height: 24),
            if (state == CloudState.signedOut)
              FilledButton.icon(
                icon: const Icon(Icons.login_rounded),
                onPressed: () => _openAccount(context),
                label: Text(t('Sign in', 'تسجيل الدخول')),
              )
            else
              FilledButton.icon(
                icon: const Icon(Icons.sync),
                onPressed: state == CloudState.syncing ? null : autoSync.sync,
                label: Text(t('Sync now', 'مزامنة الآن')),
              ),
          ],
        );
      },
    ),
  );
}
