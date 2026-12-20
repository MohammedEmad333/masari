import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'oracle_account_client.dart';
import 'oracle_account_session_store.dart';

abstract interface class AssistantConversationKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class FlutterAssistantConversationKeyStore
    implements AssistantConversationKeyStore {
  FlutterAssistantConversationKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

class AssistantMessage {
  const AssistantMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.createdAt,
  });

  final String id;
  final String role;
  final String content;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'role': role,
    'content': content,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory AssistantMessage.fromJson(Map<String, dynamic> json) =>
      AssistantMessage(
        id: json['id'] as String,
        role: json['role'] as String,
        content: json['content'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
      );
}

class AssistantConversation {
  const AssistantConversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.titleUpdatedAt,
    this.messages = const [],
    this.deletedAt,
    this.pendingCreate = false,
    this.pendingRename = false,
    this.pendingDelete = false,
    this.pendingMessageIds = const {},
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime titleUpdatedAt;
  final List<AssistantMessage> messages;
  final DateTime? deletedAt;
  final bool pendingCreate;
  final bool pendingRename;
  final bool pendingDelete;
  final Set<String> pendingMessageIds;

  bool get isDeleted => deletedAt != null || pendingDelete;

  AssistantConversation copyWith({
    String? title,
    DateTime? updatedAt,
    DateTime? titleUpdatedAt,
    List<AssistantMessage>? messages,
    DateTime? deletedAt,
    bool? pendingCreate,
    bool? pendingRename,
    bool? pendingDelete,
    Set<String>? pendingMessageIds,
  }) => AssistantConversation(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    titleUpdatedAt: titleUpdatedAt ?? this.titleUpdatedAt,
    messages: messages ?? this.messages,
    deletedAt: deletedAt ?? this.deletedAt,
    pendingCreate: pendingCreate ?? this.pendingCreate,
    pendingRename: pendingRename ?? this.pendingRename,
    pendingDelete: pendingDelete ?? this.pendingDelete,
    pendingMessageIds: pendingMessageIds ?? this.pendingMessageIds,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'titleUpdatedAt': titleUpdatedAt.toUtc().toIso8601String(),
    'messages': messages.map((message) => message.toJson()).toList(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
    'pendingCreate': pendingCreate,
    'pendingRename': pendingRename,
    'pendingDelete': pendingDelete,
    'pendingMessageIds': pendingMessageIds.toList(),
  };

  factory AssistantConversation.fromJson(
    Map<String, dynamic> json,
  ) => AssistantConversation(
    id: json['id'] as String,
    title: json['title'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
    updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
    titleUpdatedAt: DateTime.parse(json['titleUpdatedAt'] as String).toUtc(),
    messages: (json['messages'] as List<dynamic>? ?? [])
        .map(
          (value) => AssistantMessage.fromJson(
            Map<String, dynamic>.from(value as Map),
          ),
        )
        .toList(),
    deletedAt: json['deletedAt'] == null
        ? null
        : DateTime.parse(json['deletedAt'] as String).toUtc(),
    pendingCreate: json['pendingCreate'] == true,
    pendingRename: json['pendingRename'] == true,
    pendingDelete: json['pendingDelete'] == true,
    pendingMessageIds: Set<String>.from(
      json['pendingMessageIds'] as List<dynamic>? ?? const [],
    ),
  );
}

class AssistantConversationLocalStore {
  AssistantConversationLocalStore({
    AssistantConversationKeyStore? keyStore,
    Directory? rootDirectory,
  }) : _keys = keyStore ?? FlutterAssistantConversationKeyStore(),
       _rootDirectory = rootDirectory;

  static final _aes = AesGcm.with256bits();
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  final AssistantConversationKeyStore _keys;
  final Directory? _rootDirectory;
  String? _accountId;
  File? _file;
  SecretKey? _key;

  bool get isOpen => _accountId != null && _file != null && _key != null;

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }

  List<int> _aad(String accountId) =>
      utf8.encode('masari-ai-conversations:v1:$accountId');

  Future<void> open(String accountId) async {
    if (!_uuid.hasMatch(accountId)) {
      throw const FormatException('Invalid account ID.');
    }
    if (_accountId == accountId && isOpen) return;

    await close();
    final baseDirectory =
        _rootDirectory ?? await getApplicationSupportDirectory();
    final directory = Directory(
      '${baseDirectory.path}/assistant_conversations',
    );
    await directory.create(recursive: true);

    final file = File('${directory.path}/$accountId.enc');
    final keyName = 'masari_ai_conversation_key_$accountId';
    final stored = await _keys.read(keyName);
    List<int>? keyBytes;
    if (stored != null) {
      try {
        final decoded = base64Decode(stored);
        if (decoded.length == 32) keyBytes = decoded;
      } on FormatException {
        // A malformed Secure Storage value is treated as a missing device key.
      }
    }
    if (keyBytes == null) {
      await _preserveUnreadableFile(file);
      keyBytes = _randomBytes(32);
      await _keys.write(keyName, base64Encode(keyBytes));
    }

    _accountId = accountId;
    _file = file;
    _key = SecretKey(keyBytes);
  }

  Future<void> _preserveUnreadableFile(File file) async {
    if (!await file.exists()) return;
    final preserved = File(
      '${file.path}.unreadable-${DateTime.now().toUtc().microsecondsSinceEpoch}',
    );
    await file.rename(preserved.path);
  }

  Future<Map<String, AssistantConversation>> readAll() async {
    final file = _file;
    final key = _key;
    final accountId = _accountId;
    if (file == null || key == null || accountId == null) {
      throw StateError('Store is closed.');
    }
    if (!await file.exists()) return {};

    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) {
      throw const FormatException('Invalid conversation archive.');
    }
    final envelope = Map<String, dynamic>.from(decoded);
    if (envelope['version'] != 1 ||
        envelope['accountId'] != accountId ||
        envelope['nonce'] is! String ||
        envelope['ciphertext'] is! String ||
        envelope['mac'] is! String) {
      throw const FormatException('Invalid conversation archive.');
    }

    final nonce = base64Decode(envelope['nonce'] as String);
    final ciphertext = base64Decode(envelope['ciphertext'] as String);
    final mac = base64Decode(envelope['mac'] as String);
    if (nonce.length != 12 || mac.length != 16) {
      throw const FormatException('Invalid conversation archive.');
    }

    final box = SecretBox(ciphertext, nonce: nonce, mac: Mac(mac));
    final plain = await _aes.decrypt(box, secretKey: key, aad: _aad(accountId));
    final archive = jsonDecode(utf8.decode(plain));
    if (archive is! Map ||
        archive['accountId'] != accountId ||
        archive['conversations'] is! List) {
      throw const FormatException('Account archive mismatch.');
    }

    final result = <String, AssistantConversation>{};
    for (final raw in archive['conversations'] as List<dynamic>) {
      if (raw is! Map) {
        throw const FormatException('Invalid conversation record.');
      }
      final conversation = AssistantConversation.fromJson(
        Map<String, dynamic>.from(raw),
      );
      if (!_uuid.hasMatch(conversation.id) ||
          result.containsKey(conversation.id)) {
        throw const FormatException('Invalid conversation identifier.');
      }
      result[conversation.id] = conversation;
    }
    return result;
  }

