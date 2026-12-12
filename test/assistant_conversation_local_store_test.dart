import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/services/assistant_conversation_repository.dart';

class MemoryConversationKeys implements AssistantConversationKeyStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  const accountA = '11111111-1111-4111-8111-111111111111';
  const accountB = '22222222-2222-4222-8222-222222222222';
  final created = DateTime.utc(2026, 12, 11, 10);

  AssistantConversation conversation({
    String id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    String title = 'Private study title',
    List<AssistantMessage> messages = const [],
  }) => AssistantConversation(
    id: id,
    title: title,
    createdAt: created,
    updatedAt: created,
    titleUpdatedAt: created,
    messages: messages,
  );

  test('persists an authenticated encrypted archive and restores it', () async {
    final root = await Directory.systemTemp.createTemp('masari-chat-');
    addTearDown(() => root.delete(recursive: true));
    final keys = MemoryConversationKeys();
    final message = AssistantMessage(
      id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      role: 'user',
      content: 'Private message body',
      createdAt: created,
    );
    final store = AssistantConversationLocalStore(
      keyStore: keys,
      rootDirectory: root,
    );

    await store.open(accountA);
    await store.writeAll({
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa': conversation(messages: [message]),
    });
    await store.close();

    final archive = File('${root.path}/assistant_conversations/$accountA.enc');
    final raw = await archive.readAsString();
    expect(raw, isNot(contains('Private study title')));
    expect(raw, isNot(contains('Private message body')));

    await store.open(accountA);
    final restored = await store.readAll();
    expect(restored, hasLength(1));
    expect(restored.values.single.title, 'Private study title');
    expect(
      restored.values.single.messages.single.content,
      'Private message body',
    );
    await store.close();
  });

  test('keeps account archives and keys isolated', () async {
    final root = await Directory.systemTemp.createTemp('masari-chat-');
    addTearDown(() => root.delete(recursive: true));
    final store = AssistantConversationLocalStore(
      keyStore: MemoryConversationKeys(),
      rootDirectory: root,
    );

    await store.open(accountA);
    await store.writeAll({
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa': conversation(),
    });
    await store.close();

    await store.open(accountB);
    expect(await store.readAll(), isEmpty);
    await store.writeAll({
      'cccccccc-cccc-4ccc-8ccc-cccccccccccc': conversation(
        id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        title: 'Other account',
      ),
    });
    await store.close();

    await store.open(accountA);
    expect((await store.readAll()).values.single.title, 'Private study title');
    await store.close();
  });

  test('does not replace an archive when its device key is missing', () async {
    final root = await Directory.systemTemp.createTemp('masari-chat-');
    addTearDown(() => root.delete(recursive: true));
    final keys = MemoryConversationKeys();
    final first = AssistantConversationLocalStore(
      keyStore: keys,
      rootDirectory: root,
    );
    await first.open(accountA);
    await first.writeAll({
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa': conversation(),
    });
    await first.close();

    keys.values.clear();
    final second = AssistantConversationLocalStore(
      keyStore: keys,
      rootDirectory: root,
    );
    await second.open(accountA);
    expect(await second.readAll(), isEmpty);
    final files = Directory(
      '${root.path}/assistant_conversations',
    ).listSync().whereType<File>().map((file) => file.path).toList();
    expect(files.any((path) => path.contains('.unreadable-')), isTrue);
    await second.close();
  });

  test(
    'rejects a tampered ciphertext instead of returning altered content',
    () async {
      final root = await Directory.systemTemp.createTemp('masari-chat-');
      addTearDown(() => root.delete(recursive: true));
      final store = AssistantConversationLocalStore(
        keyStore: MemoryConversationKeys(),
        rootDirectory: root,
      );
      await store.open(accountA);
      await store.writeAll({
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa': conversation(),
      });
      final archive = File(
        '${root.path}/assistant_conversations/$accountA.enc',
      );
      final raw = await archive.readAsString();
      final tampered = raw.replaceFirst('"ciphertext":"', '"ciphertext":"A');
      await archive.writeAsString(tampered);
      await expectLater(store.readAll(), throwsA(anything));
      await store.close();
    },
  );

  test(
    'preserves an archive when the stored device key is malformed',
    () async {
      final root = await Directory.systemTemp.createTemp('masari-chat-');
      addTearDown(() => root.delete(recursive: true));
      final keys = MemoryConversationKeys();
      final store = AssistantConversationLocalStore(
        keyStore: keys,
        rootDirectory: root,
      );
      await store.open(accountA);
      await store.writeAll({
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa': conversation(),
      });
      await store.close();

      keys.values['masari_ai_conversation_key_$accountA'] = 'not-base64';
      final reopened = AssistantConversationLocalStore(
        keyStore: keys,
        rootDirectory: root,
      );
      await reopened.open(accountA);
      expect(await reopened.readAll(), isEmpty);
      final files = Directory(
        '${root.path}/assistant_conversations',
      ).listSync().whereType<File>().map((file) => file.path);
      expect(files.any((path) => path.contains('.unreadable-')), isTrue);
      await reopened.close();
    },
  );

  test('rejects malformed account identifiers', () async {
    final root = await Directory.systemTemp.createTemp('masari-chat-');
    addTearDown(() => root.delete(recursive: true));
    final store = AssistantConversationLocalStore(
      keyStore: MemoryConversationKeys(),
      rootDirectory: root,
    );
    await expectLater(store.open('not-an-account'), throwsFormatException);
  });
}
