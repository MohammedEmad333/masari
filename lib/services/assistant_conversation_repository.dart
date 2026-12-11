import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';

import 'oracle_account_client.dart';

class AssistantMessage {
  const AssistantMessage({required this.id, required this.role, required this.content, required this.createdAt});
  final String id;
  final String role;
  final String content;
  final DateTime createdAt;
  Map<String, dynamic> toJson() => {'id': id, 'role': role, 'content': content, 'createdAt': createdAt.toUtc().toIso8601String()};
  factory AssistantMessage.fromJson(Map<String, dynamic> json) => AssistantMessage(
    id: json['id'] as String, role: json['role'] as String, content: json['content'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
  );
}

class AssistantConversation {
  const AssistantConversation({
    required this.id, required this.title, required this.createdAt, required this.updatedAt,
    required this.titleUpdatedAt, this.messages = const [], this.deletedAt,
    this.pendingCreate = false, this.pendingRename = false, this.pendingDelete = false,
    this.pendingMessageIds = const {},
  });
  final String id, title;
  final DateTime createdAt, updatedAt, titleUpdatedAt;
  final List<AssistantMessage> messages;
  final DateTime? deletedAt;
  final bool pendingCreate, pendingRename, pendingDelete;
  final Set<String> pendingMessageIds;
  bool get isDeleted => deletedAt != null || pendingDelete;

  AssistantConversation copyWith({
    String? title, DateTime? updatedAt, DateTime? titleUpdatedAt,
    List<AssistantMessage>? messages, DateTime? deletedAt,
    bool? pendingCreate, bool? pendingRename, bool? pendingDelete,
    Set<String>? pendingMessageIds,
  }) => AssistantConversation(
    id: id, title: title ?? this.title, createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    titleUpdatedAt: titleUpdatedAt ?? this.titleUpdatedAt,
    messages: messages ?? this.messages, deletedAt: deletedAt ?? this.deletedAt,
    pendingCreate: pendingCreate ?? this.pendingCreate,
    pendingRename: pendingRename ?? this.pendingRename,
    pendingDelete: pendingDelete ?? this.pendingDelete,
    pendingMessageIds: pendingMessageIds ?? this.pendingMessageIds,
  );

