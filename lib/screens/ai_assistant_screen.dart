import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/ai_assistant_client.dart';
import '../services/oracle_ai_session_store.dart';
import '../services/oracle_account_client.dart';
import '../services/oracle_account_session_store.dart';
import '../services/assistant_conversation_repository.dart';
import 'masari_assistant_composer.dart';
import 'masari_assistant_privacy_notice.dart';
import 'masari_chat_message_bubble.dart';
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
  final _privacyAccount = OracleAccountClient();
  final _chatScrollController = ScrollController();
  late final AssistantConversationRepository _conversations;
  String? _activeConversationId;
  List<AssistantConversation> _conversationList = [];
  bool _conversationSyncing = false;
  bool _loading = false;
  bool _unpairedPreviewPrivacyAccepted = false;
  bool _checkingPrivacy = false;
  bool _privacyDialogOpen = false;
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
      _scrollToBottom();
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

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_chatScrollController.hasClients) return;
      _chatScrollController.animateTo(
        _chatScrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Widget _typingIndicator() {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        textDirection: TextDirection.ltr,
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 15,
            backgroundColor: scheme.secondaryContainer,
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 17,
              color: scheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text(t('Assistant is typing…', 'المساعد يكتب...')),
              ],
            ),
          ),
        ],
      ),
    );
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
      _scrollToBottom();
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
      _scrollToBottom();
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
    _scrollToBottom();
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
    _chatScrollController.dispose();
    _client.dispose();
    _privacyAccount.dispose();
    _conversations.dispose();
    super.dispose();
  }

  Future<void> _openPrivacyNotice(BuildContext context) async {
    final url = Uri.https(
      'github.com',
      '/MohammedEmad333/masari/blob/main/docs/STUDY_ASSISTANT_PRIVACY.md',
    );
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Leave the confirmation open if no browser is available.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          t('Could not open the privacy notice.', 'تعذّر فتح إشعار الخصوصية.'),
        ),
      ),
    );
  }

  Future<bool> _confirmPrivacyNotice() async {
    if (_privacyDialogOpen) return false;
    _privacyDialogOpen = true;
    try {
      return await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              scrollable: true,
              contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MasariAssistantPrivacyNotice(arabic: widget.arabic),
                  TextButton(
                    onPressed: () => _openPrivacyNotice(context),
                    child: Text(t('Privacy notice', 'إشعار الخصوصية')),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(t('Cancel', 'إلغاء')),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(t('Agree and send', 'أوافق وأرسل')),
                ),
              ],
            ),
          ) ??
          false;
    } finally {
      _privacyDialogOpen = false;
    }
  }

  Future<void> _ask() async {
    final question = _question.text.trim();
    if (_loading || _checkingPrivacy || question.isEmpty) return;
    FocusScope.of(context).unfocus();
    OracleAccountSession? session;
    _checkingPrivacy = true;
    try {
      if (OracleAccountClient.enabled) {
        session = await _privacyAccount.ensureValidSession();
        if (!mounted) return;
        if (session == null) {
          setState(() => _error = _message('sign_in_required'));
          return;
        }
        if (_conversations.accountId != null &&
            _conversations.accountId != session.accountId) {
          setState(
            () => _error = t(
              'Your account changed. Reopen Study Assistant before sending.',
              'تغيّر حسابك. أعد فتح المساعد الدراسي قبل الإرسال.',
            ),
          );
          return;
        }
        final accepted = await _privacyAccount.assistantPrivacyAccepted(
          session,
        );
        if (!mounted) return;
        if (!accepted) {
          if (!await _confirmPrivacyNotice() || !mounted) return;
          await _privacyAccount.acceptAssistantPrivacy(session);
        }
        if (!await _privacyAccount.isCurrent(session)) return;
      } else if (!_unpairedPreviewPrivacyAccepted) {
        // Non-production pairing builds do not have the Oracle Accounts API.
        if (!await _confirmPrivacyNotice() || !mounted) return;
        _unpairedPreviewPrivacyAccepted = true;
      }
    } on OracleAccountSessionUnavailable {
      if (mounted) setState(() => _error = _message('sign_in_required'));
      return;
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = t(
            'Could not check the privacy confirmation. Your draft was not sent.',
            'تعذّر التحقق من تأكيد الخصوصية. لم تُرسل مسودّتك.',
          ),
        );
      }
      return;
    } finally {
      _checkingPrivacy = false;
    }
    if (!mounted || _loading) return;
    final acknowledgedSession = session;
    Future<OracleAiSession?> stillCurrentSession() async {
      return acknowledgedSession != null &&
              await _privacyAccount.isCurrent(acknowledgedSession)
          ? acknowledgedSession
          : null;
    }

    setState(() {
      _loading = true;
      _pendingQuestion = question;
      _error = null;
    });
    _scrollToBottom();
    try {
      if (OracleAccountClient.enabled) {
        try {
          await _conversations.openForSignedInAccount();
        } on OracleAccountSessionUnavailable {
          // Keep the existing ephemeral chat path when the user is signed out.
        }
      }
      if (OracleAccountClient.enabled && _conversations.accountId != null) {
        if (_conversations.accountId != acknowledgedSession?.accountId ||
            !await _privacyAccount.isCurrent(acknowledgedSession!)) {
          throw const AiAssistantException('sign_in_required');
        }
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
          _scrollToBottom();
        }
        final answer = await _client.ask(
          message: question,
          language: widget.arabic ? 'ar' : 'en',
          acknowledgedAccountSession: stillCurrentSession,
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
          _scrollToBottom();
        }
        await _syncConversations();
      } else {
        final answer = await _client.ask(
          message: question,
          language: widget.arabic ? 'ar' : 'en',
          acknowledgedAccountSession: acknowledgedSession == null
              ? null
              : stillCurrentSession,
        );
        if (mounted) {
          setState(() {
            _history.add((question: question, answer: answer));
            _pendingQuestion = null;
          });
          _question.clear();
          _scrollToBottom();
        }
      }
    } on AiAssistantException catch (error) {
      if (mounted) {
        setState(() {
          _pendingQuestion = null;
          _error = _message(error.code);
        });
        _scrollToBottom();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _pendingQuestion = null;
          _error = t('Unable to connect.', 'تعذّر الاتصال.');
        });
        _scrollToBottom();
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
        _scrollToBottom();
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

  Widget _chatBubble({
    required String text,
    required bool fromUser,
    bool isError = false,
  }) => MasariChatMessageBubble(
    text: text,
    fromUser: fromUser,
    arabic: widget.arabic,
    isError: isError,
  );

  @override
  Widget build(BuildContext context) {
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
                controller: _chatScrollController,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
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
                    if (item.answer.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _chatBubble(text: item.answer, fromUser: false),
                    ],
                    const SizedBox(height: 20),
                  ],
                  if (_pendingQuestion != null) ...[
                    _chatBubble(text: _pendingQuestion!, fromUser: true),
                    const SizedBox(height: 12),
                  ],
                  if (_loading) _typingIndicator(),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    _chatBubble(text: _error!, fromUser: false, isError: true),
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
            MasariAssistantComposer(
              controller: _question,
              arabic: widget.arabic,
              loading: _loading,
              onSend: _ask,
            ),
          ],
        ),
      ),
    );
  }
}
