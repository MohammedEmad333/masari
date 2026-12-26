import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_controller.dart';
import '../theme/masari_components.dart';
import '../theme/masari_course_colors.dart';
import '../theme/masari_theme.dart';
import '../models/deadline.dart';
import '../navigation/masari_navigation.dart';
import '../services/notification_service.dart';
import '../services/oracle_account_client.dart';
import '../services/oracle_automatic_sync.dart';
import '../services/ics_parser.dart';
import '../services/sync_feedback.dart';
import '../services/deadline_filters.dart';
import '../services/calendar_agenda.dart';
import '../services/manual_task_form.dart';
import '../services/study_insights.dart';
import '../services/pomodoro_clock.dart';
import '../services/pomodoro_session.dart';
import 'pomodoro_dialog.dart';
import 'moodle_calendar_browser.dart';
import '../services/localized_text.dart';
import '../services/moodle_browser_login.dart';
import '../services/moodle_task_link.dart';
import 'local_courses_screen.dart';
import 'task_plans_screen.dart';
import 'oracle_account_screen.dart';
import 'oracle_cloud_backup_screen.dart';
import 'ai_assistant_screen.dart';
import 'masari_study_overview.dart';
import 'masari_task_filter_summary.dart';
import 'masari_agenda_day_header.dart';
import 'masari_more_quick_access.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final OracleAutomaticSync _oracleAutoSync;

  @override
  void initState() {
    super.initState();
    _oracleAutoSync = OracleAutomaticSync(widget.controller);
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onDataChanged);
    unawaited(_oracleAutoSync.initialize());
    unawaited(PomodoroSession.instance.restore());
  }

  void _onDataChanged() => unawaited(_oracleAutoSync.checkForChanges());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _oracleAutoSync.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    _taskSearchController.dispose();
    _oracleAutoSync.dispose();
    widget.controller.removeListener(_onDataChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  int _index = MasariTab.home.index;
  final _taskSearchController = TextEditingController();
  MasariScheduleView _scheduleView = MasariScheduleView.calendar;
  String _searchQuery = '';
  bool _searchOpen = false;
  final _expandedSections = <String>{};
  String? _selectedCourse;
  String _courseCalendarFilter = 'all';
  DateTime _selectedDate = DateTime.now();

  bool get _ar => widget.controller.locale.languageCode == 'ar';
  String t(String en, String ar) => _ar ? ar : en;
  String get _localeName => _ar ? 'ar' : 'en';
  bool get _canSync =>
      widget.controller.calendarConnected || widget.controller.apiConnected;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (!controller.initialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final titles = [
      t('Home', 'الرئيسية'),
      t('Tasks', 'المهام'),
      t('Schedule', 'جدولي'),
      t('Courses', 'المساقات'),
      t('More', 'المزيد'),
    ];

    // Android's back button returns to Home before it leaves the app.
    return PopScope(
      canPop: _index == MasariTab.home.index,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_index == MasariTab.tasks.index && _searchOpen) {
          return _closeSearch();
        }
        setState(() => _index = MasariTab.home.index);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(titles[_index]),
          actions: [
            if (_index == MasariTab.tasks.index)
              IconButton(
                tooltip: _searchOpen
                    ? t('Close search', 'إغلاق البحث')
                    : t('Search tasks', 'البحث في المهام'),
                onPressed: _searchOpen
                    ? _closeSearch
                    : () => setState(() => _searchOpen = true),
                icon: Icon(
                  _searchOpen ? Icons.search_off_rounded : Icons.search_rounded,
                ),
              ),
            IconButton(
              tooltip: t('Sync now', 'مزامنة الآن'),
              onPressed: controller.busy || !_canSync ? null : _sync,
              icon: controller.busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded),
            ),
          ],
        ),
        body: IndexedStack(
          index: _index,
          children: [_home(), _tasks(), _schedule(), _courses(), _more()],
        ),
        bottomNavigationBar: MasariPrimaryNavigation(
          selectedIndex: _index,
          onDestinationSelected: (value) => setState(() => _index = value),
          arabic: _ar,
        ),
      ),
    );
  }

  void _closeSearch() {
    _taskSearchController.clear();
    setState(() {
      _searchOpen = false;
      _searchQuery = '';
    });
  }

  Future<void> _openCloudBackup() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => OracleCloudBackupScreen(
          controller: widget.controller,
          arabic: _ar,
          autoSync: _oracleAutoSync,
        ),
      ),
    );
  }

  Future<void> _openAccount() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            OracleAccountScreen(arabic: _ar, autoSync: _oracleAutoSync),
      ),
    );
  }

  Future<void> _openTaskPlans() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TaskPlansScreen(
          deadlines: widget.controller.allDeadlines,
          completedIds: widget.controller.completedIds,
          arabic: _ar,
        ),
      ),
    );
    if (mounted) _onDataChanged();
  }

  Future<void> _openAiAssistant() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            AiAssistantScreen(arabic: _ar, openAccount: _openAccount),
      ),
    );
  }

  Widget _schedule() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: MasariSchedulePicker(
            value: _scheduleView,
            arabic: _ar,
            onChanged: (value) => setState(() => _scheduleView = value),
          ),
        ),
        Expanded(
          child: _scheduleView == MasariScheduleView.calendar
              ? _calendar()
              : _plan(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: _addTaskButton(),
        ),
      ],
    );
  }

  Future<void> _openCalendarSetup() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _Setup(controller: widget.controller),
      ),
    );
  }

  Future<void> _sync() async {
    final ok = await widget.controller.sync();
    if (!mounted) return;
    String message;
    if (!ok) {
      message = SyncFeedback.errorMessage(
        widget.controller.error ?? t('Sync failed.', 'فشلت المزامنة.'),
        arabic: _ar,
      );
    } else if (widget.controller.reminderSchedulingFailed) {
      message = t(
        'Calendar updated, but reminders could not be scheduled. Use Repair reminders in Settings.',
        'تم تحديث التقويم، لكن تعذّرت جدولة التنبيهات. استخدم إصلاح التنبيهات من الإعدادات.',
      );
    } else if (widget.controller.syncWarning != null) {
      message = t(
        'Some calendars could not sync; saved events were kept.',
        'تعذّرت مزامنة بعض التقويمات، واحتفظنا بالمواعيد المحفوظة.',
      );
    } else {
      message = t('Moodle calendar synced.', 'تمت مزامنة تقويم Moodle.');
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _addManualTask({Deadline? existing}) async {
    final titleController = TextEditingController(text: existing?.title ?? '');
    final notesController = TextEditingController(
      text: existing?.description ?? '',
    );
    DateTime due = existing?.due ?? defaultManualTaskDue(DateTime.now());
    int priority = existing?.priority ?? 1;
    // -2 uses the normal global schedule; -1 disables all alerts.
    int reminderChoice = existing?.reminderMinutesBefore ?? -2;
    bool saving = false;
    String? validationMessage;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            scrollable: true,
            title: Text(
              existing == null
                  ? t('New task', 'مهمة جديدة')
                  : t('Edit task', 'تعديل المهمة'),
            ),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: titleController,
                    enabled: !saving,
                    maxLength: 150,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: t('Task title *', 'عنوان المهمة *'),
                      hintText: t(
                        'e.g. Review chapter 3',
                        'مثلاً: مراجعة الفصل الثالث',
                      ),
                    ),
                  ),
                  TextField(
                    controller: notesController,
                    enabled: !saving,
                    maxLines: 2,
                    maxLength: 500,
                    decoration: InputDecoration(
                      labelText: t('Notes (optional)', 'ملاحظات (اختياري)'),
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    enabled: !saving,
                    leading: const Icon(Icons.event_outlined),
                    title: Text(t('Due date', 'تاريخ الاستحقاق')),
                    subtitle: Text(
                      MaterialLocalizations.of(context).formatMediumDate(due),
                    ),
                    trailing: const Icon(Icons.edit_calendar_outlined),
                    onTap: () async {
                      final selected = await showDatePicker(
                        context: context,
                        initialDate: due,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (selected == null || !context.mounted) return;
                      update(() {
                        due = manualTaskDue(
                          selected,
                          TimeOfDay.fromDateTime(due),
                        );
                        validationMessage = null;
                      });
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    enabled: !saving,
                    leading: const Icon(Icons.access_time_outlined),
                    title: Text(t('Due time', 'وقت الاستحقاق')),
                    subtitle: Text(
                      MaterialLocalizations.of(
                        context,
                      ).formatTimeOfDay(TimeOfDay.fromDateTime(due)),
                    ),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () async {
                      final selected = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.fromDateTime(due),
                      );
                      if (selected == null || !context.mounted) return;
                      update(() {
                        due = manualTaskDue(due, selected);
                        validationMessage = null;
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: priority,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: t('Priority', 'الأولوية'),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 1,
                        child: Text(t('Normal', 'عادية')),
                      ),
                      DropdownMenuItem(
                        value: 2,
                        child: Text(t('High', 'عالية')),
                      ),
                      DropdownMenuItem(
                        value: 3,
                        child: Text(t('Urgent', 'عاجلة')),
                      ),
                    ],
                    onChanged: saving
                        ? null
                        : (value) => update(() => priority = value ?? 1),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue: reminderChoice,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: t('Remind me', 'ذكّرني'),
                      helperText: t(
                        'A reminder can fire before the task is due.',
                        'يمكن إرسال تذكير قبل موعد المهمة.',
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: -2,
                        child: Text(
                          t('Use default reminders', 'التذكيرات الافتراضية'),
                        ),
                      ),
                      DropdownMenuItem(
                        value: -1,
                        child: Text(t('No notifications', 'بدون إشعارات')),
                      ),
                      DropdownMenuItem(
                        value: 5,
                        child: Text(t('5 minutes before', 'قبل 5 دقائق')),
                      ),
                      DropdownMenuItem(
                        value: 15,
                        child: Text(t('15 minutes before', 'قبل 15 دقيقة')),
                      ),
                      DropdownMenuItem(
                        value: 30,
                        child: Text(t('30 minutes before', 'قبل 30 دقيقة')),
                      ),
                      DropdownMenuItem(
                        value: 60,
                        child: Text(t('1 hour before', 'قبل ساعة')),
                      ),
                      DropdownMenuItem(
                        value: 360,
                        child: Text(t('6 hours before', 'قبل 6 ساعات')),
                      ),
                      DropdownMenuItem(
                        value: 1440,
                        child: Text(t('1 day before', 'قبل يوم')),
                      ),
                    ],
                    onChanged: saving
                        ? null
                        : (value) => update(() => reminderChoice = value ?? -2),
                  ),
                  if (validationMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      validationMessage!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: Text(t('Cancel', 'إلغاء')),
              ),
              FilledButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        final title = titleController.text.trim();
                        final validation = validateManualTask(
                          title,
                          due,
                          now: DateTime.now(),
                        );
                        if (validation != null) {
                          update(() {
                            validationMessage =
                                validation ==
                                    ManualTaskValidationError.titleRequired
                                ? t('Enter a task title.', 'اكتب عنوان المهمة.')
                                : t(
                                    'Choose a future date and time.',
                                    'اختر تاريخاً ووقتاً في المستقبل.',
                                  );
                          });
                          return;
                        }
                        update(() {
                          saving = true;
                          validationMessage = null;
                        });
                        try {
                          final uid =
                              existing?.uid ??
                              'manual-${DateTime.now().microsecondsSinceEpoch}';
                          await widget.controller.saveManualDeadline(
                            Deadline(
                              uid: uid,
                              title: title,
                              due: due,
                              description: notesController.text.trim(),
                              priority: priority,
                              reminderMinutesBefore: reminderChoice == -2
                                  ? null
                                  : reminderChoice,
                            ),
                          );
                          if (!dialogContext.mounted) return;
                          Navigator.pop(dialogContext);
                          if (!mounted) return;
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(
                              content: Text(
                                widget.controller.reminderSchedulingFailed
                                    ? t(
                                        'Task saved. Use Repair reminders in Settings.',
                                        'حُفظت المهمة. استخدم إصلاح التنبيهات من الإعدادات.',
                                      )
                                    : t('Task saved.', 'تم حفظ المهمة.'),
                              ),
                            ),
                          );
                        } catch (_) {
                          if (!dialogContext.mounted) return;
                          update(() {
                            saving = false;
                            validationMessage = t(
                              'Could not save the task. Try again.',
                              'تعذّر حفظ المهمة. حاول مجدداً.',
                            );
                          });
                        }
                      },
                icon: saving
                    ? const SizedBox(
                        height: 16,
                        width: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(t('Save task', 'حفظ المهمة')),
              ),
            ],
          ),
        ),
      );
    } finally {
      titleController.dispose();
      notesController.dispose();
    }
  }

  Widget _home() {
    final controller = widget.controller;
    final active = controller.activeDeadlines;
    final upcoming = active.where((d) => !d.isPast).toList();
    upcoming.sort((a, b) => a.due.compareTo(b.due));
    final conflicts = StudyInsights.conflicts(upcoming);
    final totalCount = controller.allDeadlines.length;
    final done = [...controller.completedDeadlines]
      ..sort((a, b) => b.due.compareTo(a.due));
    final now = DateTime.now();
    final weekCount = StudyInsights.dueSoonCount(upcoming, now);
    final dueToday = StudyInsights.forDay(upcoming, now);
    final overdue = StudyInsights.overdue(active, now)
      ..sort((a, b) => b.due.compareTo(a.due));
    VoidCallback? list(String title, List<Deadline> items) =>
        items.isEmpty ? null : () => _showCourse(title, items);
    final completionPercent =
        (StudyInsights.completionRate(done.length, totalCount) * 100).round();

    return RefreshIndicator(
      onRefresh: () => controller.sync(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (!controller.calendarConnected && !controller.apiConnected) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.calendar_month_outlined),
                title: Text(
                  t('Connect your university calendar', 'اربط تقويم جامعتك'),
                ),
                subtitle: Text(
                  t(
                    'Optional. You can manage tasks and study plans without Moodle.',
                    'اختياري؛ يمكنك إدارة المهام والخطط دون ربط Moodle.',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openCalendarSetup,
              ),
            ),
            const SizedBox(height: 12),
          ],
          _HeroCard(
            title: weekCount == 0
                ? t('No deadlines this week', 'لا مواعيد هذا الأسبوع')
                : t(
                    '${CountNoun.deadline.text(weekCount, arabic: false)} this week',
                    '${CountNoun.deadline.text(weekCount, arabic: true)} هذا الأسبوع',
                  ),
            lastSyncText: controller.lastSync == null
                ? null
                : t(
                    'Last synced ${_syncTime(controller.lastSync!)}',
                    'آخر مزامنة ${_syncTime(controller.lastSync!)}',
                  ),
          ),
          if (controller.reminderSchedulingFailed) ...[
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                onTap: _repairReminders,
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(
                  t(
                    'Calendar updated; reminders need repair.',
                    'التقويم محدّث؛ التنبيهات بحاجة إلى إصلاح.',
                  ),
                ),
                subtitle: Text(
                  t('Tap to repair reminders.', 'اضغط لإصلاح التنبيهات.'),
                ),
              ),
            ),
          ],
          if (controller.error != null) ...[
            const SizedBox(height: 12),
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.error_outline_rounded),
                title: Text(
                  SyncFeedback.errorMessage(controller.error!, arabic: _ar),
                ),
                subtitle: Text(
                  SyncFeedback.offlineHint(
                    hasSavedDeadlines: controller.allDeadlines.isNotEmpty,
                    arabic: _ar,
                  ),
                ),
                trailing: IconButton(
                  tooltip: t('Retry synchronization', 'إعادة محاولة المزامنة'),
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: controller.busy ? null : _sync,
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: MasariSectionHeader(
                  title: t('Next tasks', 'المهام التالية'),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _index = MasariTab.tasks.index),
                child: Text(t('All tasks', 'كل المهام')),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (upcoming.isEmpty) ...[
            Text(
              t(
                'Nothing coming up. Add a task to plan ahead.',
                'لا مهام قادمة. أضف مهمة لتخطط مسبقًا.',
              ),
            ),
            const SizedBox(height: 12),
            _addTaskButton(),
            const SizedBox(height: 8),
          ] else
            ...upcoming.take(3).map(_deadlineCard),
          const SizedBox(height: 8),
          MasariSectionHeader(title: t('Study insights', 'إحصائيات الدراسة')),
          const SizedBox(height: 12),
          MasariStudyOverview(
            arabic: _ar,
            completionPercent: completionPercent,
            dueTodayCount: dueToday.length,
            overdueCount: overdue.length,
            conflictCount: conflicts.length,
            onCompleted: list(t('Completed', 'المكتملة'), done),
            onDueToday: list(t('Due today', 'مستحقة اليوم'), dueToday),
            onOverdue: list(t('Overdue', 'مهام متأخرة'), overdue),
            onConflicts: list(
              t('Due at the same time', 'مستحقة في الوقت نفسه'),
              [for (final group in conflicts) ...group],
            ),
          ),
        ],
      ),
    );
  }

  Widget _addTaskButton() {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: _addManualTask,
        icon: const Icon(Icons.add_task_rounded),
        label: Text(t('Add task', 'إضافة مهمة')),
      ),
    );
  }

  Widget _plan() {
    final active = widget.controller.activeDeadlines;
    final now = DateTime.now();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _section(t('Weekly study plan', 'خطة المذاكرة الأسبوعية'), ''),
        const SizedBox(height: 8),
        ...StudyInsights.week(
          active,
          now,
          firstWeekday: _firstWeekday(arabic: _ar),
        ).entries.map((entry) {
          final day = entry.key;
          final tasks = entry.value;
          final isToday = _sameDay(day, now);
          final label = DateFormat(
            _ar ? 'EEEE، d MMMM' : 'EEEE, MMM d',
            _localeName,
          ).format(day);
          void open() => setState(() {
            _selectedDate = day;
            _scheduleView = MasariScheduleView.calendar;
          });
          final icon = Icon(
            isToday ? Icons.today_rounded : Icons.calendar_today_outlined,
          );
          // Free days take one short line, leaving room for busy ones.
          if (tasks.isEmpty) {
            return ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              leading: icon,
              selected: isToday,
              title: Text(label),
              trailing: Text(t('No tasks', 'لا توجد مهام')),
              onTap: open,
            );
          }
          return ListTile(
            leading: icon,
            selected: isToday,
            title: Text(label),
            onTap: open,
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final task in tasks.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: _courseLine(
                      task.course,
                      _own(task.title),
                      style: MasariTheme.taskTitle.copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                if (tasks.length > 3)
                  Text(
                    t('+${tasks.length - 3} more', '+${tasks.length - 3} أخرى'),
                  ),
              ],
            ),
            trailing: Text('${tasks.length}'),
          );
        }),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => PomodoroDialog(arabic: _ar),
          ),
          icon: const Icon(Icons.timer_outlined),
          label: ListenableBuilder(
            listenable: PomodoroSession.instance,
            builder: (context, _) {
              final timer = PomodoroSession.instance;
              if (!timer.running) {
                return Text(t('Pomodoro focus timer', 'مؤقت بومودورو'));
              }
              final left = PomodoroClock.display(timer.left);
              return Text(
                timer.onBreak
                    ? t('Break: $left', 'استراحة: $left')
                    : t('Focus: $left', 'تركيز: $left'),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _tasks() {
    final controller = widget.controller;
    final active = controller.activeDeadlines;
    final courses = active
        .map((d) => d.course)
        .where((c) => c.isNotEmpty)
        .toSet();
    final selectedCourse = validCourseSelection(active, _selectedCourse);
    final deadlines = filterDeadlines(
      active,
      query: _searchQuery,
      course: selectedCourse,
    );
    final completed = filterDeadlines(
      controller.completedDeadlines,
      query: _searchQuery,
      course: selectedCourse,
    );
    final hasFilters = _searchQuery.trim().isNotEmpty || selectedCourse != null;
    // Each task appears once: overdue, today or later.
    final now = DateTime.now();
    final overdue = StudyInsights.overdue(deadlines, now);
    final historical =
        deadlines.where((d) => StudyInsights.isHistory(d, now)).toList()
          ..sort((a, b) => b.due.compareTo(a.due));
    final ahead = deadlines.where((d) => !d.due.isBefore(now)).toList();
    final today = StudyInsights.forDay(ahead, now);
    final upcoming = ahead.where((d) => !_sameDay(d.due, now)).toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (_searchOpen) ...[
          TextField(
            controller: _taskSearchController,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              labelText: t('Search deadlines', 'ابحث عن المهام'),
            ),
            onChanged: (value) => setState(() => _searchQuery = value),
          ),
          const SizedBox(height: 8),
        ],
        if (courses.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text(t('All courses', 'كل المساقات')),
                  selected: selectedCourse == null,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _selectedCourse = null),
                ),
                for (final course in courses.toList()..sort()) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    avatar: MasariCourseDot(
                      color: _courseColors.of(context, course),
                    ),
                    label: Text(_displayCourse(course)),
                    selected: selectedCourse == course,
                    showCheckmark: false,
                    // Tapping the chosen course again shows all of them.
                    onSelected: (selected) => setState(
                      () => _selectedCourse = selected ? course : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (hasFilters)
          MasariTaskFilterSummary(
            arabic: _ar,
            results: deadlines.length + completed.length,
            onReset: () {
              _taskSearchController.clear();
              setState(() {
                _searchQuery = '';
                _selectedCourse = null;
              });
            },
          ),
        _section(t('My tasks today', 'مهامي اليوم'), '${today.length}'),
        const SizedBox(height: 8),
        if (today.isEmpty)
          Text(t('Nothing left for today.', 'لا شيء متبقٍ لليوم.')),
        ...today.map(_deadlineCard),
        if (hasFilters && deadlines.isEmpty && completed.isEmpty)
          _empty(
            Icons.search_off_rounded,
            t('No matching tasks', 'لا توجد مهام مطابقة'),
            t(
              'Try a different search or clear your filters.',
              'جرّب بحثًا آخر أو امسح التصفية.',
            ),
          ),
        if (overdue.isNotEmpty) ...[
          const SizedBox(height: 18),
          _section(
            t('Overdue', 'مهام متأخرة'),
            '${overdue.length}',
            alert: true,
          ),
          const SizedBox(height: 8),
          ..._limitedCards('overdue', overdue, 15),
        ],
        if (historical.isNotEmpty) ...[
          const SizedBox(height: 18),
          _section(
            t('Previous tasks (saved)', 'المهام السابقة المحفوظة'),
            '${historical.length}',
          ),
          const SizedBox(height: 4),
          Text(
            t(
              'Past dates do not confirm whether Moodle accepted a submission.',
              'مرور موعد المهمة لا يؤكد تسليمها أو إغلاق التسليم في Moodle.',
            ),
          ),
          const SizedBox(height: 8),
          ...historical.map(_deadlineCard),
        ],
        const SizedBox(height: 18),
        _section(
          t('Upcoming deadlines', 'المواعيد القادمة'),
          '${upcoming.length}',
        ),
        const SizedBox(height: 8),
        if (upcoming.isEmpty)
          _empty(
            Icons.task_alt_rounded,
            hasFilters
                ? t('No matching upcoming tasks', 'لا توجد مهام قادمة مطابقة')
                : today.isNotEmpty
                ? t('Nothing due after today', 'لا مواعيد بعد اليوم')
                : t('You are all caught up', 'لا توجد مواعيد قادمة'),
            hasFilters
                ? t(
                    'Adjust your search or course filter.',
                    'عدّل البحث أو تصفية المساق.',
                  )
                : _canSync
                ? t(
                    'Pull down to sync your Moodle calendar.',
                    'اسحب للأسفل لمزامنة تقويم Moodle.',
                  )
                : t(
                    'Add a task, or connect your Moodle calendar from Home.',
                    'أضف مهمة، أو اربط تقويم Moodle من الرئيسية.',
                  ),
          )
        else
          ..._limitedCards('upcoming', upcoming, 15),
        if (completed.isNotEmpty) ...[
          const SizedBox(height: 18),
          _section(t('Completed', 'المكتملة'), '${completed.length}'),
          const SizedBox(height: 8),
          ..._limitedCards('completed', completed, 5),
        ],
      ],
    );
    return Column(
      children: [
        Expanded(
          child: _canSync
              ? RefreshIndicator(onRefresh: _sync, child: list)
              : list,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: _addTaskButton(),
        ),
      ],
    );
  }

  Widget _calendar() {
    // Past and completed deadlines stay on their day; only the "next" hint is
    // limited to work that is still ahead.
    final all = widget.controller.allDeadlines;
    final items = deadlinesOnDay(all, _selectedDate);
    final nextAfterSelected = nextDeadlineAfterDay(
      widget.controller.activeDeadlines.where((d) => !d.isPast),
      _selectedDate,
    );
    final now = DateTime.now();
    final isToday = _sameDay(_selectedDate, now);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: _DeadlineCalendar(
              selectedDate: _selectedDate,
              deadlines: all,
              courseColors: _courseColors,
              localeName: _localeName,
              onDateChanged: (value) => setState(() => _selectedDate = value),
            ),
          ),
        ),
        const SizedBox(height: 16),
        MasariAgendaDayHeader(
          dateLabel: DateFormat.yMMMMd(_localeName).format(_selectedDate),
          eventCount: items.length,
          isToday: isToday,
          arabic: _ar,
          onToday: () => setState(() => _selectedDate = DateTime.now()),
        ),
        const SizedBox(height: 8),
        if (items.isEmpty)
          _empty(
            Icons.event_available_outlined,
            t('Nothing due on this day', 'لا يوجد تسليم في هذا اليوم'),
            nextAfterSelected == null
                ? t(
                    'Choose another date to inspect your agenda.',
                    'اختر تاريخًا آخر لعرض المواعيد.',
                  )
                : t(
                    'Next deadline: ${DateFormat.MMMd('en').format(nextAfterSelected.due)}',
                    'الموعد القادم: ${DateFormat.MMMMd('ar').format(nextAfterSelected.due)}',
                  ),
          )
        else
          ...items.map(_deadlineCard),
      ],
    );
  }

  Widget _courses() {
    final extras = widget.controller.additionalCalendarUrls;
    String sourceKey(String url) {
      final hash = url.codeUnits.fold<int>(
        0,
        (value, code) => ((value * 31) + code) & 0x7fffffff,
      );
      return 'feed-${hash.toRadixString(16)}:';
    }

    final sourceKeys = [for (final url in extras) sourceKey(url)];
    String calendarOf(Deadline deadline) {
      for (var index = 0; index < sourceKeys.length; index++) {
        if (deadline.uid.startsWith(sourceKeys[index])) {
          return 'extra-$index';
        }
      }
      return 'primary';
    }

    final colors = _courseColors;
    final selected = _courseCalendarFilter;
    final grouped = <String, List<Deadline>>{};
    for (final deadline in widget.controller.activeDeadlines) {
      if (selected != 'all' && calendarOf(deadline) != selected) continue;
      final course = deadline.course.isEmpty
          ? t('Other', 'أخرى')
          : deadline.course;
      grouped.putIfAbsent(course, () => []).add(deadline);
    }
    final entries = grouped.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.folder_copy_outlined),
            title: Text(t('My study library', 'مكتبتي الدراسية')),
            subtitle: Text(
              t(
                'Organize your own courses, chapters, files and links',
                'نظّم مساقاتك وفصولك وملفاتك وروابطك',
              ),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => LocalCoursesScreen(arabic: _ar),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (extras.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text(t('All calendars', 'كل التقاويم')),
                  selected: _courseCalendarFilter == 'all',
                  onSelected: (_) =>
                      setState(() => _courseCalendarFilter = 'all'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(t('Main calendar', 'التقويم الأساسي')),
                  selected: _courseCalendarFilter == 'primary',
                  onSelected: (_) =>
                      setState(() => _courseCalendarFilter = 'primary'),
                ),
                for (var i = 0; i < extras.length; i++) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(
                      _own(
                        widget.controller.calendarLabels[extras[i]] ??
                            t('Calendar ${i + 2}', 'تقويم ${i + 2}'),
                      ),
                    ),
                    selected: _courseCalendarFilter == 'extra-$i',
                    onSelected: (_) =>
                        setState(() => _courseCalendarFilter = 'extra-$i'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        _section(t('My courses', 'مساقاتي'), '${entries.length}'),
        const SizedBox(height: 8),
        if (entries.isEmpty)
          _empty(
            Icons.school_outlined,
            t('No courses yet', 'لا توجد مساقات بعد'),
            t(
              'Courses appear after the first successful sync.',
              'ستظهر المساقات بعد أول مزامنة ناجحة.',
            ),
          )
        else
          ...entries.map((entry) {
            final upcoming = entry.value.where((d) => !d.isPast).toList()
              ..sort((a, b) => a.due.compareTo(b.due));
            final overdue = entry.value.where((d) => d.isPast).toList()
              ..sort((a, b) => b.due.compareTo(a.due));
            return Padding(
              padding: const EdgeInsets.only(bottom: MasariSpacing.sm),
              child: Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: colors.of(
                      context,
                      entry.value.first.course,
                    ),
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    child: Text(
                      entry.key.isEmpty
                          ? '?'
                          : entry.key.substring(0, 1).toUpperCase(),
                    ),
                  ),
                  title: Text(
                    _displayCourse(entry.key),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    [
                      if (upcoming.isNotEmpty)
                        t(
                          '${upcoming.length} upcoming',
                          'القادمة: ${upcoming.length}',
                        ),
                      if (overdue.isNotEmpty)
                        t(
                          '${overdue.length} overdue',
                          'المتأخرة: ${overdue.length}',
                        ),
                      if (upcoming.isNotEmpty)
                        t(
                          'next: ${_remainingText(upcoming.first)}',
                          'التالي: ${_remainingText(upcoming.first)}',
                        ),
                    ].join(' • '),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () =>
                      _showCourse(entry.key, [...upcoming, ...overdue]),
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _renameCalendarSource(String url) async {
    final field = TextEditingController(
      text: widget.controller.calendarLabels[url] ?? '',
    );
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(t('Rename calendar', 'تسمية التقويم')),
          content: TextField(
            controller: field,
            maxLength: 60,
            autofocus: true,
            decoration: InputDecoration(
              labelText: t('Calendar name', 'اسم التقويم'),
              hintText: t('My second semester', 'الفصل الدراسي الثاني'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, field.text.trim()),
              child: Text(t('Save', 'حفظ')),
            ),
          ],
        ),
      );
      if (!mounted || name == null || name.isEmpty) return;
      await widget.controller.renameCalendarSource(url, name);
    } finally {
      field.dispose();
    }
  }

  Future<void> _removeCalendarSource(String url) async {
    final name =
        widget.controller.calendarLabels[url] ??
        t('Moodle calendar', 'تقويم Moodle');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Remove calendar?', 'حذف التقويم؟')),
        content: Text(
          t(
            '"${_own(name)}" and its deadlines will be removed from this app. You can add its link again later.',
            'سيُحذف "${_own(name)}" ومواعيده من التطبيق. يمكنك إضافة رابطه مجددًا لاحقًا.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('Remove', 'حذف')),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.controller.removeCalendarSource(url);
  }

  Future<void> _addCalendarSource() async {
    final field = TextEditingController();
    try {
      final url = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(t('Add Moodle calendar', 'إضافة تقويم Moodle')),
          content: TextField(
            controller: field,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: t('Private iCalendar URL', 'رابط التقويم الخاص'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, field.text.trim()),
              child: Text(t('Add', 'إضافة')),
            ),
          ],
        ),
      );
      if (url == null || url.isEmpty || !mounted) return;
      try {
        await widget.controller.addCalendarSource(url);
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(t('Invalid calendar URL', 'رابط التقويم غير صالح')),
          ),
        );
      }
    } finally {
      field.dispose();
    }
  }

  Future<void> _repairReminders() async {
    final restored = await widget.controller.repairReminders();
    if (!mounted) return;
    final message = restored
        ? t(
            'Reminders rescheduled. Check Android battery restrictions if alerts remain delayed.',
            'أُعيدت جدولة التنبيهات. افحص قيود البطارية إذا بقيت متأخرة.',
          )
        : switch (widget.controller.reminderRepairFailure) {
            ReminderRepairFailure.permissionDenied => t(
              'Android notification permission is disabled.',
              'صلاحية إشعارات مساري غير مفعّلة في Android.',
            ),
            ReminderRepairFailure.initializationFailed => t(
              'Could not initialize reminders. Check your device timezone and notification settings.',
              'تعذّرت تهيئة التنبيهات. تحقق من المنطقة الزمنية وإعدادات الإشعارات.',
            ),
            ReminderRepairFailure.permissionCheckFailed => t(
              'Could not verify Android notification permission.',
              'تعذّر التحقق من صلاحية إشعارات Android.',
            ),
            ReminderRepairFailure.schedulingFailed => t(
              'Notifications are allowed, but Android could not schedule the reminders. Check alarm and battery restrictions.',
              'الإشعارات مسموحة، لكن Android لم يتمكن من جدولة التنبيهات. تحقق من قيود المنبّهات والبطارية.',
            ),
            null => t('Could not repair reminders.', 'تعذّر إصلاح التنبيهات.'),
          };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _testNotification() async {
    try {
      await NotificationService.showTest(arabic: _ar);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              'Test notification sent. Check your notification shade.',
              'تم إرسال إشعار تجريبي. تحقق من لوحة الإشعارات.',
            ),
          ),
        ),
      );
    } catch (error) {
      debugPrint('Test notification failed: ${error.runtimeType}');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              'Could not send the test notification. Check alarm and notification setup.',
              'تعذّر إرسال الإشعار التجريبي. تحقق من إعدادات الإشعارات والمنبّهات.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _editCalendarUrl() async {
    final current = await widget.controller.calendarUrlForEditing();
    if (!mounted) return;
    final field = TextEditingController(text: current ?? '');
    try {
      final next = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(t('Edit calendar URL', 'تعديل رابط التقويم')),
          content: TextField(
            controller: field,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: t('Private iCalendar URL', 'رابط التقويم الخاص'),
              helperText: t(
                'The old link stays active until the new one is verified.',
                'يبقى الرابط السابق فعّالًا حتى التحقق من الجديد.',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, field.text.trim()),
              child: Text(t('Verify and save', 'تحقق واحفظ')),
            ),
          ],
        ),
      );
      if (next == null || next == current) return;
      final ok = await widget.controller.updateCalendarUrl(next);
      if (!mounted) return;
      final message = ok
          ? t('Calendar URL updated.', 'تم تحديث رابط التقويم.')
          : SyncFeedback.errorMessage(
              widget.controller.error ?? t('Invalid URL', 'رابط غير صالح'),
              arabic: _ar,
            );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      field.dispose();
    }
  }

  Widget _more() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    children: [
      _settingsCard(
        t('Quick access', 'وصول سريع'),
        MasariMoreQuickAccess(
          arabic: _ar,
          masariAccountEnabled: OracleAccountClient.enabled,
          onAccount: _openAccount,
          onBackup: _openCloudBackup,
          onTaskPlans: _openTaskPlans,
          onAssistant: _openAiAssistant,
        ),
      ),
      const SizedBox(height: 12),
      Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: const Icon(Icons.settings_outlined),
          title: Text(t('Settings', 'الإعدادات')),
          subtitle: Text(
            t(
              'Calendars, reminders, theme and language',
              'التقويمات والتنبيهات والسمة واللغة',
            ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _openSettings,
        ),
      ),
    ],
  );

  Future<void> _openSettings() => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      // The page is its own route, so it listens for changes itself.
      builder: (_) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: Text(t('Settings', 'الإعدادات'))),
          body: _settings(),
        ),
      ),
    ),
  );

  Widget _settings() {
    final controller = widget.controller;
    const choices = [72, 48, 24, 6, 1];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _settingsCard(
          t('Appearance', 'المظهر'),
          DropdownButtonFormField<ThemeMode>(
            initialValue: controller.themeMode,
            decoration: InputDecoration(labelText: t('Theme', 'السمة')),
            items: ThemeMode.values
                .map(
                  (mode) => DropdownMenuItem(
                    value: mode,
                    child: Text(switch (mode) {
                      ThemeMode.system => t('System', 'النظام'),
                      ThemeMode.light => t('Light', 'فاتح'),
                      ThemeMode.dark => t('Dark', 'داكن'),
                    }),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) controller.setThemeMode(value);
            },
          ),
        ),
        const SizedBox(height: 12),
        _settingsCard(
          t('Language', 'اللغة'),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'en', label: Text('English')),
              ButtonSegment(value: 'ar', label: Text('العربية')),
            ],
            selected: {controller.locale.languageCode},
            onSelectionChanged: (value) =>
                controller.setLocale(Locale(value.first)),
          ),
        ),
        const SizedBox(height: 12),
        _settingsCard(
          t('Moodle calendar', 'تقويم Moodle'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t(
                  'Your private calendar link is stored securely on this device.',
                  'رابط التقويم الخاص محفوظ بشكل آمن على جهازك.',
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: controller.busy ? null : _openCalendarSetup,
                icon: const Icon(Icons.add_link),
                label: Text(
                  t('Connect or import a calendar', 'ربط تقويم أو استيراده'),
                ),
              ),
              if (controller.calendarConnected) const SizedBox(height: 12),
              if (controller.calendarConnected)
                OutlinedButton.icon(
                  onPressed: controller.busy ? null : _editCalendarUrl,
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: Text(t('Edit calendar URL', 'تعديل رابط التقويم')),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _settingsCard(
          t('Additional calendars', 'التقويمات الإضافية'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t(
                  'Add other Moodle calendar feeds. The links are stored securely.',
                  'أضف تقويمات Moodle أخرى. تُحفظ الروابط بشكل آمن.',
                ),
              ),
              for (final url in controller.additionalCalendarUrls)
                ListTile(
                  leading: const Icon(Icons.event_note_outlined),
                  title: Text(
                    _own(
                      controller.calendarLabels[url] ??
                          t('Moodle calendar', 'تقويم Moodle'),
                    ),
                  ),
                  subtitle: Text(t('Private link saved', 'رابط خاص محفوظ')),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: t('Rename calendar', 'تسمية التقويم'),
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _renameCalendarSource(url),
                      ),
                      IconButton(
                        tooltip: t('Remove calendar', 'حذف التقويم'),
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _removeCalendarSource(url),
                      ),
                    ],
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _addCalendarSource,
                icon: const Icon(Icons.add),
                label: Text(t('Add calendar', 'إضافة تقويم')),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _settingsCard(
          t('Reminder schedule', 'جدول التنبيهات'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: choices.map((hours) {
              final selected = controller.reminderOffsets.contains(hours);
              return FilterChip(
                selected: selected,
                label: Text(_offsetLabel(hours)),
                onSelected: (_) {
                  final values = [...controller.reminderOffsets];
                  selected ? values.remove(hours) : values.add(hours);
                  controller.setReminderOffsets(values);
                },
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: Text(t('Test notification', 'اختبار الإشعار')),
                onTap: _testNotification,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: Text(t('Repair reminders', 'إصلاح التنبيهات')),
                subtitle: Text(
                  t(
                    'Check permissions and reschedule upcoming alerts',
                    'فحص الصلاحيات وإعادة جدولة المواعيد القادمة',
                  ),
                ),
                onTap: _repairReminders,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.sync_rounded),
                title: Text(t('Sync now', 'مزامنة الآن')),
                subtitle: Text(_lastSyncText()),
                onTap: controller.busy || !_canSync ? null : _sync,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (controller.calendarConnected)
          OutlinedButton.icon(
            onPressed: _disconnect,
            icon: const Icon(Icons.link_off_rounded),
            label: Text(t('Disconnect Moodle', 'فصل Moodle')),
          ),
      ],
    );
  }

  MasariCourseColors get _courseColors => MasariCourseColors(
    widget.controller.allDeadlines.map((task) => task.course),
  );

  Widget _courseLine(String course, String text, {TextStyle? style}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      MasariCourseDot(color: _courseColors.of(context, course)),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          // A shortened name then ends in "…" on its own side.
          textDirection: textDirectionOf(text, Directionality.of(context)),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    ],
  );

  Future<void> _toggleCompleted(Deadline deadline) async {
    final messenger = ScaffoldMessenger.of(context);
    final completing = !widget.controller.completedIds.contains(
      deadline.stableKey,
    );
    messenger.hideCurrentSnackBar();
    if (completing) {
      // Tasks and Schedule keep Add task at the bottom; stay above it.
      final aboveButton =
          _index == MasariTab.tasks.index || _index == MasariTab.schedule.index;
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(16, 0, 16, aboveButton ? 76 : 12),
          persist: false,
          content: Text(
            t(
              'Completed: ${_own(deadline.title)}',
              'اكتملت: ${_own(deadline.title)}',
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          action: SnackBarAction(
            label: t('Undo', 'تراجع'),
            onPressed: () {
              if (mounted &&
                  widget.controller.completedIds.contains(deadline.stableKey)) {
                unawaited(_toggleCompleted(deadline));
              }
            },
          ),
        ),
      );
    }
    try {
      await widget.controller.toggleCompleted(deadline);
    } catch (_) {
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            t(
              'Could not save the change. Try again.',
              'تعذّر حفظ التغيير. حاول مجددًا.',
            ),
          ),
        ),
      );
    }
  }

  Widget _deadlineCard(Deadline deadline) {
    final completed = widget.controller.completedIds.contains(
      deadline.stableKey,
    );
    final color = _urgency(deadline);
    final course = _displayCourse(deadline.course);
    final priority = _priorityText(deadline);
    // ListTile limits the height at its end, which would cut off large text.
    final largeText = MediaQuery.textScalerOf(context).scale(10) > 13;
    final timeLeft = Text(
      completed ? t('Done', 'مكتملة') : _remainingText(deadline),
      textAlign: largeText ? TextAlign.start : TextAlign.center,
      style: TextStyle(
        color: completed
            ? Theme.of(context).colorScheme.onSurfaceVariant
            : color,
        fontWeight: FontWeight.w800,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: MasariSpacing.sm),
      child: Card(
        child: ListTile(
          contentPadding: const EdgeInsetsDirectional.fromSTEB(4, 6, 16, 6),
          horizontalTitleGap: 4,
          leading: Checkbox(
            value: completed,
            shape: const CircleBorder(),
            side: BorderSide(color: color, width: 2),
            activeColor: Theme.of(context).brightness == Brightness.dark
                ? MasariColors.doneDark
                : MasariColors.doneLight,
            semanticLabel: t(
              'Completed: ${deadline.title}',
              'مكتملة: ${deadline.title}',
            ),
            onChanged: (_) => _toggleCompleted(deadline),
          ),
          title: Text(
            _own(deadline.title),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MasariTheme.taskTitle.copyWith(
              decoration: completed ? TextDecoration.lineThrough : null,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (course.isNotEmpty) _courseLine(deadline.course, course),
                const SizedBox(height: 2),
                Text(_formatDue(deadline.due)),
                if (largeText) timeLeft,
                if (priority != null) ...[
                  const SizedBox(height: 2),
                  _priorityLabel(deadline, priority),
                ],
              ],
            ),
          ),
          // Long Arabic durations wrap instead of squeezing the title.
          trailing: largeText
              ? null
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .26,
                  ),
                  child: timeLeft,
                ),
          onTap: () => _showDeadline(deadline),
        ),
      ),
    );
  }

  Widget _section(String title, String count, {bool alert = false}) =>
      MasariSectionHeader(title: title, count: count, alert: alert);

  Widget _empty(IconData icon, String title, String subtitle) =>
      MasariEmptyState(icon: icon, title: title, description: subtitle);

  Widget _settingsCard(String title, Widget child) =>
      MasariSettingsSection(title: title, child: child);

  String _offsetLabel(int hours) {
    return hours % 24 == 0
        ? CountNoun.day.text(hours ~/ 24, arabic: _ar)
        : CountNoun.hour.text(hours, arabic: _ar);
  }

  String _lastSyncText() {
    final value = widget.controller.lastSync;
    if (value == null) return t('Not synced yet', 'لم تتم المزامنة بعد');
    return t(
      'Last sync: ${_syncTime(value)}',
      'آخر مزامنة: ${_syncTime(value)}',
    );
  }

  /// The date is needed whenever the last sync was not today.
  String _syncTime(DateTime value) {
    final format = _sameDay(value, DateTime.now())
        ? DateFormat.jm(_localeName)
        : DateFormat(_ar ? 'd MMMM، h:mm a' : 'MMM d, h:mm a', _localeName);
    return format.format(value);
  }

  String? _priorityText(Deadline deadline) => switch (deadline.priority) {
    2 => t('High priority', 'أولوية عالية'),
    >= 3 => t('Urgent', 'عاجلة'),
    _ => null,
  };

  Widget _priorityLabel(Deadline deadline, String text) {
    final scheme = Theme.of(context).colorScheme;
    final color = deadline.priority >= 3 ? scheme.error : scheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.flag_rounded, size: 16, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  /// A long section starts short, but every task stays reachable.
  List<Widget> _limitedCards(String section, List<Deadline> items, int limit) {
    final expanded = _expandedSections.contains(section);
    return [
      ...(expanded ? items : items.take(limit)).map(_deadlineCard),
      if (items.length > limit)
        TextButton(
          onPressed: () => setState(
            () => expanded
                ? _expandedSections.remove(section)
                : _expandedSections.add(section),
          ),
          child: Text(
            expanded
                ? t('Show fewer', 'عرض أقل')
                : t('Show all ${items.length}', 'عرض الكل (${items.length})'),
          ),
        ),
    ];
  }

  String _beforeText(int minutes) {
    final (noun, count) = switch (minutes) {
      _ when minutes % 1440 == 0 => (CountNoun.day, minutes ~/ 1440),
      _ when minutes % 60 == 0 => (CountNoun.hour, minutes ~/ 60),
      _ => (CountNoun.minute, minutes),
    };
    return t(
      '${noun.text(count, arabic: false)} before',
      'قبل ${noun.text(count, arabic: true, afterPreposition: true)}',
    );
  }

  String _formatDue(DateTime value) {
    if (_ar) {
      return DateFormat('EEEE، d MMMM • h:mm a', 'ar').format(value);
    }
    return DateFormat('EEE, MMM d • h:mm a', 'en').format(value);
  }

  String _remainingText(Deadline deadline) {
    final difference = deadline.due.difference(DateTime.now());
    if (difference.isNegative) return t('Overdue', 'متأخر');

    final minutes = difference.inMinutes;
    final days = minutes ~/ 1440;
    final hours = (minutes % 1440) ~/ 60;
    final mins = minutes % 60;

    if (_ar) {
      if (days > 0) {
        final text = CountNoun.day.text(days, arabic: true);
        return hours > 0
            ? 'متبقي $text و${CountNoun.hour.text(hours, arabic: true)}'
            : 'متبقي $text';
      }
      if (hours > 0) {
        final text = CountNoun.hour.text(hours, arabic: true);
        return mins > 0
            ? 'متبقي $text و${CountNoun.minute.text(mins, arabic: true)}'
            : 'متبقي $text';
      }
      return 'متبقي ${CountNoun.minute.text(mins, arabic: true)}';
    }

    if (days > 0) return '${days}d${hours > 0 ? ' ${hours}h' : ''} left';
    if (hours > 0) return '${hours}h${mins > 0 ? ' ${mins}m' : ''} left';
    return '${mins}m left';
  }

  String _own(String text) => ownText(text, arabic: _ar);

  String _displayCourse(String value) =>
      _own(value.replaceAll('_', ' — ').trim());

  Color _urgency(Deadline deadline) {
    final hours = deadline.hoursRemaining;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (hours < 24) {
      return dark ? MasariColors.dueTodayDark : MasariColors.dueTodayLight;
    }
    if (hours < 72) {
      return dark ? MasariColors.dueSoonDark : MasariColors.dueSoonLight;
    }
    if (hours < 168) {
      return dark
          ? MasariColors.dueThisWeekDark
          : MasariColors.dueThisWeekLight;
    }
    return Theme.of(context).colorScheme.primary;
  }

  Future<void> _showDeadline(Deadline deadline) async {
    final isManual = widget.controller.manualDeadlines.any(
      (task) => task.stableKey == deadline.stableKey,
    );
    final direct = MoodleTaskLink.resolve(
      deadline,
      others: widget.controller.allDeadlines,
    );
    final link = direct ?? MoodleTaskLink.calendarDay(deadline);
    final priority = _priorityText(deadline);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _own(deadline.title),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 10),
                        if (deadline.course.isNotEmpty)
                          _courseLine(
                            deadline.course,
                            _displayCourse(deadline.course),
                          ),
                        Text(_formatDue(deadline.due)),
                        if (priority != null) ...[
                          const SizedBox(height: 4),
                          _priorityLabel(deadline, priority),
                        ],
                        if (link != null) ...[
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              final opened = await launchUrl(
                                link,
                                mode: LaunchMode.externalApplication,
                              );
                              if (!opened && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      t(
                                        'Could not open Moodle link',
                                        'تعذر فتح رابط Moodle',
                                      ),
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.open_in_new_rounded),
                            label: Text(t('Open in Moodle', 'افتح في Moodle')),
                          ),
                          const SizedBox(height: 6),
                          TextButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: '$link'),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    t('Link copied', 'تم نسخ الرابط'),
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded),
                            label: Text(t('Copy link', 'نسخ الرابط')),
                          ),
                          if (direct == null)
                            Text(
                              t(
                                'Opens the due date in your Moodle calendar. Tap the task there to reach its page.',
                                'يفتح يوم التسليم في تقويم Moodle، ومنه تنتقل إلى صفحة الواجب.',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                        if (deadline.description.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(_own(MoodleTaskLink.tidy(deadline.description))),
                        ],
                        const SizedBox(height: 12),
                        if (isManual) ...[
                          Text(
                            t('Reminder', 'التذكير'),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            deadline.reminderMinutesBefore == null
                                ? t('Default reminders', 'التذكيرات الافتراضية')
                                : deadline.reminderMinutesBefore == -1
                                ? t('No notifications', 'بدون إشعارات')
                                : _beforeText(deadline.reminderMinutesBefore!),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(context);
                              if (mounted) _addManualTask(existing: deadline);
                            },
                            icon: const Icon(Icons.edit_outlined),
                            label: Text(t('Edit task', 'تعديل المهمة')),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              Navigator.pop(context);
                              if (!mounted) return;
                              final confirmed = await showDialog<bool>(
                                context: this.context,
                                builder: (dialogContext) => AlertDialog(
                                  title: Text(t('Delete task?', 'حذف المهمة؟')),
                                  content: Text(
                                    t(
                                      'This task will be removed from this device.',
                                      'سيتم حذف هذه المهمة من الجهاز.',
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, false),
                                      child: Text(t('Cancel', 'إلغاء')),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, true),
                                      child: Text(t('Delete', 'حذف')),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed == true) {
                                await widget.controller.deleteManualDeadline(
                                  deadline,
                                );
                              }
                            },
                            icon: const Icon(Icons.delete_outline),
                            label: Text(t('Delete task', 'حذف المهمة')),
                          ),
                        ] else ...[
                          Text(t('Task reminders', 'تذكيرات المهمة')),
                          Wrap(
                            spacing: 8,
                            children: [1, 6, 24, 48, 72].map((hours) {
                              final specific = widget
                                  .controller
                                  .taskReminderOffsets[deadline.stableKey];
                              final selected =
                                  (specific ??
                                          widget.controller.reminderOffsets)
                                      .contains(hours);
                              return FilterChip(
                                label: Text(_offsetLabel(hours)),
                                selected: selected,
                                onSelected: (checked) async {
                                  final values = [
                                    ...(specific ??
                                        widget.controller.reminderOffsets),
                                  ];
                                  if (checked) {
                                    values.add(hours);
                                  } else {
                                    values.remove(hours);
                                  }
                                  await widget.controller
                                      .setTaskReminderOffsets(deadline, values);
                                  if (context.mounted) update(() {});
                                },
                              );
                            }).toList(),
                          ),
                          TextButton(
                            onPressed: () async {
                              await widget.controller.setTaskReminderOffsets(
                                deadline,
                                null,
                              );
                              if (context.mounted) update(() {});
                            },
                            child: Text(
                              t(
                                'Use global reminders',
                                'استخدام التذكيرات العامة',
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      unawaited(_toggleCompleted(deadline));
                    },
                    icon: Icon(
                      widget.controller.completedIds.contains(
                            deadline.stableKey,
                          )
                          ? Icons.undo_rounded
                          : Icons.check_rounded,
                    ),
                    label: Text(
                      widget.controller.completedIds.contains(
                            deadline.stableKey,
                          )
                          ? t('Mark active', 'إرجاعه نشطًا')
                          : t('Mark completed', 'تحديد كمكتمل'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showCourse(String course, List<Deadline> deadlines) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _displayCourse(course),
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              Flexible(
                // The sheet is its own route, so it listens for changes itself.
                child: ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) => ListView(
                    shrinkWrap: true,
                    children: deadlines.map(_deadlineCard).toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Disconnect Moodle?', 'فصل Moodle؟')),
        content: Text(
          t(
            'This removes the private calendar URL and cached deadline data from this app.',
            'سيؤدي هذا إلى حذف رابط التقويم الخاص والبيانات المخزنة من التطبيق.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Disconnect', 'فصل')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.disconnect();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() => _index = MasariTab.home.index);
    }
  }
}

class _Setup extends StatefulWidget {
  const _Setup({required this.controller});
  final AppController controller;

  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  final _url = TextEditingController();
  final _server = TextEditingController();

  bool get _ar => widget.controller.locale.languageCode == 'ar';
  String t(String en, String ar) => _ar ? ar : en;

  @override
  void dispose() {
    _url.dispose();
    _server.dispose();
    super.dispose();
  }

  Future<void> _getCalendarFromLogin() async {
    if (MoodleBrowserLogin.universityLoginUrl(_server.text) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              'Enter the Moodle site HTTPS address (not the calendar token).',
              'أدخل رابط موقع Moodle الآمن، وليس رابط التقويم.',
            ),
          ),
        ),
      );
      return;
    }
    final url = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            MoodleCalendarBrowser(server: _server.text.trim(), arabic: _ar),
      ),
    );
    if (!mounted || url == null) return;
    _url.text = url;
    final saved = await widget.controller.connect(url);
    if (saved && mounted) {
      Navigator.of(context).pop();
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _importDownloadedIcs() async {
    try {
      final selected = await FilePicker.pickFiles();
      if (selected.isEmpty) return;
      final picked = selected.first;
      if (picked.path == null || !picked.name.toLowerCase().endsWith('.ics')) {
        throw const FormatException('Choose an .ics calendar file.');
      }
      final file = File(picked.path!);
      if (await file.length() > 2 * 1024 * 1024) {
        throw const FormatException('Calendar file is too large.');
      }
      final contents = utf8
          .decode(await file.readAsBytes(), allowMalformed: true)
          .replaceFirst('\uFEFF', '')
          .trim();
      if (!contents.startsWith('BEGIN:VCALENDAR') ||
          !contents.endsWith('END:VCALENDAR')) {
        throw const FormatException('Not a complete iCalendar file.');
      }
      final deadlines = IcsParser.parse(contents);
      if (deadlines.isEmpty) {
        throw const FormatException('No importable deadlines found.');
      }
      await widget.controller.importSessionDeadlines(deadlines);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              'Invalid ICS file or no deadlines found.',
              'ملف ICS غير صالح أو لا يحتوي على مواعيد.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(t('Masari', 'مساري')),
        actions: [
          TextButton(
            onPressed: () =>
                widget.controller.setLocale(Locale(_ar ? 'en' : 'ar')),
            child: Text(_ar ? 'EN' : 'العربية'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Icon(
            Icons.event_available_rounded,
            size: 64,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            t('Connect your Moodle calendar', 'اربط تقويم Moodle'),
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          Text(
            t(
              'Open Moodle Calendar, choose Export calendar, then Get calendar URL. Paste the subscription link below.',
              'افتح تقويم Moodle، اختر تصدير التقويم ثم الحصول على رابط التقويم، والصقه أدناه.',
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: t('Moodle calendar URL', 'رابط تقويم Moodle'),
              prefixIcon: const Icon(Icons.link_rounded),
              suffixIcon: IconButton(
                tooltip: t('Paste', 'لصق'),
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  if (data?.text != null) _url.text = data!.text!.trim();
                },
                icon: const Icon(Icons.content_paste_rounded),
              ),
            ),
          ),
          if (widget.controller.error != null) ...[
            const SizedBox(height: 10),
            Text(
              SyncFeedback.errorMessage(widget.controller.error!, arabic: _ar),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: widget.controller.busy
                ? null
                : () async {
                    final ok = await widget.controller.connect(_url.text);
                    if (!context.mounted) return;
                    if (ok) {
                      Navigator.of(context).pop();
                    } else {
                      setState(() {});
                    }
                  },
            icon: widget.controller.busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.lock_open_rounded),
            label: Text(t('Connect this link', 'ربط هذا الرابط')),
          ),
          const SizedBox(height: 24),
          Text(
            t(
              'Or connect using university sign-in',
              'أو اربط عبر دخول الجامعة',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _server,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: t(
                'University Moodle HTTPS site',
                'موقع Moodle الجامعي HTTPS',
              ),
              hintText: 'https://moodle.university.edu',
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: widget.controller.busy ? null : _getCalendarFromLogin,
            icon: const Icon(Icons.login_rounded),
            label: Text(
              t(
                'Sign in and fetch calendar link',
                'تسجيل الدخول وجلب رابط التقويم',
              ),
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: widget.controller.busy ? null : _importDownloadedIcs,
            icon: const Icon(Icons.upload_file_outlined),
            label: Text(
              t('Import a downloaded .ics file', 'استيراد ملف ICS تم تنزيله'),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            t(
              'Imported deadlines are stored locally and do not auto-refresh.',
              'الاستيراد يحفظ المواعيد على جهازك، ولا يحدّثها تلقائيًا.',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.title, required this.lastSyncText});

  final String title;
  final String? lastSyncText;

  @override
  Widget build(BuildContext context) {
    const start = MasariColors.primary;
    const end = MasariColors.navy;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [start, end]),
        borderRadius: BorderRadius.circular(MasariRadii.lg),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
            if (lastSyncText != null) ...[
              const SizedBox(height: 6),
              Text(
                lastSyncText!,
                style: TextStyle(color: Colors.white.withValues(alpha: .78)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Calendar and Week start on the same day.
int _firstWeekday({required bool arabic}) =>
    arabic ? DateTime.saturday : DateTime.sunday;

class _DeadlineCalendar extends StatelessWidget {
  const _DeadlineCalendar({
    required this.selectedDate,
    required this.deadlines,
    required this.courseColors,
    required this.localeName,
    required this.onDateChanged,
  });

  final DateTime selectedDate;
  final List<Deadline> deadlines;
  final MasariCourseColors courseColors;
  final String localeName;
  final ValueChanged<DateTime> onDateChanged;

  bool get isArabic => localeName == 'ar';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final monthStart = DateTime(selectedDate.year, selectedDate.month, 1);
    final daysInMonth = DateTime(
      selectedDate.year,
      selectedDate.month + 1,
      0,
    ).day;
    final offset =
        (monthStart.weekday - _firstWeekday(arabic: isArabic) + 7) % 7;
    final cellCount = ((offset + daysInMonth + 6) ~/ 7) * 7;
    final weekdays = isArabic
        ? const ['سبت', 'أحد', 'اثن', 'ثلا', 'أرب', 'خمي', 'جمع']
        : const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: isArabic ? 'الشهر السابق' : 'Previous month',
              onPressed: () => _moveMonth(-1),
              // Chevrons mirror themselves in right-to-left layouts.
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Text(
                DateFormat.yMMMM(localeName).format(selectedDate),
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              tooltip: isArabic ? 'الشهر التالي' : 'Next month',
              onPressed: () => _moveMonth(1),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: weekdays
              .map(
                (label) => Expanded(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 6),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: 0.82,
          ),
          itemCount: cellCount,
          itemBuilder: (context, index) {
            final day = index - offset + 1;
            if (day < 1 || day > daysInMonth) return const SizedBox.shrink();

            final date = DateTime(selectedDate.year, selectedDate.month, day);
            final selected = _sameDay(date, selectedDate);
            final today = _sameDay(date, DateTime.now());
            final events = deadlines
                .where((deadline) => _sameDay(deadline.due, date))
                .toList();
            final eventCount = events.length;
            // One dot per course first, so a busy course cannot hide others.
            final courses = {for (final event in events) event.course};
            final markers = [
              ...courses,
              for (var i = courses.length; i < eventCount; i++)
                events.first.course,
            ].take(3);

            return Semantics(
              button: true,
              selected: selected,
              label: eventCount == 0
                  ? DateFormat.yMMMMd(localeName).format(date)
                  : '${DateFormat.yMMMMd(localeName).format(date)}, $eventCount ${isArabic ? 'أحداث' : 'events'}',
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => onDateChanged(date),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected ? scheme.primary : Colors.transparent,
                          border: today && !selected
                              ? Border.all(color: scheme.primary, width: 1.4)
                              : null,
                        ),
                        child: Text(
                          '$day',
                          style: TextStyle(
                            color: selected
                                ? scheme.onPrimary
                                : scheme.onSurface,
                            fontWeight: selected || today
                                ? FontWeight.w800
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 8,
                        child: markers.isEmpty
                            ? null
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (final course in markers)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 1,
                                      ),
                                      child: MasariCourseDot(
                                        size: 6,
                                        color: courseColors.of(context, course),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  void _moveMonth(int delta) {
    final target = DateTime(selectedDate.year, selectedDate.month + delta, 1);
    final lastDay = DateTime(target.year, target.month + 1, 0).day;
    final day = selectedDate.day > lastDay ? lastDay : selectedDate.day;
    onDateChanged(DateTime(target.year, target.month, day));
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