  Map<String, dynamic> toJson() => {
    'id': id, 'title': title, 'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'titleUpdatedAt': titleUpdatedAt.toUtc().toIso8601String(),
    'messages': messages.map((m) => m.toJson()).toList(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
    'pendingCreate': pendingCreate, 'pendingRename': pendingRename,
    'pendingDelete': pendingDelete, 'pendingMessageIds': pendingMessageIds.toList(),
  };

  factory AssistantConversation.fromJson(Map<String, dynamic> json) => AssistantConversation(
    id: json['id'] as String, title: json['title'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
    updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
    titleUpdatedAt: DateTime.parse(json['titleUpdatedAt'] as String).toUtc(),
    messages: (json['messages'] as List<dynamic>? ?? []).map((v) =>
      AssistantMessage.fromJson(Map<String, dynamic>.from(v as Map))).toList(),
    deletedAt: json['deletedAt'] == null ? null : DateTime.parse(json['deletedAt'] as String).toUtc(),
    pendingCreate: json['pendingCreate'] == true, pendingRename: json['pendingRename'] == true,
    pendingDelete: json['pendingDelete'] == true,
    pendingMessageIds: Set<String>.from(json['pendingMessageIds'] as List<dynamic>? ?? const []),
  );
}

class AssistantConversationLocalStore {
  AssistantConversationLocalStore({FlutterSecureStorage? secureStorage})
      : _secure = secureStorage ?? const FlutterSecureStorage();
  static final _aes = AesGcm.with256bits();
  final FlutterSecureStorage _secure;
  String? _accountId;
  File? _file;
  SecretKey? _key;

  Future<void> open(String accountId) async {
    if (!RegExp(r'^[0-9a-f-]{36}$', caseSensitive: false).hasMatch(accountId)) {
      throw const FormatException('Invalid account ID.');
    }
    if (_accountId == accountId && _file != null && _key != null) return;
    final dir = await getApplicationSupportDirectory();
    final root = Directory('\${dir.path}/assistant_conversations');
    await root.create(recursive: true);
    _accountId = accountId;
    _file = File('\${root.path}/\${accountId}.enc');
    final keyName = 'masari_ai_conversation_key_\${accountId}';
    var stored = await _secure.read(key: keyName);
    if (stored == null) {
      final bytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
      stored = base64Encode(bytes);
      await _secure.write(key: keyName, value: stored);
    }
    final bytes = base64Decode(stored);
    if (bytes.length != 32) throw const FormatException('Invalid local encryption key.');
    _key = SecretKey(bytes);
  }

  Future<Map<String, AssistantConversation>> readAll() async {
    final file = _file, key = _key, accountId = _accountId;
    if (file == null || key == null || accountId == null) throw StateError('Store is closed.');
    if (!await file.exists()) return {};
    final envelope = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    if (envelope['version'] != 1) throw const FormatException('Unsupported archive.');
    final box = SecretBox(base64Decode(envelope['ciphertext'] as String),
      nonce: base64Decode(envelope['nonce'] as String),
      mac: Mac(base64Decode(envelope['mac'] as String)));
    final plain = await _aes.decrypt(box, secretKey: key);
    final archive = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
    if (archive['accountId'] != accountId || archive['conversations'] is! List) {
      throw const FormatException('Account archive mismatch.');
    }
    return {
      for (final raw in archive['conversations'] as List<dynamic>)
        (raw as Map<String, dynamic>)['id'] as String: AssistantConversation.fromJson(raw),
    };
  }

  Future<void> writeAll(Map<String, AssistantConversation> items) async {
    final file = _file, key = _key, accountId = _accountId;
    if (file == null || key == null || accountId == null) throw StateError('Store is closed.');
    final nonce = List<int>.generate(12, (_) => Random.secure().nextInt(256));
    final box = await _aes.encrypt(utf8.encode(jsonEncode({
      'accountId': accountId, 'conversations': items.values.map((v) => v.toJson()).toList(),
    })), secretKey: key, nonce: nonce);
    final tmp = File('\${file.path}.tmp');
    await tmp.writeAsString(jsonEncode({
      'version': 1, 'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText), 'mac': base64Encode(box.mac.bytes),
    }), flush: true);
    await tmp.rename(file.path);
  }

  Future<void> close() async { _accountId = null; _file = null; _key = null; }
}

class AssistantConversationRepository {
  AssistantConversationRepository({OracleAccountClient? account, AssistantConversationLocalStore? local})
      : _account = account ?? OracleAccountClient(),
        _ownsAccount = account == null, _local = local ?? AssistantConversationLocalStore();
  final OracleAccountClient _account;
  final bool _ownsAccount;
  final AssistantConversationLocalStore _local;
  final Map<String, AssistantConversation> _items = {};
  String? _accountId;
  bool _syncing = false;

  List<AssistantConversation> get conversations => _items.values.where((v) => !v.isDeleted).toList()
    ..sort((a,b) => b.updatedAt.compareTo(a.updatedAt));

  String _uuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 15) | 64; b[8] = (b[8] & 63) | 128;
    final h = b.map((v) => v.toRadixString(16).padLeft(2,'0')).join();
    return '\${h.substring(0,8)}-\${h.substring(8,12)}-\${h.substring(12,16)}-\${h.substring(16,20)}-\${h.substring(20)}';
  }

  Future<void> openForSignedInAccount() async {
    final id = await _account.storedAccountId();
    if (id == null) throw OracleAccountSessionUnavailable();
    if (_accountId == id) return;
    _items.clear(); await _local.close(); _accountId = id;
    await _local.open(id); _items.addAll(await _local.readAll());
  }

  Future<void> _save() => _local.writeAll(_items);

  Future<AssistantConversation> create({required bool arabic}) async {
    if (_accountId == null) await openForSignedInAccount();
    final now = DateTime.now().toUtc();
    final item = AssistantConversation(id: _uuid(), title: arabic ? 'محادثة جديدة' : 'New conversation',
      createdAt: now, updatedAt: now, titleUpdatedAt: now, pendingCreate: true);
    _items[item.id] = item; await _save(); return item;
  }

  Future<AssistantMessage> addMessage(String id, String role, String content) async {
    final item = _items[id];
    if (item == null || item.isDeleted) throw StateError('Conversation unavailable.');
    final message = AssistantMessage(id: _uuid(), role: role, content: content, createdAt: DateTime.now().toUtc());
    _items[id] = item.copyWith(messages: [...item.messages, message], updatedAt: message.createdAt,
      pendingMessageIds: {...item.pendingMessageIds, message.id});
    await _save(); return message;
  }

  Future<void> rename(String id, String title) async {
    final item = _items[id]; if (item == null || item.isDeleted) return;
    final now = DateTime.now().toUtc();
    _items[id] = item.copyWith(title: title.trim(), updatedAt: now, titleUpdatedAt: now, pendingRename: true);
    await _save();
  }

  Future<void> delete(String id) async {
    final item = _items[id]; if (item == null) return;
    final now = DateTime.now().toUtc();
    _items[id] = item.copyWith(deletedAt: now, updatedAt: now, pendingDelete: true);
    await _save();
  }

