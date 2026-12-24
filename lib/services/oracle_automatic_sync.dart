import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../app_controller.dart';
import 'local_course_library.dart';
import 'oracle_account_client.dart';
import 'unified_backup_codec.dart';
import 'unified_changes.dart';
import 'unified_workspace.dart';

enum CloudState {
  signedOut,
  waiting,
  syncing,
  synced,
  offline,
  invalid,
  failed,
  conflict,
}

class OracleAutomaticSync {
  OracleAutomaticSync(
    this.controller, {
    OracleAccountClient? account,
    LocalCourseLibrary? library,
  }) : _account = account ?? OracleAccountClient(),
       _library = library;
  final AppController controller;
  final OracleAccountClient _account;
  LocalCourseLibrary? _library;
  static const accountKey = UnifiedWorkspace.ownerKey;
  final status = ValueNotifier(CloudState.signedOut);
  DateTime? lastSuccess;
  static const workerPort = 'masari.unified.worker';
  ReceivePort? _port;
  bool enabled = false;
  bool _disposed = false;
  bool _switching = false;
  Timer? _timer;
  Timer? _debounce;
  StreamSubscription<void>? _changes;
  Future<void>? _running;
  Future<UnifiedWorkspace> _workspace() async => UnifiedWorkspace(
    await SharedPreferences.getInstance(),
    _library ??= await LocalCourseLibrary.open(),
  );

  Future<void> initialize() async {
    enabled = await _account.hasStoredSession();
    if (_disposed) return;
    _port = ReceivePort()
      ..listen((_) async {
        if (_disposed || _switching) return;
        await _running;
        if (_disposed || _switching) return;
        await controller.sync(silent: true);
        await _tick();
      });
    IsolateNameServer.registerPortWithName(_port!.sendPort, workerPort);
    if (enabled) {
      status.value = CloudState.waiting;
      final id = await _account.storedAccountId();
      if (id != null) {
        try {
          final state = await (await _workspace()).read('base_$id');
          lastSuccess = DateTime.tryParse(state?['time'] ?? '');
        } catch (_) {
          status.value = CloudState.failed;
        }
      }
    }
    if (_disposed) return;
    _changes = unifiedChanges.stream.listen((_) => checkForChanges());
    setForeground(true);
  }

  void setForeground(bool active) {
    _timer?.cancel();
    if (!active || _disposed) return;
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    unawaited(_tick());
  }

  Future<void> _tick() async {
    await sync();
    try {
      await _account.flushPendingLogouts();
    } catch (_) {
      // Retry on resume.
    }
  }

