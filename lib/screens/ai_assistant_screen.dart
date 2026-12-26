import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/localized_text.dart';
import '../services/ai_assistant_client.dart';
import '../services/assistant_dictation.dart';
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
  const AiAssistantScreen({
    super.key,
    required this.arabic,
    this.openAccount,
    this.accountClient,
    this.conversationStore,
  });

  final bool arabic;
  final Future<void> Function()? openAccount;
  final OracleAccountClient? accountClient;
  final AssistantConversationLocalStore? conversationStore;

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen>
    with WidgetsBindingObserver {
  final _question = TextEditingController();
  final _dictation = AssistantDictation();
  String? _dictationPreview;
  int _dictationGeneration = 0;
  bool _dictating = false;
  String? _dictationDraft;
  final _client = AiAssistantClient();
  late final OracleAccountClient _privacyAccount;
  final _chatScrollController = ScrollController();
  final _chatMessenger = GlobalKey<ScaffoldMessengerState>();
  late final AssistantConversationRepository _conversations;
  String? _activeConversationId;
  List<AssistantConversation> _conversationList = [];
  bool _conversationSyncing = false;
  late bool _historyLoading;
  bool _checkingHistoryAccount = false;
  bool _historyUnavailable = false;
  int _historyGeneration = 0;
  String? _historyAccountId;
  bool _loading = false;
  bool _unpairedPreviewPrivacyAccepted = false;
  bool _checkingPrivacy = false;
  bool _privacyDialogOpen = false;
  String? _pendingQuestion;
  final List<({String question, String answer})> _history = [];
  String? _error;
  bool _oracleConnected = false;

  bool get _accountsEnabled =>
      widget.accountClient != null || OracleAccountClient.enabled;
  bool get _historyBusy => _historyLoading || _checkingHistoryAccount;

  @override
  void initState() {
    super.initState();
    _privacyAccount = widget.accountClient ?? OracleAccountClient();
    _conversations = AssistantConversationRepository(
      account: _privacyAccount,
      local: widget.conversationStore,
    );
    _historyLoading = _accountsEnabled;
    WidgetsBinding.instance.addObserver(this);
    _question.addListener(_onDraftChanged);
    unawaited(_initializeConversations());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) {
      _cancelDictation(notify: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The permission dialog can briefly make the app inactive. Cancel on a
    // real background transition, not just that permission prompt.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _cancelDictation();
    }
    if (state == AppLifecycleState.resumed && _accountsEnabled) {
      unawaited(_resumeConversations());
    }
  }

  bool _currentHistoryLoad(int generation) =>
      mounted && generation == _historyGeneration;

  Future<void> _resumeConversations() async {
    if (_checkingHistoryAccount) return;
    final generation = _historyGeneration;
    setState(() => _checkingHistoryAccount = true);
    final accountId = await _privacyAccount.storedAccountId();
    if (!_currentHistoryLoad(generation)) return;
    if (accountId != _historyAccountId) {
      await _initializeConversations();
      return;
    }
    setState(() => _checkingHistoryAccount = false);
    await _syncConversations();
  }

  // Recheck identity after reading the archive or waiting on the network. A
  // delayed response for a previous account must never be applied to the UI.
  Future<bool> _canDisplayHistory(int generation, String accountId) async {
    if (!_currentHistoryLoad(generation)) return false;
    final currentAccountId = await _privacyAccount.storedAccountId();
    if (!_currentHistoryLoad(generation)) return false;
    if (currentAccountId != accountId) {
      unawaited(_initializeConversations());
      return false;
    }
    return _conversations.accountId == accountId;
  }

  Future<void> _initializeConversations() async {
    if (!_accountsEnabled) {
      await _refreshConnection();
      return;
    }
    _cancelDictation();
    final generation = ++_historyGeneration;
    setState(() {
      _historyLoading = true;
      _checkingHistoryAccount = false;
      _historyUnavailable = false;
      _conversationSyncing = false;
    });
    try {
      final connected = _privacyAccount.hasStoredSession();
      final accountId = await _privacyAccount.storedAccountId();
      final canSync = await connected;
      if (!_currentHistoryLoad(generation)) return;
      setState(() {
        _oracleConnected = canSync;
        if (_historyAccountId != accountId) {
          _conversationList = [];
          _activeConversationId = null;
          _history.clear();
          _pendingQuestion = null;
          _error = null;
          _loading = false;
          if (_historyAccountId != null) _question.clear();
          _historyAccountId = accountId;
        }
      });
      if (accountId == null) return;

      // Show the current account's encrypted local history before any network
      // request. An expired token does not prevent reading an offline archive.
      await _conversations.openForSignedInAccount();
      if (!await _canDisplayHistory(generation, accountId) ||
          !_currentHistoryLoad(generation)) {
        return;
      }
      _showConversations(loadingIfEmpty: canSync, selectLatest: true);
      if (canSync) await _syncConversations();
    } catch (_) {
      if (_currentHistoryLoad(generation) && _history.isEmpty) {
        setState(() => _historyUnavailable = true);
      }
    } finally {
      if (_currentHistoryLoad(generation)) {
        setState(() => _historyLoading = false);
      }
    }
  }

  void _showConversations({
    bool loadingIfEmpty = false,
    bool selectLatest = false,
  }) {
    final items = _conversations.conversations;
    AssistantConversation? active = selectLatest ? items.firstOrNull : null;
    for (final item in items) {
      if (item.id == _activeConversationId) {
        active = item;
        break;
      }
    }
    final history = active == null
        ? <({String question, String answer})>[]
        : _pairs(active);
    final shouldScroll =
        _activeConversationId != active?.id ||
        !_chatScrollController.hasClients ||
        _chatScrollController.position.extentAfter <= 32;
    setState(() {
      _conversationList = items;
      _activeConversationId = active?.id;
      _history
        ..clear()
        ..addAll(history);
      _historyLoading = loadingIfEmpty && _history.isEmpty;
      _historyUnavailable = false;
    });
    if (shouldScroll) _scrollToBottom();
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
    final accountId = _historyAccountId;
    if (!_accountsEnabled ||
        _conversationSyncing ||
        !_oracleConnected ||
        accountId == null ||
        _conversations.accountId != accountId) {
      return;
    }
    final generation = _historyGeneration;
    setState(() => _conversationSyncing = true);
    try {
      await _conversations.synchronize();
      if (!await _canDisplayHistory(generation, accountId) ||
          !_currentHistoryLoad(generation)) {
        return;
      }
      _showConversations(selectLatest: _historyLoading);
    } catch (_) {
      // Offline edits remain queued in the encrypted local archive.
      if (await _canDisplayHistory(generation, accountId) &&
          _currentHistoryLoad(generation) &&
          _historyLoading) {
        setState(() => _historyUnavailable = true);
      }
    } finally {
      if (_currentHistoryLoad(generation)) {
        setState(() => _conversationSyncing = false);
      }
    }
  }

  Future<void> _newConversation() async {
    if (_historyBusy) return;
    _cancelDictation();
    final generation = _historyGeneration;
    if (!_accountsEnabled) {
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
      final accountId = _historyAccountId;
      if (accountId == null ||
          !await _canDisplayHistory(generation, accountId)) {
        return;
      }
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
          () => _error = t('Unable to create chat.', 'تعذّر إنشاء الدردشة.'),
        );
      }
    }
  }

  void _selectConversation(AssistantConversation item) {
    if (_historyBusy) return;
    _cancelDictation();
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
        title: Text(t('Rename chat', 'إعادة تسمية الدردشة')),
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
        title: Text(t('Delete chat?', 'حذف الدردشة؟')),
        content: Text(
          t(
            'This chat will be deleted from your signed-in devices.',
            'سيتم حذف الدردشة من أجهزتك المسجّلة.',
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
              t('Chats', 'الدردشات'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            trailing: IconButton(
              tooltip: t('New chat', 'دردشة جديدة'),
              onPressed: _loading || _historyBusy ? null : _newConversation,
              icon: const Icon(Icons.add),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _historyBusy
                ? _historyProgress()
                : _conversationList.isEmpty
                ? Center(
                    child: Text(
                      t(
                        _historyUnavailable
                            ? 'Saved chats could not be loaded.'
                            : 'No saved chats yet.',
                        _historyUnavailable
                            ? 'تعذّر تحميل الدردشات المحفوظة.'
                            : 'لا توجد دردشات محفوظة بعد.',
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
                          textDirection: textDirectionOf(
                            item.title,
                            Directionality.of(context),
                          ),
                          textAlign: widget.arabic
                              ? TextAlign.right
                              : TextAlign.left,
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
                              child: Text(
                                t('Rename chat', 'إعادة تسمية الدردشة'),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(t('Delete chat', 'حذف الدردشة')),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (_conversationSyncing && !_historyBusy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    ),
  );

  Future<void> _refreshConnection() async {
    final generation = _historyGeneration;
    try {
      final bool connected;
      if (_accountsEnabled) {
        connected = await _privacyAccount.hasStoredSession();
      } else {
        connected = (await OracleAiSessionStore().read())?.isValid ?? false;
      }
      if (_currentHistoryLoad(generation)) {
        setState(() => _oracleConnected = connected);
      }
    } catch (_) {
      if (_currentHistoryLoad(generation)) {
        setState(() => _oracleConnected = false);
      }
    }
  }

  Future<void> _openMasariAccount() async {
    final openAccount = widget.openAccount;
    if (openAccount == null || _loading || _historyBusy) return;
    _cancelDictation();
    setState(() => _checkingHistoryAccount = true);
    try {
      await openAccount();
    } finally {
      if (mounted) await _initializeConversations();
    }
  }

  String t(String en, String ar) => widget.arabic ? ar : en;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelDictation(notify: false);
    _question.removeListener(_onDraftChanged);
    _question.dispose();
    _chatScrollController.dispose();
    _client.dispose();
    if (widget.accountClient == null) _privacyAccount.dispose();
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

  void _onDraftChanged() {
    if (!_dictating || _question.text != _dictationDraft) _cancelDictation();
  }

  void _cancelDictation({bool notify = true}) {
    _dictationGeneration++;
    if (!_dictating) return;
    _dictationDraft = null;
    _dictationPreview = null;
    if (notify && mounted) {
      setState(() => _dictating = false);
    } else {
      _dictating = false;
    }
    unawaited(_dictation.cancel());
  }

  Future<void> _toggleDictation() => _startDictation();

  Future<void> _startDictation({String? installedAlternative}) async {
    if (_dictating) {
      _cancelDictation();
      return;
    }
    if (_loading ||
        _checkingPrivacy ||
        _historyBusy ||
        !AssistantDraft.canAppendDictation(_question.text)) {
      return;
    }
    final route = ModalRoute.of(context);
    final generation = ++_dictationGeneration;
    final accountId = _historyAccountId;
    final chatId = _activeConversationId;
    final draft = _question.text;
    final arabic = widget.arabic;
    var previewRevision = 0;
    _dictationDraft = draft;
    _chatMessenger.currentState?.hideCurrentSnackBar();
    setState(() => _dictating = true);
    bool canApply() =>
        mounted &&
        generation == _dictationGeneration &&
        !_historyBusy &&
        _historyAccountId == accountId &&
        widget.arabic == arabic &&
        route?.isCurrent != false &&
        _activeConversationId == chatId &&
        _question.text == draft;
    try {
      if (_accountsEnabled &&
          await _privacyAccount.storedAccountId() != accountId) {
        return;
      }
      if (!canApply()) return;
      final result = await _dictation.start(
        arabic: arabic,
        installedAlternative: installedAlternative,
        onPartial: (hypothesis) async {
          if (!_dictating || !canApply()) return;
          final revision = ++previewRevision;
          if (_accountsEnabled &&
              await _privacyAccount.storedAccountId() != accountId) {
            return;
          }
          if (!_dictating || !canApply() || revision != previewRevision) return;
          final preview = AssistantDraft.appendDictation(draft, hypothesis);
          if (preview == null || preview == _dictationPreview) return;
          setState(() => _dictationPreview = preview);
        },
      );
      if (!canApply()) return;
      if (_accountsEnabled &&
          await _privacyAccount.storedAccountId() != accountId) {
        return;
      }
      if (!canApply()) return;
      if (result.status == 'ok') {
        final text = AssistantDraft.appendDictation(draft, result.text ?? '');
        if (text != null) {
          _dictationDraft = null;
          _dictationPreview = null;
          setState(() => _dictating = false);
          _question.value = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          );
          return;
        }
      }
      if (result.status == 'cancelled') return;
      final alternativeTag = result.alternativeTag;
      final alternativeLanguage = result.alternativeLanguage;
      final language = result.requestedLanguage ?? t('English', 'العربية');
      final offer =
          result.status == 'installed_alternative' &&
          alternativeTag != null &&
          alternativeLanguage != null;
      // The region only matters when both are the same language.
      String short(String name) => name.split(' (').first;
      final shortAlternative =
          alternativeLanguage == null ||
              short(alternativeLanguage) == short(language)
          ? alternativeLanguage
          : short(alternativeLanguage);
      final settingsTip = t(
        'Search Android Settings for "offline speech recognition" to see if you can add it. You can still type your message.',
        'ابحث في إعدادات أندرويد عن "التعرّف على الكلام بلا إنترنت" لمعرفة إن كان يمكنك إضافتها. يمكنك كتابة رسالتك.',
      );
      final noTextReason = switch (result.status) {
        'speech_input_timeout' => t(
          'Android timed out waiting for speech.',
          'انتهت مهلة أندرويد في انتظار الكلام.',
        ),
        'speech_no_match' => t(
          'Android found no matching text.',
          'لم يعثر أندرويد على نص مطابق.',
        ),
        'empty_final_result' => t(
          'Android returned an empty dictation result.',
          'أعاد أندرويد نتيجة إملاء فارغة.',
        ),
        'missing_final_result' => t(
          'Android got ready but did not return a final result in time.',
          'أصبح أندرويد جاهزًا لكنه لم يُرجع نتيجة نهائية في الوقت المحدد.',
        ),
        _ => null,
      };
      final details = result.noTextDetails;
      final noTextMessage = noTextReason == null
          ? null
          : [
              noTextReason,
              if (details != null)
                t(
                  'Language: ${details.languageTag}. Speech start: ${details.began ? 'reported' : 'not reported'}. End: ${details.ended ? 'reported' : 'not reported'}.',
                  'اللغة: \u2066${details.languageTag}\u2069. بدء الكلام: ${details.began ? 'أبلغ عنه أندرويد' : 'لم يُبلّغ عنه'}. انتهاء الكلام: ${details.ended ? 'أبلغ عنه أندرويد' : 'لم يُبلّغ عنه'}.',
                ),
              t('You can still type your message.', 'يمكنك كتابة رسالتك.'),
            ].join(' ');
      final message = switch (result.status) {
        'unsupported_android' => t(
          'On-device dictation requires Android 12 or newer. You can still type your message.',
          'يتطلب الإملاء على الجهاز أندرويد 12 أو أحدث. يمكنك كتابة رسالتك.',
        ),
        'no_local_service' => t(
          'Android does not offer an on-device speech service here. You can still type your message.',
          'لا يوفّر أندرويد خدمة إملاء على الجهاز هنا. يمكنك كتابة رسالتك.',
        ),
        'permission_request_failed' => t(
          'Android could not open microphone permission. You can still type your message.',
          'تعذّر فتح إذن الميكروفون. يمكنك كتابة رسالتك.',
        ),
        'permission_focus_timeout' => t(
          'Dictation did not resume after the microphone prompt. You can still type your message.',
          'لم يُستأنف الإملاء بعد طلب إذن الميكروفون. يمكنك كتابة رسالتك.',
        ),
        'permission_or_policy' => t(
          'Android did not allow the speech service to start. You can still type your message.',
          'لم يسمح أندرويد ببدء خدمة الإملاء. يمكنك كتابة رسالتك.',
        ),
        'availability_failed' || 'recognizer_create_failed' => t(
          'Masari could not open the on-device speech service. You can still type your message.',
          'تعذّر فتح خدمة الإملاء على الجهاز. يمكنك كتابة رسالتك.',
        ),
        'recognizer_start_failed' => t(
          'The on-device speech service did not start listening. You can still type your message.',
          'لم تبدأ خدمة الإملاء على الجهاز بالاستماع. يمكنك كتابة رسالتك.',
        ),
        'recognizer_not_ready' => t(
          'The on-device speech service did not become ready. You can still type your message.',
          'لم تصبح خدمة الإملاء على الجهاز جاهزة. يمكنك كتابة رسالتك.',
        ),
        'service_disconnected' => t(
          'Android disconnected the on-device speech service. You can still type your message.',
          'قطع أندرويد الاتصال بخدمة الإملاء على الجهاز. يمكنك كتابة رسالتك.',
        ),
        'language_unavailable' => t(
          '$language is not installed for dictation on this phone. $settingsTip',
          'اللغة $language غير مثبّتة للإملاء على هاتفك. $settingsTip',
        ),
        'language_unsupported' => t(
          'Dictation on this phone does not support $language. $settingsTip',
          'الإملاء على هاتفك لا يدعم اللغة $language. $settingsTip',
        ),
        'installed_alternative' when offer => t(
          'Dictation in $language is not ready on this phone.',
          'الإملاء باللغة $language غير جاهز على هاتفك.',
        ),
        'alternative_not_ready' => t(
          'Masari could not confirm the alternate language is still installed. Tap the microphone to check again, or type your message.',
          'تعذّر على مساري التأكد من أن اللغة البديلة ما زالت مثبّتة. اضغط على الميكروفون للتحقق مجددًا أو اكتب رسالتك.',
        ),
        'audio_failed' => t(
          'Android could not capture audio for dictation. You can still type your message.',
          'تعذّر على أندرويد التقاط الصوت للإملاء. يمكنك كتابة رسالتك.',
        ),
        'busy' => t(
          'Android dictation is busy. You can still type your message.',
          'خدمة الإملاء مشغولة. يمكنك كتابة رسالتك.',
        ),
        'recognition_failed' => t(
          'Dictation stopped after listening started. You can still type your message.',
          'توقف الإملاء بعد بدء الاستماع. يمكنك كتابة رسالتك.',
        ),
        'bridge_unavailable' => t(
          'Masari could not reach its dictation controls. You can still type your message.',
          'تعذّر الوصول إلى أدوات الإملاء في مساري. يمكنك كتابة رسالتك.',
        ),
        'permission_denied' => t(
          'Microphone access is off. You can still type your message.',
          'الوصول إلى الميكروفون غير مسموح. يمكنك كتابة رسالتك.',
        ),
        _ =>
          noTextMessage ??
              t(
                'On-device dictation is unavailable. You can still type your message.',
                'الإملاء على الجهاز غير متاح. يمكنك كتابة رسالتك.',
              ),
      };
      if (!mounted) return;
      _chatMessenger.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            persist: false,
            // Keep the button beside the text unless its label is long.
            actionOverflowThreshold: .5,
            duration: Duration(
              seconds: offer
                  ? 12
                  : result.status.startsWith('language_') ||
                        noTextMessage != null
                  ? 10
                  : 4,
            ),
            action: offer
                ? SnackBarAction(
                    label: t(
                      'Use $shortAlternative',
                      'استخدم $shortAlternative',
                    ),
                    onPressed: () {
                      if (canApply() && !_dictating) {
                        unawaited(
                          _startDictation(installedAlternative: alternativeTag),
                        );
                      }
                    },
                  )
                : null,
          ),
        );
    } finally {
      if (mounted && generation == _dictationGeneration && _dictating) {
        _dictationDraft = null;
        _dictationPreview = null;
        setState(() => _dictating = false);
      }
    }
  }

  Future<void> _ask() async {
    final question = _question.text.trim();
    if (_dictating ||
        _loading ||
        _checkingPrivacy ||
        _historyBusy ||
        question.isEmpty) {
      return;
    }
    final generation = _historyGeneration;
    FocusScope.of(context).unfocus();
    OracleAccountSession? session;
    _checkingPrivacy = true;
    try {
      if (_accountsEnabled) {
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
    if (!_currentHistoryLoad(generation) || _loading || _historyBusy) return;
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
      if (_accountsEnabled) {
        try {
          await _conversations.openForSignedInAccount();
        } on OracleAccountSessionUnavailable {
          // Keep the existing ephemeral chat path when the user is signed out.
        }
      }
      if (_accountsEnabled && _conversations.accountId != null) {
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
        if (_currentHistoryLoad(generation)) {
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
        final currentSession = await stillCurrentSession();
        if (currentSession == null || !_currentHistoryLoad(generation)) return;
        await _conversations.addMessage(id, 'assistant', answer);
        if (_currentHistoryLoad(generation)) {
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
        if (_currentHistoryLoad(generation)) {
          setState(() {
            _history.add((question: question, answer: answer));
            _pendingQuestion = null;
          });
          _question.clear();
          _scrollToBottom();
        }
      }
    } on AiAssistantException catch (error) {
      if (_currentHistoryLoad(generation)) {
        setState(() {
          _pendingQuestion = null;
          _error = _message(error.code);
        });
        _scrollToBottom();
      }
    } catch (_) {
      if (_currentHistoryLoad(generation)) {
        setState(() {
          _pendingQuestion = null;
          _error = t('Unable to connect.', 'تعذّر الاتصال.');
        });
        _scrollToBottom();
      }
    } finally {
      if (_currentHistoryLoad(generation)) {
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
          'Could not reach the Masari server. Check your connection and try again.',
          'تعذّر الاتصال بخادم مساري. تحقق من الإنترنت وحاول مجددًا.',
        );
      case 'invalid_response':
        return t(
          'The Masari server sent an unreadable reply. Try again.',
          'أرسل خادم مساري ردًا غير مفهوم. حاول مجددًا.',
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
          _accountsEnabled
              ? 'Your Masari session expired. Sign in to your account again.'
              : 'Your assistant session has expired or was revoked. Re-pair the device.',
          _accountsEnabled
              ? 'انتهت جلسة مساري. سجّل الدخول إلى حسابك مجددًا.'
              : 'انتهت جلسة المساعد أو أُلغيت. يلزم إعادة ربط الجهاز.',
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

  Widget _historyProgress() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(height: 12),
          Text(
            t('Loading saved chats…', 'جارٍ تحميل الدردشات المحفوظة'),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final visibleHistory = _historyBusy
        ? const <({String question, String answer})>[]
        : _history;
    return Scaffold(
      drawer: _conversationDrawer(),
      onDrawerChanged: (open) {
        if (open) _cancelDictation();
      },
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: Navigator.canPop(context) ? const BackButton() : null,
        title: Text(t('Study assistant', 'المساعد الدراسي')),
        actions: [
          Builder(
            builder: (context) => IconButton(
              tooltip: t('Chats', 'الدردشات'),
              icon: const Icon(Icons.forum_outlined),
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
          IconButton(
            tooltip: t('New chat', 'دردشة جديدة'),
            onPressed: _loading || _historyBusy ? null : _newConversation,
            icon: const Icon(Icons.add_comment_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!_oracleConnected && !_historyBusy)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _accountsEnabled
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
              // Messages appear above the text box instead of covering it.
              child: ScaffoldMessenger(
                key: _chatMessenger,
                child: Scaffold(
                  primary: false,
                  resizeToAvoidBottomInset: false,
                  body: ListView(
                    controller: _chatScrollController,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    children: [
                      if (_historyBusy)
                        SizedBox(height: 172, child: _historyProgress()),
                      if (!_historyBusy &&
                          _history.isEmpty &&
                          _historyUnavailable) ...[
                        Text(
                          t(
                            'Saved chats could not be loaded.',
                            'تعذّر تحميل الدردشات المحفوظة.',
                          ),
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed: _loading
                                ? null
                                : _initializeConversations,
                            child: Text(t('Try again', 'حاول مجددًا')),
                          ),
                        ),
                      ],
                      if (!_historyBusy &&
                          _history.isEmpty &&
                          !_historyUnavailable) ...[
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
                                              () => _question.text =
                                                  suggestion.$2,
                                            ),
                                    ),
                                  )
                                  .toList(),
                        ),
                      ],
                      for (final item in visibleHistory) ...[
                        _chatBubble(text: item.question, fromUser: true),
                        if (item.answer.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          _chatBubble(text: item.answer, fromUser: false),
                        ],
                        const SizedBox(height: 20),
                      ],
                      if (!_historyBusy && _pendingQuestion != null) ...[
                        _chatBubble(text: _pendingQuestion!, fromUser: true),
                        const SizedBox(height: 12),
                      ],
                      if (!_historyBusy && _loading) _typingIndicator(),
                      if (!_historyBusy && _error != null) ...[
                        const SizedBox(height: 8),
                        _chatBubble(
                          text: _error!,
                          fromUser: false,
                          isError: true,
                        ),
                        if (!_accountsEnabled &&
                            _error == _message('sign_in_required'))
                          TextButton.icon(
                            icon: const Icon(Icons.phonelink_lock_outlined),
                            onPressed: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => OracleAiPairingScreen(
                                    arabic: widget.arabic,
                                  ),
                                ),
                              );
                              await _refreshConnection();
                            },
                            label: Text(
                              t('Pair AI device', 'ربط جهاز المساعد'),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            MasariAssistantComposer(
              controller: _question,
              arabic: widget.arabic,
              loading: _loading,
              enabled: !_historyBusy,
              dictating: _dictating,
              dictationPreview: _dictationPreview,
              onDictate: _toggleDictation,
              onSend: _ask,
            ),
          ],
        ),
      ),
    );
  }
}
