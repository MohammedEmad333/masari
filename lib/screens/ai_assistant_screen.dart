import 'package:flutter/material.dart';

import '../services/ai_assistant_client.dart';
import '../services/oracle_ai_session_store.dart';
import '../services/oracle_account_client.dart';
import '../services/assistant_conversation_repository.dart';
import 'oracle_ai_pairing_screen.dart';

/// Text-only AI chat. Sending happens only when the user taps Ask AI.
class AiAssistantScreen extends StatefulWidget {
  const AiAssistantScreen({super.key, required this.arabic, this.openAccount});

  final bool arabic;
  final Future<void> Function()? openAccount;

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen>
    with WidgetsBindingObserver {
  final _question = TextEditingController();
  final _client = AiAssistantClient();
  late final AssistantConversationRepository _conversations;
  String? _activeConversationId;
  List<AssistantConversation> _conversationList = [];
  bool _conversationSyncing = false;
  bool _loading = false;
  String? _pendingQuestion;
  final List<({String question, String answer})> _history = [];
  String? _error;
  bool _oracleConnected = false;

  @override
  void initState() {
    super.initState();
    _conversations = AssistantConversationRepository();
    WidgetsBinding.instance.addObserver(this);
    _initializeConversations();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncConversations();
  }

  Future<void> _initializeConversations() async {
    await _refreshConnection();
    if (!OracleAccountClient.enabled) return;
    try {
      // Local history is available with the stored account identity even when
      // the access token is expired or the device is currently offline.
      await _conversations.openForSignedInAccount();
      if (_oracleConnected) {
        try {
          await _syncConversations();
        } catch (_) {
          // Keep the encrypted local archive usable while offline.
        }
      }
      if (!mounted) return;
      final items = _conversations.conversations;
      setState(() {
        _conversationList = items;
        if (items.isNotEmpty) {
          _activeConversationId = items.first.id;
          _history
            ..clear()
            ..addAll(_pairs(items.first));
        }
      });
    } catch (_) {}
  }

  List<({String question, String answer})> _pairs(AssistantConversation item) {
    final result = <({String question, String answer})>[];
    for (var i = 0; i < item.messages.length; i++) {
      final message = item.messages[i];
      if (message.role != 'user') continue;
      final next = i + 1 < item.messages.length ? item.messages[i + 1] : null;
      result.add((
        question: message.content,
        answer: next != null && next.role == 'assistant' ? next.content : '',
      ));
    }
    return result;
  }

  Future<void> _syncConversations() async {
    if (!OracleAccountClient.enabled ||
        _conversationSyncing ||
        !_oracleConnected) {
      return;
    }
    _conversationSyncing = true;
    try {
      await _conversations.synchronize();
      if (!mounted) return;
      final items = _conversations.conversations;
      setState(() {
        _conversationList = items;
        if (_activeConversationId != null) {
          final matches = items.where((v) => v.id == _activeConversationId);
          if (matches.isNotEmpty) {
            _history
              ..clear()
              ..addAll(_pairs(matches.first));
          }
        }
      });
    } catch (_) {
      // Offline edits remain queued in the encrypted local archive.
    } finally {
      _conversationSyncing = false;
    }
  }

  Future<void> _newConversation() async {
    if (!OracleAccountClient.enabled) {
      setState(() {
        _activeConversationId = null;
        _history.clear();
        _pendingQuestion = null;
        _error = null;
        _question.clear();
      });
      return;
    }
    try {
      final item = await _conversations.create(arabic: widget.arabic);
      if (!mounted) return;
      setState(() {
        _conversationList = _conversations.conversations;
        _activeConversationId = item.id;
        _history.clear();
        _pendingQuestion = null;
        _error = null;
        _question.clear();
      });
      await _syncConversations();
    } on OracleAccountSessionUnavailable {
      if (mounted) {
        setState(() {
          _activeConversationId = null;
          _history.clear();
          _pendingQuestion = null;
          _error = null;
          _question.clear();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = t(
            'Unable to create conversation.',
            'تعذّر إنشاء المحادثة.',
          ),
        );
      }
    }
  }

  void _selectConversation(AssistantConversation item) {
    Navigator.of(context).pop();
    setState(() {
      _activeConversationId = item.id;
      _history
        ..clear()
        ..addAll(_pairs(item));
      _error = null;
      _pendingQuestion = null;
      _question.clear();
    });
  }

  Future<void> _renameConversation(AssistantConversation item) async {
    final controller = TextEditingController(text: item.title);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Rename conversation', 'إعادة تسمية المحادثة')),
        content: TextField(
          controller: controller,
          maxLength: 80,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: Text(t('Save', 'حفظ')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty) return;
    await _conversations.rename(item.id, value);
    if (!mounted) return;
    setState(() => _conversationList = _conversations.conversations);
    await _syncConversations();
  }

  Future<void> _deleteConversation(AssistantConversation item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Delete conversation?', 'حذف المحادثة؟')),
        content: Text(
          t(
            'This conversation will be deleted from your signed-in devices.',
            'سيتم حذف المحادثة من أجهزتك المسجّلة.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('Delete', 'حذف')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _conversations.delete(item.id);
    if (!mounted) return;
    setState(() {
      _conversationList = _conversations.conversations;
      if (_activeConversationId == item.id) {
        _activeConversationId = null;
        _history.clear();
      }
    });
    await _syncConversations();
  }

  Widget _conversationDrawer() => Drawer(
    child: SafeArea(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: Text(
              t('Conversations', 'المحادثات'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            trailing: IconButton(
              tooltip: t('New conversation', 'محادثة جديدة'),
              onPressed: _loading ? null : _newConversation,
              icon: const Icon(Icons.add),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _conversationList.isEmpty
                ? Center(
                    child: Text(
                      t(
                        'No saved conversations yet.',
                        'لا توجد محادثات محفوظة بعد.',
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: _conversationList.length,
                    itemBuilder: (context, index) {
                      final item = _conversationList[index];
                      return ListTile(
                        selected: item.id == _activeConversationId,
                        leading: const Icon(Icons.chat_outlined),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: _loading
                            ? null
                            : () => _selectConversation(item),
                        trailing: PopupMenuButton<String>(
                          onSelected: (value) {
                            if (value == 'rename') _renameConversation(item);
                            if (value == 'delete') _deleteConversation(item);
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text(t('Rename', 'إعادة تسمية')),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(t('Delete', 'حذف')),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (_conversationSyncing)
            const Padding(
              padding: EdgeInsets.all(12),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    ),
  );

  Future<void> _refreshConnection() async {
    try {
      final bool connected;
      if (OracleAccountClient.enabled) {
        final account = OracleAccountClient();
        try {
          connected = await account.hasStoredSession();
        } finally {
          account.dispose();
        }
      } else {
        connected = (await OracleAiSessionStore().read())?.isValid ?? false;
      }
      if (mounted) setState(() => _oracleConnected = connected);
    } catch (_) {
      if (mounted) setState(() => _oracleConnected = false);
    }
  }

  Future<void> _openMasariAccount() async {
    final openAccount = widget.openAccount;
    if (openAccount == null || _loading) return;
    await openAccount();
    await _refreshConnection();
    if (_oracleConnected) await _initializeConversations();
  }

  String t(String en, String ar) => widget.arabic ? ar : en;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _question.dispose();
    _client.dispose();
    _conversations.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _pendingQuestion = _question.text.trim();
      _error = null;
    });
    final question = _question.text.trim();
    try {
      if (OracleAccountClient.enabled) {
        try {
          await _conversations.openForSignedInAccount();
        } on OracleAccountSessionUnavailable {
          // Keep the existing ephemeral chat path when the user is signed out.
        }
      }
      if (OracleAccountClient.enabled && _conversations.accountId != null) {
        if (_activeConversationId == null) {
          final created = await _conversations.create(arabic: widget.arabic);
          _activeConversationId = created.id;
        }
        final id = _activeConversationId!;
        final item = _conversations.conversations.firstWhere((v) => v.id == id);
        final contextMessages = item.messages
            .where((m) => m.role == 'user' || m.role == 'assistant')
            .toList()
            .reversed
            .take(12)
            .toList()
            .reversed
            .map((m) => {'role': m.role, 'content': m.content})
            .toList();
        await _conversations.addMessage(id, 'user', question);
        if (mounted) {
          final saved = _conversations.conversations.firstWhere(
            (conversation) => conversation.id == id,
          );
          setState(() {
            _history
              ..clear()
              ..addAll(_pairs(saved));
            _conversationList = _conversations.conversations;
            _pendingQuestion = null;
          });
          _question.clear();
        }
        final answer = await _client.ask(
          message: question,
          language: widget.arabic ? 'ar' : 'en',
          history: contextMessages,
        );
        await _conversations.addMessage(id, 'assistant', answer);
        if (mounted) {
          final saved = _conversations.conversations.firstWhere(
            (conversation) => conversation.id == id,
          );
          setState(() {
            _history
              ..clear()
              ..addAll(_pairs(saved));
            _conversationList = _conversations.conversations;
            _pendingQuestion = null;
          });
        }
        await _syncConversations();
      } else {
        final answer = await _client.ask(
          message: question,
          language: widget.arabic ? 'ar' : 'en',
        );
        if (mounted) {
          setState(() {
            _history.add((question: question, answer: answer));
            _pendingQuestion = null;
          });
          _question.clear();
        }
      }
    } on AiAssistantException catch (error) {
      if (mounted) {
        setState(() {
          _pendingQuestion = null;
          _error = _message(error.code);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _pendingQuestion = null;
          _error = t('Unable to connect.', 'تعذّر الاتصال.');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
        await _refreshConnection();
      }
    }
  }

  String _message(String code) {
    switch (code) {
      case 'sign_in_required':
        return t(
          'Sign in with Google first.',
          'سجّل الدخول بحساب Google أولاً.',
        );
      case 'network_error':
        return t(
          'Could not reach Oracle. Check your connection and try again.',
          'تعذّر الاتصال بخادم Oracle. تحقق من الإنترنت وحاول مجددًا.',
        );
      case 'invalid_response':
        return t(
          'Oracle returned an invalid response.',
          'أعاد خادم Oracle استجابة غير صالحة.',
        );
      case 'not_configured':
        return t(
          'The assistant connection is not configured in this build.',
          'اتصال المساعد غير مُعدّ في هذه النسخة.',
        );
      case 'oracle_access_denied':
        return t(
          'The Masari server denied this request. Check your account access.',
          'رفض خادم مساري هذا الطلب. تحقق من صلاحيات حسابك.',
        );
      case 'oracle_session_expired':
        return t(
          OracleAccountClient.enabled
              ? 'Your Masari session expired. Sign in to your account again.'
              : 'Your Oracle AI session has expired or was revoked. Re-pair the device.',
          OracleAccountClient.enabled
              ? 'انتهت جلسة مساري. سجّل الدخول إلى حسابك مجددًا.'
              : 'انتهت جلسة مساعد Oracle أو أُلغيت. يلزم إعادة ربط الجهاز.',
        );
      case 'session_storage_error':
        return t(
          'Secure session storage is unavailable.',
          'تعذّر الوصول إلى التخزين الآمن لجلسة المساعد.',
        );
      case 'quota_exceeded':
        return t('Daily or minute limit reached.', 'وصلت إلى حد الاستخدام.');
      case 'invalid_message':
        return t('Enter a shorter question.', 'أدخل سؤالًا أقصر.');
      case 'sensitive_content':
        return t(
          'Do not include links, passwords or calendar tokens.',
          'لا تُدخل روابط أو كلمات مرور أو رموز التقويم.',
        );
      case 'timeout':
        return t('The model took too long.', 'استغرق النموذج وقتًا طويلًا.');
      default:
        return t(
          'The AI service is unavailable. Try again later.',
          'خدمة الذكاء الاصطناعي غير متاحة. حاول لاحقًا.',
        );
    }
  }

  // Lightweight display formatting for model responses. Do not interpret HTML
  // or execute links: all content remains plain, selectable text.
  Widget _answerText(String value) {
    final base = DefaultTextStyle.of(context).style;
    final spans = <TextSpan>[];
    final pattern = RegExp(r'\*\*(.+?)\*\*|\*([^*\n]+)\*');
    var cursor = 0;
    for (final match in pattern.allMatches(value)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: value.substring(cursor, match.start)));
      }
      spans.add(
        TextSpan(
          text: match.group(1) ?? match.group(2) ?? '',
          style: match.group(1) != null
              ? base.copyWith(fontWeight: FontWeight.bold)
              : base.copyWith(fontStyle: FontStyle.italic),
        ),
      );
      cursor = match.end;
    }
    if (cursor < value.length) {
      spans.add(TextSpan(text: value.substring(cursor)));
    }
    return Directionality(
      textDirection: widget.arabic ? TextDirection.rtl : TextDirection.ltr,
      child: SelectableText.rich(
        TextSpan(style: base, children: spans),
        textAlign: TextAlign.start,
      ),
    );
  }

  Widget _chatBubble({required String text, required bool fromUser}) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: fromUser
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.84,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fromUser
                ? colors.primaryContainer
                : colors.surfaceContainerHighest,
            borderRadius: BorderRadiusDirectional.only(
              topStart: const Radius.circular(20),
              topEnd: const Radius.circular(20),
              bottomStart: Radius.circular(fromUser ? 20 : 6),
              bottomEnd: Radius.circular(fromUser ? 6 : 20),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: fromUser
                ? SelectableText(
                    text,
                    textDirection: widget.arabic
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: colors.onPrimaryContainer,
                    ),
                  )
                : DefaultTextStyle(
                    style: Theme.of(context).textTheme.bodyLarge!.copyWith(
                      height: 1.55,
                      color: colors.onSurface,
                    ),
                    child: _answerText(text),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      drawer: _conversationDrawer(),
      appBar: AppBar(
        leading: Builder(
          builder: (context) => IconButton(
            tooltip: t('Conversations', 'المحادثات'),
            icon: const Icon(Icons.menu),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        title: Text(t('Study assistant', 'المساعد الدراسي')),
        actions: [
          IconButton(
            tooltip: t('New conversation', 'محادثة جديدة'),
            onPressed: _loading ? null : _newConversation,
            icon: const Icon(Icons.add_comment_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!_oracleConnected)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OracleAccountClient.enabled
                      ? OutlinedButton.icon(
                          onPressed: _loading || widget.openAccount == null
                              ? null
                              : _openMasariAccount,
                          icon: const Icon(Icons.account_circle_outlined),
                          label: Text(
                            t('Open Masari account', 'فتح حساب مساري'),
                          ),
                        )
                      : OutlinedButton.icon(
                          onPressed: _loading
                              ? null
                              : () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => OracleAiPairingScreen(
                                        arabic: widget.arabic,
                                      ),
                                    ),
                                  );
                                  await _refreshConnection();
                                },
                          icon: const Icon(Icons.phonelink_lock_outlined),
                          label: Text(t('Pair AI device', 'ربط جهاز المساعد')),
                        ),
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                children: [
                  if (_history.isEmpty) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _chatBubble(
                        fromUser: false,
                        text: t(
                          'Hello! How can I help with your studies today?',
                          'مرحبًا! كيف يمكنني مساعدتك في دراستك اليوم؟',
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children:
                          [
                                (
                                  t('Explain a topic', 'اشرح لي موضوعًا'),
                                  t(
                                    'Explain this topic in a simple way.',
                                    'اشرح لي هذا الموضوع بطريقة مبسطة.',
                                  ),
                                ),
                                (
                                  t(
                                    'Create revision questions',
                                    'أنشئ أسئلة مراجعة',
                                  ),
                                  t(
                                    'Create revision questions for me.',
                                    'أنشئ لي أسئلة للمراجعة.',
                                  ),
                                ),
                                (
                                  t('Make a study plan', 'نظّم خطة مذاكرة'),
                                  t(
                                    'Help me make a study plan.',
                                    'ساعدني في تنظيم خطة مذاكرة.',
                                  ),
                                ),
                              ]
                              .map(
                                (suggestion) => ActionChip(
                                  label: Text(suggestion.$1),
                                  onPressed: _loading
                                      ? null
                                      : () => setState(
                                          () => _question.text = suggestion.$2,
                                        ),
                                ),
                              )
                              .toList(),
                    ),
                  ],
                  for (final item in _history) ...[
                    _chatBubble(text: item.question, fromUser: true),
                    const SizedBox(height: 12),
                    _chatBubble(text: item.answer, fromUser: false),
                    const SizedBox(height: 20),
                  ],
                  if (_pendingQuestion != null) ...[
                    _chatBubble(text: _pendingQuestion!, fromUser: true),
                    const SizedBox(height: 12),
                  ],
                  if (_loading)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(t('Thinking…', 'يفكر المساعد…')),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _error!,
                        style: TextStyle(color: colors.onErrorContainer),
                      ),
                    ),
                    if (!OracleAccountClient.enabled &&
                        _error == _message('sign_in_required'))
                      TextButton.icon(
                        icon: const Icon(Icons.phonelink_lock_outlined),
                        onPressed: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  OracleAiPairingScreen(arabic: widget.arabic),
                            ),
                          );
                          await _refreshConnection();
                        },
                        label: Text(t('Pair AI device', 'ربط جهاز المساعد')),
                      ),
                  ],
                ],
              ),
            ),
            Material(
              color: colors.surface,
              elevation: 8,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _question,
                            minLines: 1,
                            maxLines: 4,
                            maxLength: 500,
                            enabled: !_loading,
                            textInputAction: TextInputAction.send,
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) {
                              if (!_loading &&
                                  _question.text.trim().isNotEmpty) {
                                _ask();
                              }
                            },
                            decoration: InputDecoration(
                              hintText: t(
                                'Write your message…',
                                'اكتب رسالتك…',
                              ),
                              counterText: '',
                              filled: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: t('Send message', 'إرسال الرسالة'),
                          onPressed: _loading || _question.text.trim().isEmpty
                              ? null
                              : _ask,
                          icon: const Icon(Icons.send_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      t(
                        'Your message is sent to the external AI service when you send it.',
                        'سيتم إرسال رسالتك إلى خدمة الذكاء الاصطناعي الخارجية عند الضغط على الإرسال.',
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