  Future<void> quarantineUnreadableArchive() async {
    final file = _file;
    if (file != null) await _preserveUnreadableFile(file);
  }

  Future<void> writeAll(
    Map<String, AssistantConversation> conversations,
  ) async {
    final file = _file;
    final key = _key;
    final accountId = _accountId;
    if (file == null || key == null || accountId == null) {
      throw StateError('Store is closed.');
    }

    final archive = jsonEncode({
      'accountId': accountId,
      'conversations': conversations.values
          .map((conversation) => conversation.toJson())
          .toList(),
    });
    final box = await _aes.encrypt(
      utf8.encode(archive),
      secretKey: key,
      nonce: _randomBytes(12),
      aad: _aad(accountId),
    );
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'version': 1,
        'accountId': accountId,
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      }),
      flush: true,
    );
    await temporary.rename(file.path);
  }

  Future<void> close() async {
    _accountId = null;
    _file = null;
    _key = null;
  }
}

class AssistantConversationRepository {
  AssistantConversationRepository({
    OracleAccountClient? account,
    AssistantConversationLocalStore? local,
  }) : _account = account ?? OracleAccountClient(),
       _ownsAccount = account == null,
       _local = local ?? AssistantConversationLocalStore();

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  final OracleAccountClient _account;
  final bool _ownsAccount;
  final AssistantConversationLocalStore _local;
  final Map<String, AssistantConversation> _items = {};