  Future<void> synchronize() async {
    if (_syncing) return;
    if (_accountId == null) {
      try { await openForSignedInAccount(); } catch (_) { return; }
    }
    final session = await _account.ensureValidSession();
    if (session == null || session.accountId != _accountId) return;
    _syncing = true;
    try {
      for (final id in _items.keys.toList()) {
        var item = _items[id]!;
        if (item.pendingCreate) {
          final r = await _account.request('POST','/v1/assistant/conversations',
            data: {'id':id,'title':item.title,'createdAt':item.createdAt.toIso8601String()});
          if (r.statusCode != 201 && r.statusCode != 409) throw StateError('Create failed.');
          item = item.copyWith(pendingCreate: false); _items[id] = item; await _save();
        }
        if (item.pendingDelete) {
          final r = await _account.request('DELETE','/v1/assistant/conversations/$id');
          if (r.statusCode != 200) throw StateError('Delete failed.');
          _items[id] = item.copyWith(pendingDelete: false); await _save(); continue;
        }
        if (item.pendingRename) {
          final r = await _account.request('PATCH','/v1/assistant/conversations/$id',
            data: {'title':item.title,'titleUpdatedAt':item.titleUpdatedAt.toIso8601String()});
          if (r.statusCode != 200) throw StateError('Rename failed.');
          item = item.copyWith(pendingRename: false); _items[id] = item; await _save();
        }
        final pending = item.messages.where((m) => item.pendingMessageIds.contains(m.id)).toList();
        for (var i=0; i<pending.length; i+=50) {
          final batch = pending.skip(i).take(50).toList();
          final r = await _account.request('POST','/v1/assistant/conversations/$id/messages',
            data: {'messages':batch.map((m)=>m.toJson()).toList()});
          if (r.statusCode != 200) throw StateError('Message sync failed.');
          item = item.copyWith(pendingMessageIds:item.pendingMessageIds.difference(batch.map((m)=>m.id).toSet()));
          _items[id] = item; await _save();
        }
      }
      final r = await _account.request('GET','/v1/assistant/conversations');
      if (r.statusCode != 200) throw StateError('Restore failed.');
      final list = jsonDecode(r.body) as Map<String,dynamic>;
      for (final raw in list['items'] as List<dynamic>) {
        final meta = Map<String,dynamic>.from(raw as Map);
        final id = meta['id'] as String;
        final local = _items[id];
        final deleted = meta['deletedAt'] == null ? null : DateTime.parse(meta['deletedAt'] as String).toUtc();
        if (deleted != null) {
          if (local != null) {
            _items[id] = local.copyWith(
              deletedAt: deleted, pendingDelete: false, pendingCreate: false,
              pendingRename: false, pendingMessageIds: {},
            );
          } else {
            _items[id] = AssistantConversation(
              id: id, title: '',
              createdAt: DateTime.parse(meta['createdAt'] as String).toUtc(),
              updatedAt: DateTime.parse(meta['updatedAt'] as String).toUtc(),
              titleUpdatedAt: DateTime.parse(meta['titleUpdatedAt'] as String).toUtc(),
              deletedAt: deleted,
            );
          }
          continue;
        }
        final detailResponse = await _account.request('GET','/v1/assistant/conversations/$id');
        if (detailResponse.statusCode != 200) continue;
        final detail = jsonDecode(detailResponse.body) as Map<String,dynamic>;
        final remote = (detail['messages'] as List<dynamic>).map((v)=>AssistantMessage.fromJson(Map<String,dynamic>.from(v as Map))).toList();
        if (local == null) {
          _items[id] = AssistantConversation(id:id,title:detail['title'] as String,
            createdAt:DateTime.parse(detail['createdAt'] as String),updatedAt:DateTime.parse(detail['updatedAt'] as String),
            titleUpdatedAt:DateTime.parse(detail['titleUpdatedAt'] as String),messages:remote);
        } else {
          final merged = {for(final m in local.messages)m.id:m};
          for(final m in remote) { merged.putIfAbsent(m.id,()=>m); }
          final remoteTitleTime = DateTime.parse(detail['titleUpdatedAt'] as String).toUtc();
          final remoteUpdatedAt = DateTime.parse(detail['updatedAt'] as String).toUtc();
          final useRemoteTitle = !local.pendingRename && remoteTitleTime.isAfter(local.titleUpdatedAt);
          _items[id] = local.copyWith(
            title: useRemoteTitle ? detail['title'] as String : local.title,
            titleUpdatedAt: useRemoteTitle ? remoteTitleTime : local.titleUpdatedAt,
            updatedAt: remoteUpdatedAt.isAfter(local.updatedAt) ? remoteUpdatedAt : local.updatedAt,
            messages: merged.values.toList()..sort((a,b)=>a.createdAt.compareTo(b.createdAt)),
            pendingCreate: false,
            pendingRename: local.pendingRename,
          );
        }
      }
      await _save();
    } finally { _syncing = false; }
  }

  Future<void> dispose() async { await _local.close(); if (_ownsAccount) _account.dispose(); }
}
