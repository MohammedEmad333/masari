import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moodle_reminder/services/assistant_conversation_repository.dart';
import 'package:moodle_reminder/services/oracle_account_client.dart';
import 'package:moodle_reminder/services/oracle_account_session_store.dart';

import 'assistant_conversation_local_store_test.dart'
    show MemoryConversationKeys;

const _owner = '11111111-1111-4111-8111-111111111111';
const _other = '22222222-2222-4222-8222-222222222222';
const _chat = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _differentChat = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const _collection = '/v1/assistant/conversations';
final _legacyCreated = DateTime.utc(2026, 12, 20, 10, 0, 0, 123, 456);
final _serverCreated = DateTime.utc(2026, 12, 20, 10, 0, 0, 123);
final _renamed = _legacyCreated.add(const Duration(seconds: 1));

class _SessionStore extends OracleAccountSessionStore {
  _SessionStore(this.session);

  final OracleAccountSession session;

  @override
  Future<OracleAccountState> read() async =>
      OracleAccountState(session: session);
}

class _AccountsFixture {
  _AccountsFixture({this.hideFirstList = false});

  final bool hideFirstList;
  int ownerLists = 0;
  int creates = 0;
  int conflicts = 0;
  int renames = 0;
  int appends = 0;
  Map<String, dynamic>? row;
  String? detailIdOverride;
  String? createIdOverride;
  final messages = <String, Map<String, dynamic>>{};
  final tokens = <String, String>{};

  String _wireTime(String iso) => DateTime.fromMillisecondsSinceEpoch(
    DateTime.parse(iso).millisecondsSinceEpoch,
    isUtc: true,
  ).toIso8601String();

  void seedRow({DateTime? timestamp, bool deleted = false}) {
    final time = (timestamp ?? _serverCreated).toIso8601String();
    row = {
      'id': _chat,
      'title': deleted ? null : 'New conversation',
      'createdAt': time,
      'titleUpdatedAt': time,
      'updatedAt': time,
      'deletedAt': deleted ? _renamed.toIso8601String() : null,
    };
  }

  Future<http.Response> route(http.Request request) async {
    final owner = tokens[request.headers['authorization']];
    if (owner == null) return _reply(401, {});
    final path = request.url.path;
    final method = request.method;
    if (path == _collection && method == 'GET') {
      final show = owner == _owner && (++ownerLists != 1 || !hideFirstList);
      return _reply(200, {
        'items': [if (show && row != null) row],
        'nextCursor': null,
      });
    }
    if (path == _collection && method == 'POST' && owner == _owner) {
      if (row != null) {
        conflicts++;
        return _reply(409, {});
      }
      creates++;
      final data = jsonDecode(request.body) as Map<String, dynamic>;
      final created = _wireTime(data['createdAt'] as String);
      row = {
        'id': data['id'],
        'title': data['title'],
        'createdAt': created,
        'titleUpdatedAt': created,
        'updatedAt': created,
        'deletedAt': null,
      };
      return _reply(201, {...row!, 'id': createIdOverride ?? row!['id']});
    }
    if (owner != _owner || row == null) return _reply(404, {});
    final detailPath = '$_collection/${row!['id']}';
    if (path == detailPath && method == 'GET') {
      return _reply(200, {
        ...row!,
        'id': detailIdOverride ?? row!['id'],
        'messages': messages.values.toList(),
        'nextCursor': null,
      });
    }
    if (path == detailPath && method == 'PATCH') {
      renames++;
      final data = jsonDecode(request.body) as Map<String, dynamic>;
      final updated = _wireTime(data['titleUpdatedAt'] as String);
      row!.addAll({
        'title': data['title'],
        'titleUpdatedAt': updated,
        'updatedAt': updated,
      });
      return _reply(200, row!);
    }
    if (path == '$detailPath/messages' && method == 'POST') {
      appends++;
      final batch = (jsonDecode(request.body) as Map)['messages'] as List;
      for (final message in batch.cast<Map<String, dynamic>>()) {
        messages[message['id'] as String] = {
          ...message,
          'createdAt': _wireTime(message['createdAt'] as String),
        };
      }
      return _reply(200, {'updatedAt': row!['updatedAt']});
    }
    throw StateError('Unexpected test request: $method $path');
  }

  http.Response _reply(int status, Map<String, dynamic> data) =>
      http.Response(jsonEncode(data), status);
}

