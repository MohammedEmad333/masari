import 'package:flutter/material.dart';

import '../services/oracle_account_client.dart';
import '../services/oracle_account_session_store.dart';
import '../services/oracle_automatic_sync.dart';

/// Account authority is Oracle/PostgreSQL, not Firebase.
class OracleAccountScreen extends StatefulWidget {
  const OracleAccountScreen({
    super.key,
    required this.arabic,
    required this.autoSync,
    this.account,
  });

  final bool arabic;
  final OracleAutomaticSync autoSync;
  final OracleAccountClient? account;

  @override
  State<OracleAccountScreen> createState() => _OracleAccountScreenState();
}

class _OracleAccountScreenState extends State<OracleAccountScreen> {
  late final OracleAccountClient _account =
      widget.account ?? OracleAccountClient();
  bool _busy = true;
  bool _signedIn = false;
  String? _name;
  GoogleProfile? _google;
  String? _status;

  String t(String en, String ar) => widget.arabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final connected = await _account.hasStoredSession();
      final google = connected ? await _account.storedGoogleProfile() : null;
      if (!mounted) return;
      setState(() {
        _signedIn = connected;
        _google = google;
      });
      if (connected) {
        final profile = await _account.profile();
        if (!mounted) return;
        setState(() {
          _signedIn = true;
          _name = profile['displayName'] as String?;
        });
      }
    } on OracleAccountSessionUnavailable {
      if (mounted) setState(() => _signedIn = false);
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = t(
            'Account details are unavailable. Check your connection.',
            'تفاصيل الحساب غير متاحة. تحقّق من الاتصال.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await _account.signIn();
      try {
        await widget.autoSync.setEnabled(true);
      } catch (_) {
        await _account.signOut();
        rethrow;
      }
      final google = await _account.storedGoogleProfile();
      if (mounted) {
        setState(() {
          _signedIn = true;
          _google = google;
        });
      }
      try {
        final profile = await _account.profile();
        if (mounted) setState(() => _name = profile['displayName'] as String?);
      } catch (_) {
        // Sign-in already succeeded; the Google name is shown instead.
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = t(
            'Oracle sign-in failed. Check Google sign-in and connection.',
            'تعذّر تسجيل الدخول إلى Oracle. تحقق من حساب Google والاتصال.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await widget.autoSync.setEnabled(false);
      await _account.signOut();
      if (mounted) {
        setState(() {
          _signedIn = false;
          _name = null;
          _google = null;
          _status = t('Signed out.', 'تم تسجيل الخروج.');
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = t(
            'Could not finish signing out. Retry.',
            'تعذر إكمال تسجيل الخروج. حاول مجددًا.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Delete Masari account?', 'حذف حساب مساري؟')),
        content: Text(
          t(
            'Your Oracle account and cloud backups will be deleted. Tasks and calendars stored only on this device will remain. This cannot be undone.',
            'سيُحذف حساب Oracle والنسخ السحابية. المهام والتقاويم المخزنة على هذا الجهاز ستبقى. لا يمكن التراجع عن الحذف.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Delete account', 'حذف الحساب')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _account.deleteAccount();
      await widget.autoSync.setEnabled(false);
      if (mounted) {
        setState(() {
          _signedIn = false;
          _name = null;
          _google = null;
          _status = t('Oracle account deleted.', 'تم حذف حساب Oracle.');
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = t(
            'Account deletion failed. No local data was removed.',
            'تعذّر حذف الحساب. لم يتم حذف أي بيانات محلية.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    if (widget.account == null) _account.dispose();
    super.dispose();
  }

  Widget _avatar(ColorScheme colors) {
    final label = _name ?? _google?.name ?? _google?.email;
    final photo = _signedIn ? _google?.photoUrl : null;
    final fallback = ColoredBox(
      color: colors.primaryContainer,
      child: Center(
        child: _signedIn && label != null
            ? Text(
                label.characters.first.toUpperCase(),
                style: TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.w600,
                  color: colors.onPrimaryContainer,
                ),
              )
            : Icon(
                Icons.person_rounded,
                size: 52,
                color: colors.onPrimaryContainer,
              ),
      ),
    );
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: 96,
          child: photo == null
              ? fallback
              : Image.network(
                  photo,
                  fit: BoxFit.cover,
                  frameBuilder: (_, child, frame, _) =>
                      frame == null ? fallback : child,
                  errorBuilder: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final email = _google?.email;
    return Scaffold(
      appBar: AppBar(title: Text(t('Masari account', 'حساب مساري'))),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Center(child: _avatar(colors)),
          const SizedBox(height: 16),
          Text(
            _signedIn
                ? (_name ??
                      _google?.name ??
                      t('Signed in to Masari', 'تم تسجيل الدخول إلى مساري'))
                : t('Sign in to Masari', 'تسجيل الدخول إلى مساري'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge,
          ),
          if (_signedIn && email != null) ...[
            const SizedBox(height: 4),
            Text(
              email,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (_signedIn && !_busy && _google == null) ...[
            const SizedBox(height: 4),
            Text(
              t(
                'To show your name, email and photo, sign out and sign in again.',
                'لعرض اسمك وبريدك وصورتك، سجّل الخروج ثم سجّل الدخول مجددًا.',
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.cloud_sync_outlined, color: colors.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      t(
                        'Signing in automatically syncs study data, private calendar links and Moodle API credentials. Masari encrypts them on the server. Files stay local.',
                        'يبدأ تسجيل الدخول مزامنة بيانات الدراسة وروابط التقويم الخاصة وبيانات Moodle API تلقائياً. يشفّرها مساري على الخادم وتبقى الملفات محلية.',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_status != null) ...[
            const SizedBox(height: 16),
            Text(_status!, textAlign: TextAlign.center),
          ],
          const SizedBox(height: 24),
          if (_busy)
            const Center(child: CircularProgressIndicator())
          else if (!_signedIn)
            FilledButton.icon(
              onPressed: _signIn,
              icon: const Icon(Icons.login),
              label: Text(
                t('Continue with Google', 'المتابعة باستخدام Google'),
              ),
            )
          else ...[
            OutlinedButton.icon(
              onPressed: _signOut,
              icon: const Icon(Icons.logout_rounded),
              label: Text(t('Sign out', 'تسجيل الخروج')),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _deleteAccount,
              style: TextButton.styleFrom(foregroundColor: colors.error),
              child: Text(t('Delete Masari account', 'حذف حساب مساري')),
            ),
          ],
        ],
      ),
    );
  }
}