  Future<void> checkForChanges() async {
    if (_disposed || !enabled || _switching) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), () => sync());
  }

  Future<void> setEnabled(bool value) async {
    _switching = true;
    enabled = false;
    _debounce?.cancel();
    try {
      await _running;
      final w = await _workspace();
      final id = value
          ? await _account.storedAccountId()
          : UnifiedWorkspace.guest;
      if (id == null) throw OracleAccountSessionUnavailable();
      for (var i = 0; controller.updatingSources && i < 300; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (controller.updatingSources) {
        throw StateError('Calendar update in progress');
      }
      if (await w.switchTo(id)) await controller.initialize(restored: true);
      lastSuccess = null;
      enabled = value;
      status.value = value ? CloudState.waiting : CloudState.signedOut;
    } finally {
      _switching = false;
    }
    if (value) unawaited(sync());
  }

  Future<void> sync() async {
    if (!enabled ||
        _disposed ||
        _switching ||
        !controller.initialized ||
        controller.updatingSources) {
      return;
    }
    if (_running != null) {
      await _running;
      if (!_disposed && enabled) await checkForChanges();
      return;
    }
    _running = _run();
    try {
      await _running;
    } finally {
      _running = null;
    }
  }

  Future<void> _run() async {
    status.value = CloudState.syncing;
    try {
      final session = await _account.ensureValidSession();
      if (session == null) throw OracleAccountSessionUnavailable();
      final id =
          session.accountId ??
          (await _account.profile(boundSession: session))['accountId']
              as String;
      final w = await _workspace();
      if (_disposed || !enabled || !await _account.isCurrent(session)) return;
      if (w.owner != null && w.owner != id) {
        status.value = CloudState.failed;
        return;
      }
      if (await w.switchTo(id)) await controller.initialize(restored: true);
      Future<bool> bound() async =>
          !_disposed &&
          enabled &&
          !_switching &&
          w.owner == id &&
          await _account.isCurrent(session);
      final state = await w.read('base_$id');
      lastSuccess = DateTime.tryParse(state?['time'] ?? '');
      final base = state?['data'] as Snapshot?;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (!await bound()) return;
        final remote = await _account.downloadSnapshot(
          'unified',
          baseWriteId: state?['writeId'] as String?,
          boundSession: session,
        );
        if (!await bound()) return;
        // The server was restored from a copy older than this device's base.
        // Items missing there were never deleted, so the base cannot be used.
        final restored =
            state != null &&
            (remote.revision < (state['revision'] as int) ||
                remote.baseKnown == false);
        final local = await w.snapshot();
        Snapshot merged;
        if (restored) {
          // Keep everything from both sides. This device wins conflicts since
          // it has seen newer data than the restored copy.
          merged = UnifiedBackupCodec.merge(
            null,
            remote.data ?? UnifiedBackupCodec.empty(),
            local,
          );
        } else if (remote.revision == 0) {
          final old = await _account.downloadSnapshot(
            'personal',
            boundSession: session,
          );
          merged = UnifiedBackupCodec.merge(
            null,
            UnifiedBackupCodec.migratePersonal(old.data),
            local,
          );
        } else if (remote.data == null) {
          // Never republish an old account archive over a remote deletion.
          merged = base == null
              ? UnifiedBackupCodec.empty()
              : UnifiedBackupCodec.merge(
                  base,
                  local,
                  UnifiedBackupCodec.empty(),
                );
        } else {
          merged = UnifiedBackupCodec.merge(base, local, remote.data!);
        }
        if (!await bound()) return;
        var revision = remote.revision;
        var writeId = remote.writeId;
        if (!UnifiedBackupCodec.same(
              merged,
              remote.data ?? UnifiedBackupCodec.empty(),
            ) ||
            revision == 0) {
          final saved = await _account.uploadIfCurrent(
            'unified',
            merged,
            revision: revision,
            boundSession: session,
          );
          if (saved == null) continue;
          revision++;
          writeId = saved.writeId;
        }
        if (!await bound()) return;
        final latest = await w.snapshot();
        if (controller.updatingSources || !await bound()) return;
        final result = UnifiedBackupCodec.merge(local, latest, merged);
        if (!UnifiedBackupCodec.same(result, latest)) {
          await w.apply(id, result);
          await controller.initialize(restored: true);
        }
        if (!await bound()) return;
        final now = DateTime.now().toUtc();
        await w.write('base_$id', {
          'data': merged,
          'revision': revision,
          'writeId': writeId,
          'time': now.toIso8601String(),
        });
        lastSuccess = now;
        status.value = CloudState.synced;
        if (!UnifiedBackupCodec.same(merged, result)) await checkForChanges();
        return;
      }
      status.value = CloudState.conflict;
    } on OracleAccountSessionUnavailable {
      status.value = CloudState.signedOut;
    } on http.ClientException {
      status.value = CloudState.offline;
    } on SocketException {
      status.value = CloudState.offline;
    } on TimeoutException {
      status.value = CloudState.offline;
    } on FormatException {
      status.value = CloudState.invalid;
    } catch (_) {
      status.value = CloudState.failed;
    } finally {
      if (status.value == CloudState.syncing) status.value = CloudState.waiting;
    }
  }

  void dispose() {
    _disposed = true;
    if (_port != null) {
      IsolateNameServer.removePortNameMapping(workerPort);
      _port!.close();
    }
    _timer?.cancel();
    _debounce?.cancel();
    _changes?.cancel();
    _account.dispose();
  }
}
