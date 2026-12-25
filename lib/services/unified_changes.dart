import 'dart:async';

/// Repositories publish a change signal when snapshot data changes; payloads
/// are never placed on this stream.
final unifiedChanges = StreamController<void>.broadcast();

const unifiedOwnerKey = 'oracle_auto_sync_account_id_v1';