Future<AssistantConversationRepository> _device(
  _AccountsFixture fixture, {
  String account = _owner,
  String tokenPart = 'a',
  bool queued = false,
  bool rename = false,
}) async {
  final root = await Directory.systemTemp.createTemp('assistant-sync-test-');
  addTearDown(() => root.delete(recursive: true));
  final local = AssistantConversationLocalStore(
    keyStore: MemoryConversationKeys(),
    rootDirectory: root,
  );
  if (queued) {
    final messages = [
      for (var index = 0; index < 2; index++)
        AssistantMessage(
          id: '00000000-0000-4000-8000-00000000000$index',
          role: index == 0 ? 'user' : 'assistant',
          content: index == 0 ? 'Synthetic question' : 'Synthetic answer',
          createdAt: _renamed.add(Duration(seconds: index + 1)),
        ),
    ];
    await local.open(account);
    await local.writeAll({
      _chat: AssistantConversation(
        id: _chat,
        title: rename ? 'Queued title' : 'New conversation',
        createdAt: _legacyCreated,
        updatedAt: messages.last.createdAt,
        titleUpdatedAt: rename ? _renamed : _legacyCreated,
        messages: messages,
        pendingCreate: true,
        pendingRename: rename,
        pendingMessageIds: messages.map((message) => message.id).toSet(),
      ),
    });
    await local.close();
  }
  final token = 'msr_${tokenPart * 64}';
  fixture.tokens['Bearer $token'] = account;
  final wire = MockClient(fixture.route);
  addTearDown(wire.close);
  final repo = AssistantConversationRepository(
    account: OracleAccountClient(
      client: wire,
      endpoint: Uri.https('accounts.example.test'),
      sessions: _SessionStore(
        OracleAccountSession(
          token,
          DateTime.now().toUtc().add(const Duration(minutes: 30)),
          accountId: account,
        ),
      ),
    ),
    local: local,
  );
  addTearDown(repo.dispose);
  return repo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('new conversations use the Accounts timestamp precision', () async {
    final fixture = _AccountsFixture();
    final device = await _device(fixture);
    final local = await device.create(arabic: false);
    expect(local.createdAt.microsecond, 0);
    await device.addMessage(local.id, 'user', 'Synthetic question');
    await device.synchronize();
    final otherSession = await _device(fixture, tokenPart: 'b');
    await otherSession.synchronize();
    expect(
      otherSession.conversations.single.messages.single.content,
      'Synthetic question',
    );
  });

  for (final path in ['201 create', 'known row', '409 conflict']) {
    test('recovers an older queued chat via $path', () async {
      final fixture = _AccountsFixture(hideFirstList: path == '409 conflict');
      if (path != '201 create') fixture.seedRow();
      final owner = await _device(
        fixture,
        queued: true,
        rename: path != '201 create',
      );
      await owner.synchronize();
      await owner.synchronize();
      expect(fixture.creates, path == '201 create' ? 1 : 0);
      expect(fixture.conflicts, path == '409 conflict' ? 1 : 0);
      expect(fixture.renames, path == '201 create' ? 0 : 1);
      expect(fixture.appends, 1);
      final local = owner.conversations.single;
      expect(local.createdAt, _legacyCreated);
      expect(local.pendingMessageIds, isEmpty);
      expect(local.pendingCreate, isFalse);
      expect(local.pendingRename, isFalse);
      final otherSession = await _device(fixture, tokenPart: 'b');
      await otherSession.synchronize();
      final pulled = otherSession.conversations.single;
      expect(pulled.id, _chat);
      expect(
        pulled.title,
        path == '201 create' ? 'New conversation' : 'Queued title',
      );
      expect(pulled.messages.map((message) => message.content), [
        'Synthetic question',
        'Synthetic answer',
      ]);
      final otherAccount = await _device(
        fixture,
        account: _other,
        tokenPart: 'c',
      );
      await otherAccount.synchronize();
      expect(otherAccount.conversations, isEmpty);
    });
  }

  test('does not accept a different creation millisecond', () async {
    final fixture = _AccountsFixture()
      ..seedRow(timestamp: _serverCreated.add(const Duration(milliseconds: 1)));
    final owner = await _device(fixture, queued: true, rename: true);
    await expectLater(owner.synchronize(), throwsStateError);
    expect(fixture.appends, 0);
    expect(fixture.renames, 0);
    expect(owner.conversations.single.pendingCreate, isTrue);
    expect(owner.conversations.single.messages, hasLength(2));
  });

  test('rejects a different UUID on the create acknowledgement', () async {
    final fixture = _AccountsFixture()..createIdOverride = _differentChat;
    final owner = await _device(fixture, queued: true);
    await expectLater(owner.synchronize(), throwsStateError);
    expect(fixture.appends, 0);
    expect(owner.conversations.single.pendingCreate, isTrue);
  });

  test('does not adopt a different UUID after a 409', () async {
    final fixture = _AccountsFixture(hideFirstList: true)
      ..seedRow()
      ..detailIdOverride = _differentChat;
    final owner = await _device(fixture, queued: true, rename: true);
    await expectLater(owner.synchronize(), throwsStateError);
    expect(fixture.conflicts, 1);
    expect(fixture.appends, 0);
    expect(owner.conversations.single.pendingCreate, isTrue);
    expect(owner.conversations.single.messages, hasLength(2));
  });

  for (final hideFirstList in [false, true]) {
    test(
      'tombstone still wins with initial list hidden: $hideFirstList',
      () async {
        final fixture = _AccountsFixture(hideFirstList: hideFirstList)
          ..seedRow(deleted: true);
        final owner = await _device(fixture, queued: true, rename: true);
        await owner.synchronize();
        expect(owner.conversations, isEmpty);
        expect(fixture.appends, 0);
        expect(fixture.renames, 0);
        expect(fixture.conflicts, hideFirstList ? 1 : 0);
      },
    );
  }
}
