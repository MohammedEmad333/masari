import 'dart:async';

/// Repositories used outside AppController publish only a change signal.
final unifiedChanges = StreamController<void>.broadcast();

const unifiedOwnerKey = 'oracle_auto_sync_account_id_v1';