  String? _accountId;
  Future<void>? _syncFuture;
  Future<void> _operations = Future<void>.value();

  String? get accountId => _accountId;

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _operations.then((_) => operation());
    _operations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  List<AssistantConversation> get conversations =>
      _items.values.where((item) => !item.isDeleted).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  bool get isSyncing => _syncFuture != null;

  String _newUuid() {
    final bytes = AssistantConversationLocalStore._randomBytes(16);
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  Future<void> openForSignedInAccount() => _enqueue(_openForSignedInAccount);

  Future<void> _openForSignedInAccount() async {
    final id = await _account.storedAccountId();
    if (id == null || !_uuid.hasMatch(id)) {
      _items.clear();
      _accountId = null;
      await _local.close();
      throw OracleAccountSessionUnavailable();
    }
    if (_accountId == id && _local.isOpen) return;

    await _local.close();
    _items.clear();
    _accountId = null;
    await _local.open(id);
    try {
      _items.addAll(await _local.readAll());
    } on Object {
      // Keep an unreadable archive for recovery. A successful cloud restore
      // can then establish a fresh encrypted local cache without destroying it.
      await _local.quarantineUnreadableArchive();
      _items.clear();
    }
    _accountId = id;
    await _save();
  }

  Future<void> _save() =>
      _local.writeAll(Map<String, AssistantConversation>.from(_items));

  Future<AssistantConversation> create({required bool arabic}) =>
      _enqueue(() => _create(arabic: arabic));

  Future<AssistantConversation> _create({required bool arabic}) async {
    await _openForSignedInAccount();
    final now = _accountTimestamp(DateTime.now());
    final item = AssistantConversation(
      id: _newUuid(),
      title: arabic ? 'محادثة جديدة' : 'New conversation',
      createdAt: now,
      updatedAt: now,
      titleUpdatedAt: now,
      pendingCreate: true,
    );
    _items[item.id] = item;
    await _save();
    return item;
  }

  Future<AssistantMessage> addMessage(String id, String role, String content) =>
      _enqueue(() => _addMessage(id, role, content));

  Future<AssistantMessage> _addMessage(
    String id,
    String role,
    String content,
  ) async {
    await _openForSignedInAccount();
    final item = _items[id];
    final value = content.trim();
    if (item == null ||
        item.isDeleted ||
        !{'user', 'assistant'}.contains(role) ||
        value.isEmpty ||
        value.runes.length > 4000) {
      throw StateError('Conversation message is invalid or unavailable.');
    }

    final message = AssistantMessage(
      id: _newUuid(),
      role: role,
      content: value,
      createdAt: DateTime.now().toUtc(),
    );
    _items[id] = item.copyWith(
      messages: [...item.messages, message],
      updatedAt: message.createdAt,
      pendingMessageIds: {...item.pendingMessageIds, message.id},
    );
    await _save();
    return message;
  }

  Future<void> rename(String id, String title) =>
      _enqueue(() => _rename(id, title));

  Future<void> _rename(String id, String title) async {
    await _openForSignedInAccount();
    final item = _items[id];
    final value = title.trim();
    if (item == null || item.isDeleted || value.isEmpty || value.length > 80) {
      return;
    }
    final now = DateTime.now().toUtc();
    _items[id] = item.copyWith(
      title: value,
      updatedAt: now,
      titleUpdatedAt: now,
      pendingRename: true,
    );
    await _save();
  }

  Future<void> delete(String id) => _enqueue(() => _delete(id));

  Future<void> _delete(String id) async {
    await _openForSignedInAccount();
    final item = _items[id];
    if (item == null || item.isDeleted) return;
    final now = DateTime.now().toUtc();
    _items[id] = item.copyWith(
      title: '',
      updatedAt: now,
      titleUpdatedAt: now,
      messages: const [],
      deletedAt: now,
      pendingDelete: true,
      pendingMessageIds: const {},
    );
    await _save();
  }

  static DateTime _date(Object? value) {
    if (value is! String) {
      throw const FormatException('Invalid conversation timestamp.');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null) {
      throw const FormatException('Invalid conversation timestamp.');
    }
    return parsed.toUtc();
  }

  // Accounts serializes its JavaScript Date values at millisecond precision.
  static DateTime _accountTimestamp(DateTime value) =>
      DateTime.fromMillisecondsSinceEpoch(
        value.millisecondsSinceEpoch,
        isUtc: true,
      );

  static bool _matchesCreationTime(Object? responseTime, DateTime localTime) {
    final remoteTime = _date(responseTime);
    // Older encrypted archives can hold microseconds. Accept the exact instant
    // or the one canonical server value, never a neighboring millisecond.
    return remoteTime.isAtSameMomentAs(localTime) ||
        remoteTime.isAtSameMomentAs(_accountTimestamp(localTime));
  }

  AssistantConversation _tombstone(
    Map<String, dynamic> remote,
    AssistantConversation? local,
  ) {
    final deletedAt = _date(remote['deletedAt']);
    final createdAt = remote['createdAt'] == null
        ? local?.createdAt ?? deletedAt
        : _date(remote['createdAt']);
    final updatedAt = remote['updatedAt'] == null
        ? deletedAt
        : _date(remote['updatedAt']);
    final titleUpdatedAt = remote['titleUpdatedAt'] == null
        ? deletedAt
        : _date(remote['titleUpdatedAt']);

    if (local != null) {
      return local.copyWith(
        title: '',
        updatedAt: updatedAt,
        titleUpdatedAt: titleUpdatedAt,
        messages: const [],
        deletedAt: deletedAt,
        pendingCreate: false,
        pendingRename: false,
        pendingDelete: false,
        pendingMessageIds: const {},
      );
    }
    return AssistantConversation(
      id: remote['id'] as String,
      title: '',
      createdAt: createdAt,
      updatedAt: updatedAt,
      titleUpdatedAt: titleUpdatedAt,
      deletedAt: deletedAt,
    );
  }

  Future<List<Map<String, dynamic>>> _fetchAllRemoteSummaries(
    OracleAccountSession session,
  ) async {
    final summaries = <Map<String, dynamic>>[];
    final seenCursors = <String>{};
    String? cursor;

    do {
      final suffix = cursor == null
          ? ''
          : '?after=${Uri.encodeQueryComponent(cursor)}';
      final response = await _account.request(
        'GET',
        '/v1/assistant/conversations$suffix',
        boundSession: session,
      );
      if (response.statusCode != 200) {
        throw StateError('Conversation list restore failed.');
      }
      final body = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      final items = body['items'];
      if (items is! List) {
        throw const FormatException('Invalid conversation list response.');
      }
      for (final raw in items) {
        summaries.add(Map<String, dynamic>.from(raw as Map));
      }

      final next = body['nextCursor'];
      if (next != null && (next is! String || !seenCursors.add(next))) {
        throw const FormatException('Invalid conversation list cursor.');
      }
      cursor = next as String?;
    } while (cursor != null);

    return summaries;
  }

  Future<Map<String, dynamic>?> _fetchFullConversation(
    String id,
    OracleAccountSession session,
  ) async {
    final messages = <AssistantMessage>[];
    final seenCursors = <String>{};
    String? cursor;
    Map<String, dynamic>? firstPage;

    do {
      final suffix = cursor == null
          ? ''
          : '?cursor=${Uri.encodeQueryComponent(cursor)}';
      final response = await _account.request(
        'GET',
        '/v1/assistant/conversations/$id$suffix',
        boundSession: session,
      );
      if (response.statusCode == 404) return null;
      if (response.statusCode != 200) {
        throw StateError('Conversation restore failed.');
      }
      final page = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      firstPage ??= page;
      if (page['deletedAt'] != null) {
        return {...page, 'messages': <Map<String, dynamic>>[]};
      }
      final rawMessages = page['messages'];
      if (rawMessages is! List) {
        throw const FormatException('Invalid conversation message page.');
      }
      for (final raw in rawMessages) {
        messages.add(
          AssistantMessage.fromJson(Map<String, dynamic>.from(raw as Map)),
        );
      }

      final next = page['nextCursor'];
      if (next != null && (next is! String || !seenCursors.add(next))) {
        throw const FormatException('Invalid conversation message cursor.');
      }
      cursor = next as String?;
    } while (cursor != null);

    return {...firstPage, 'messages': messages.map((m) => m.toJson()).toList()};
  }

  Future<void> synchronize() {
    final active = _syncFuture;
    if (active != null) return active;

    // Set the single-flight future before _synchronize reaches its first await.
    final operation = _enqueue(_synchronize);
    _syncFuture = operation;
    return operation.whenComplete(() {
      if (identical(_syncFuture, operation)) _syncFuture = null;
    });
  }

  Future<void> _synchronize() async {
    try {
      await _openForSignedInAccount();
    } on OracleAccountSessionUnavailable {
      return;
    }

    final accountId = _accountId;
    final session = await _account.ensureValidSession();
    if (session == null || session.accountId != accountId) return;

    // Pull tombstones first. A remote deletion must win over stale offline
    // message, rename, or create operations from another device.
    final initialSummaries = await _fetchAllRemoteSummaries(session);
    final remoteById = {
      for (final summary in initialSummaries) summary['id'] as String: summary,
    };
    for (final summary in initialSummaries) {
      if (summary['deletedAt'] == null) continue;
      final id = summary['id'] as String;
      _items[id] = _tombstone(summary, _items[id]);
    }
    await _save();

    for (final id in _items.keys.toList()) {
      var item = _items[id]!;
      final remote = remoteById[id];

      if (remote?['deletedAt'] != null) continue;

      if (item.pendingDelete) {
        final response = await _account.request(
          'DELETE',
          '/v1/assistant/conversations/$id',
          boundSession: session,
        );
        if (response.statusCode != 200) {
          throw StateError('Conversation deletion sync failed.');
        }
        final deletedAt = DateTime.now().toUtc();
        _items[id] = item.copyWith(
          title: '',
          updatedAt: deletedAt,
          titleUpdatedAt: deletedAt,
          messages: const [],
          deletedAt: deletedAt,
          pendingCreate: false,
          pendingRename: false,
          pendingDelete: false,
          pendingMessageIds: const {},
        );
        await _save();
        continue;
      }

      if (!item.pendingCreate && remote == null) {
        // Never recreate a previously synchronized conversation merely
        // because a stale local archive no longer finds it on the server.
        continue;
      }

      if (item.pendingCreate) {
        if (remote != null) {
          if (!_matchesCreationTime(remote['createdAt'], item.createdAt)) {
            throw StateError(
              'Conversation create conflict could not be verified.',
            );
          }
          item = item.copyWith(pendingCreate: false);
        } else {
          final response = await _account.request(
            'POST',
            '/v1/assistant/conversations',
            boundSession: session,
            data: {
              'id': id,
              'title': item.title,
              'createdAt': item.createdAt.toIso8601String(),
            },
          );
          if (response.statusCode == 201) {
            final created = Map<String, dynamic>.from(
              jsonDecode(response.body) as Map,
            );
            if (created['id'] != id ||
                !_matchesCreationTime(created['createdAt'], item.createdAt)) {
              throw StateError('Conversation create response did not match.');
            }
            remoteById[id] = created;
            item = item.copyWith(pendingCreate: false);
          } else if (response.statusCode == 409) {
            // A 409 is not success by itself. Verify that the authenticated
            // account already owns the same conversation and it is not deleted.
            final existing = await _fetchFullConversation(id, session);
            if (existing != null &&
                existing['id'] == id &&
                existing['deletedAt'] != null) {
              _items[id] = _tombstone(existing, item);
              await _save();
              continue;
            }
            if (existing == null ||
                existing['id'] != id ||
                !_matchesCreationTime(existing['createdAt'], item.createdAt)) {
              throw StateError(
                'Conversation create conflict could not be verified.',
              );
            }
            remoteById[id] = existing;
            item = item.copyWith(pendingCreate: false);
          } else {
            throw StateError('Conversation create failed.');
          }
        }
        _items[id] = item;
        await _save();
      }

      if (item.pendingRename) {
        final response = await _account.request(
          'PATCH',
          '/v1/assistant/conversations/$id',
          boundSession: session,
          data: {
            'title': item.title,
            'titleUpdatedAt': item.titleUpdatedAt.toIso8601String(),
          },
        );
        if (response.statusCode == 410) {
          final deletedAt = DateTime.now().toUtc();
          _items[id] = item.copyWith(
            title: '',
            updatedAt: deletedAt,
            messages: const [],
            deletedAt: deletedAt,
            pendingCreate: false,
            pendingRename: false,
            pendingDelete: false,
            pendingMessageIds: const {},
          );
          await _save();
          continue;
        }
        if (response.statusCode != 200) {
          throw StateError('Conversation rename sync failed.');
        }
        final renamed = Map<String, dynamic>.from(
          jsonDecode(response.body) as Map,
        );
        item = item.copyWith(
          title: renamed['title'] as String,
          updatedAt: _date(renamed['updatedAt']),
          titleUpdatedAt: _date(renamed['titleUpdatedAt']),
          pendingRename: false,
        );
        _items[id] = item;
        await _save();
      }

      final pendingMessages = item.messages
          .where((message) => item.pendingMessageIds.contains(message.id))
          .toList();
      // Four maximum-size messages stay below the API request-body limit.
      for (var offset = 0; offset < pendingMessages.length; offset += 4) {
        final batch = pendingMessages.skip(offset).take(4).toList();
        final response = await _account.request(
          'POST',
          '/v1/assistant/conversations/$id/messages',
          boundSession: session,
          data: {'messages': batch.map((message) => message.toJson()).toList()},
        );
        if (response.statusCode == 410) {
          final deletedAt = DateTime.now().toUtc();
          _items[id] = item.copyWith(
            title: '',
            updatedAt: deletedAt,
            messages: const [],
            deletedAt: deletedAt,
            pendingCreate: false,
            pendingRename: false,
            pendingDelete: false,
            pendingMessageIds: const {},
          );
          await _save();
          break;
        }
        if (response.statusCode != 200) {
          throw StateError('Conversation message sync failed.');
        }
        final result = Map<String, dynamic>.from(
          jsonDecode(response.body) as Map,
        );
        item = item.copyWith(
          updatedAt: result['updatedAt'] is String
              ? _date(result['updatedAt'])
              : item.updatedAt,
          pendingMessageIds: item.pendingMessageIds.difference(
            batch.map((message) => message.id).toSet(),
          ),
        );
        _items[id] = item;
        await _save();
      }
    }

    // Pull again after uploads so this device receives concurrent changes
    // and the server's final tombstone/title state.
    final finalSummaries = await _fetchAllRemoteSummaries(session);
    for (final summary in finalSummaries) {
      final id = summary['id'] as String;
      if (summary['deletedAt'] != null) {
        _items[id] = _tombstone(summary, _items[id]);
        continue;
      }

      final detail = await _fetchFullConversation(id, session);
      if (detail == null) continue;
      if (detail['deletedAt'] != null) {
        _items[id] = _tombstone(detail, _items[id]);
        continue;
      }

      final remoteMessages = (detail['messages'] as List<dynamic>)
          .map(
            (raw) => AssistantMessage.fromJson(
              Map<String, dynamic>.from(raw as Map),
            ),
          )
          .toList();
      final local = _items[id];
      if (local?.isDeleted == true) continue;
      if (local == null) {
        _items[id] = AssistantConversation(
          id: id,
          title: detail['title'] as String,
          createdAt: _date(detail['createdAt']),
          updatedAt: _date(detail['updatedAt']),
          titleUpdatedAt: _date(detail['titleUpdatedAt']),
          messages: remoteMessages,
        );
        continue;
      }

      final merged = <String, AssistantMessage>{
        for (final message in local.messages) message.id: message,
      };
      for (final message in remoteMessages) {
        merged[message.id] = message;
      }
      final remoteTitleTime = _date(detail['titleUpdatedAt']);
      final remoteUpdatedAt = _date(detail['updatedAt']);
      final useRemoteTitle =
          !local.pendingRename || remoteTitleTime.isAfter(local.titleUpdatedAt);
      final orderedMessages = merged.values.toList()
        ..sort((a, b) {
          final byTime = a.createdAt.compareTo(b.createdAt);
          return byTime != 0 ? byTime : a.id.compareTo(b.id);
        });
      _items[id] = local.copyWith(
        title: useRemoteTitle ? detail['title'] as String : local.title,
        titleUpdatedAt: useRemoteTitle ? remoteTitleTime : local.titleUpdatedAt,
        updatedAt: remoteUpdatedAt.isAfter(local.updatedAt)
            ? remoteUpdatedAt
            : local.updatedAt,
        messages: orderedMessages,
        pendingCreate: false,
        pendingRename: useRemoteTitle ? false : local.pendingRename,
      );
    }
    await _save();
  }

  Future<void> dispose() => _enqueue(() async {
    await _local.close();
    _items.clear();
    _accountId = null;
    if (_ownsAccount) _account.dispose();
  });
}
