// «الطوابير» — download queues with schedules, concurrency limits and
// finish actions, backed by the engine's existing queue bridge API.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/api.dart';
import '../bridge/dto.dart';
import '../data/downloads_controller.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';
import '../utils/queue_format.dart';

/// Thin seam over the bridge queue calls so the screen can be widget-tested
/// with a fake implementation.
class QueuesApi {
  const QueuesApi();

  Future<List<BridgeQueue>> list() => bridgeQueueList();
  Future<void> create({
    required String name,
    required int maxConcurrent,
    required BridgeSchedule schedule,
    required String finishAction,
    required bool startOnStartup,
  }) =>
      bridgeQueueCreate(
        name: name,
        maxConcurrent: maxConcurrent,
        schedule: schedule,
        finishAction: finishAction,
        startOnStartup: startOnStartup,
      );
  Future<void> start(String queue) => bridgeQueueStart(queue: queue);
  Future<void> stop(String queue) => bridgeQueueStop(queue: queue);
  Future<void> remove(String queue) => bridgeQueueRemove(queue: queue);
  Future<void> addItem(String queue, String downloadId) =>
      bridgeQueueAdd(queue: queue, downloadId: downloadId);
  Future<void> removeItem(String queue, String downloadId) =>
      bridgeQueueRemoveItem(queue: queue, downloadId: downloadId);
}

class QueuesScreen extends StatefulWidget {
  const QueuesScreen({
    super.key,
    required this.downloads,
    this.api = const QueuesApi(),
    this.embedded = false,
  });

  final DownloadsController downloads;
  final QueuesApi api;

  /// When true the screen is rendered inside [DesktopShell] (no back button,
  /// no wallpaper of its own).
  final bool embedded;

  @override
  State<QueuesScreen> createState() => _QueuesScreenState();
}

class _QueuesScreenState extends State<QueuesScreen> {
  List<BridgeQueue> _queues = const <BridgeQueue>[];
  bool _loading = true;
  String? _error;
  Timer? _poll;
  final Set<String> _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(
      const Duration(milliseconds: 1800),
      (_) => _load(silent: true),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    try {
      final list = await widget.api.list();
      if (!mounted) return;
      setState(() {
        _queues = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!silent) _error = describeError(e);
      });
    }
  }

  void _toast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? OdmColors.error : OdmColors.success,
      ),
    );
  }

  Future<void> _run(
    String queueKey,
    Future<void> Function() action, {
    String? success,
    bool refreshDownloads = false,
  }) async {
    if (_busy.contains(queueKey)) return;
    setState(() => _busy.add(queueKey));
    try {
      await action();
      if (refreshDownloads) {
        try {
          await widget.downloads.refresh();
        } catch (_) {}
      }
      await _load(silent: true);
      if (success != null) _toast(success);
    } catch (e) {
      _toast(describeError(e), isError: true);
    } finally {
      if (mounted) setState(() => _busy.remove(queueKey));
    }
  }

  Future<void> _createQueue() async {
    final draft = await showModalBottomSheet<_QueueDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: OdmGlass.scrimFor(Theme.of(context).brightness),
      builder: (_) => const _QueueEditorSheet(),
    );
    if (draft == null) return;
    await _run(
      'create',
      () => widget.api.create(
        name: draft.name,
        maxConcurrent: draft.maxConcurrent,
        schedule: draft.schedule,
        finishAction: draft.finishAction,
        startOnStartup: draft.startOnStartup,
      ),
      success: context.s.t('queue_created'),
    );
  }

  Future<void> _addItem(BridgeQueue queue) async {
    final existing = queue.items.map((i) => i.downloadId).toSet();
    final available = widget.downloads.downloads
        .where((d) => !existing.contains(d.id))
        .where((d) => d.status != 'completed')
        .toList();
    if (available.isEmpty) {
      _toast(
        context.s.t('queue_no_candidates'),
        isError: true,
      );
      return;
    }
    final picked = await showModalBottomSheet<BridgeDownload>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: OdmGlass.scrimFor(Theme.of(context).brightness),
      builder: (_) => _PickDownloadSheet(downloads: available),
    );
    if (picked == null) return;
    await _run(
      'q-${queue.id}',
      () => widget.api.addItem(queue.id.toString(), picked.id),
      success: context.s.t('queue_item_added'),
    );
  }

  Future<void> _removeItem(BridgeQueue queue, BridgeQueueItem item) async {
    await _run(
      'q-${queue.id}',
      () => widget.api.removeItem(queue.id.toString(), item.downloadId),
    );
  }

  Future<void> _deleteQueue(BridgeQueue queue) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final text = dialogContext.odmText;
        return AlertDialog(
          title: Text(dialogContext.s.t('queue_delete_title'), style: text.titleMedium),
          content: Text(
            dialogContext.s.t('queue_delete_body', <Object?>[queue.name]),
            style: text.bodyMedium,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(dialogContext.s.t('cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: OdmColors.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(dialogContext.s.t('delete')),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;
    await _run(
      'q-${queue.id}',
      () => widget.api.remove(queue.id.toString()),
      success: context.s.t('queue_deleted'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final text = context.odmText;
    final content = SafeArea(
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(
              children: <Widget>[
                if (!widget.embedded) ...<Widget>[
                  OdmGlassSurface(
                    level: OdmGlassLevel.subtle,
                    borderRadius: OdmShapes.pill,
                    child: IconButton(
                      tooltip: context.s.t('back'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_forward_rounded),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(context.s.t('queues_title'), style: text.headlineSmall),
                          Text(
                            context.s.t('queues_sub'),
                            style: text.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    OdmGlassSurface(
                      level: OdmGlassLevel.subtle,
                      borderRadius: OdmShapes.pill,
                      child: IconButton(
                        tooltip: context.s.t('refresh'),
                        onPressed: () => _load(),
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: _buildBody(text, isDark)),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createQueue,
        backgroundColor: OdmColors.accentBlue,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(
          context.s.t('queue_new'),
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: widget.embedded
          ? content
          : OdmWallpaper(
              intensity: isDark ? 1.0 : 0.7,
              child: content,
            ),
    );
  }

  Widget _buildBody(TextTheme text, bool isDark) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _queues.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.layers_clear_rounded, size: 42),
              const SizedBox(height: 10),
              Text(context.s.t('queues_load_failed'), style: text.titleMedium),
              const SizedBox(height: 6),
              Text(_error!, textAlign: TextAlign.center, style: text.bodySmall),
              const SizedBox(height: 14),
              FilledButton(onPressed: () => _load(), child: Text(context.s.t('retry'))),
            ],
          ),
        ),
      );
    }
    if (_queues.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.playlist_play_rounded,
                size: 56,
                color: OdmColors.accentCyan.withValues(alpha: 0.8),
              ),
              const SizedBox(height: 12),
              Text(context.s.t('queues_empty'), style: text.titleMedium),
              const SizedBox(height: 6),
              Text(
                context.s.t('queues_empty_sub'),
                textAlign: TextAlign.center,
                style: text.bodySmall,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _createQueue,
                icon: const Icon(Icons.add_rounded),
                label: Text(context.s.t('create_queue')),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
      itemCount: _queues.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, i) => _QueueCard(
        queue: _queues[i],
        busy: _busy.contains('q-${_queues[i].id}'),
        onStart: () => _run(
          'q-${_queues[i].id}',
          () => widget.api.start(_queues[i].id.toString()),
          refreshDownloads: true,
          success: context.s.t('queue_started'),
        ),
        onStop: () => _run(
          'q-${_queues[i].id}',
          () => widget.api.stop(_queues[i].id.toString()),
          refreshDownloads: true,
          success: context.s.t('queue_paused'),
        ),
        onAdd: () => _addItem(_queues[i]),
        onDelete: () => _deleteQueue(_queues[i]),
        onRemoveItem: (item) => _removeItem(_queues[i], item),
      ),
    );
  }
}

class _QueueCard extends StatelessWidget {
  const _QueueCard({
    required this.queue,
    required this.busy,
    required this.onStart,
    required this.onStop,
    required this.onAdd,
    required this.onDelete,
    required this.onRemoveItem,
  });

  final BridgeQueue queue;
  final bool busy;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onAdd;
  final VoidCallback onDelete;
  final ValueChanged<BridgeQueueItem> onRemoveItem;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final items = queue.items;
    final doneCount = items.where((i) => i.downloadStatus == 'completed').length;
    return OdmGlassSurface(
      level: OdmGlassLevel.regular,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: OdmShapes.md,
                  color: OdmColors.accentBlue.withValues(alpha: 0.18),
                  border: Border.all(
                    color: OdmColors.accentBlue.withValues(alpha: 0.45),
                  ),
                ),
                child: Icon(
                  Icons.playlist_play_rounded,
                  color: OdmColors.accentBlue,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      queue.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: <Widget>[
                        _Badge(
                          icon: Icons.schedule_rounded,
                          label: formatSchedule(queue.schedule, context.s),
                          color: OdmColors.accentText(context.isDark),
                        ),
                        _Badge(
                          icon: Icons.layers_rounded,
                          label: context.s.t('queue_together', <Object?>[localizeDigits('${queue.maxConcurrent}')]),
                          color: OdmColors.accentBlue,
                        ),
                        if (queue.startOnStartup)
                          _Badge(
                            icon: Icons.power_settings_new_rounded,
                            label: context.s.t('queue_startup'),
                            color: OdmColors.accentViolet,
                          ),
                        if (queue.finishAction != 'none')
                          _Badge(
                            icon: Icons.flag_rounded,
                            label: finishActionLabel(queue.finishAction, context.s),
                            color: OdmColors.warning,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: context.s.t('queue_delete_title'),
                onPressed: busy ? null : onDelete,
                icon: const Icon(Icons.delete_outline_rounded),
                color: OdmColors.error,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  context.s.t('queue_items_summary', <Object?>[localizeDigits('${items.length}'), localizeDigits('$doneCount')]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall,
                ),
              ),
              const SizedBox(width: 6),
              if (busy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else ...<Widget>[
                _MiniButton(
                  icon: Icons.play_arrow_rounded,
                  label: context.s.t('queue_start'),
                  color: OdmColors.success,
                  onTap: onStart,
                ),
                const SizedBox(width: 8),
                _MiniButton(
                  icon: Icons.pause_rounded,
                  label: context.s.t('queue_pause'),
                  color: OdmColors.warning,
                  onTap: onStop,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          if (items.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: OdmShapes.md,
                color: (isDark ? Colors.white : Colors.black)
                    .withValues(alpha: isDark ? 0.04 : 0.035),
              ),
              child: Text(
                context.s.t('queue_empty_items'),
                style: text.labelSmall,
              ),
            )
          else
            for (final item in items) ...<Widget>[
              _ItemRow(
                item: item,
                onRemove: busy ? null : () => onRemoveItem(item),
              ),
              const SizedBox(height: 6),
            ],
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _MiniButton(
              icon: Icons.add_rounded,
              label: context.s.t('queue_add_item'),
              color: OdmColors.accentText(context.isDark),
              onTap: busy ? null : onAdd,
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.onRemove});
  final BridgeQueueItem item;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final color = OdmColors.forStatus(item.downloadStatus ?? 'failed');
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(10, 7, 4, 7),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.md,
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.fileName ?? item.downloadId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: text.labelMedium,
                ),
                Text(
                  queueItemStatusLabel(item.downloadStatus, context.s),
                  style: text.labelSmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: context.s.t('queue_remove_item_tip'),
            visualDensity: VisualDensity.compact,
            onPressed: onRemove,
            icon: Icon(Icons.close_rounded, size: 18, color: OdmColors.error.withValues(alpha: 0.85)),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.pill,
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: text.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.pill,
          color: color.withValues(alpha: enabled ? 0.16 : 0.07),
          border: Border.all(
            color: color.withValues(alpha: enabled ? 0.45 : 0.2),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 16, color: enabled ? color : color.withValues(alpha: 0.4)),
            const SizedBox(width: 4),
            Text(
              label,
              style: text.labelSmall?.copyWith(
                color: enabled ? color : color.withValues(alpha: 0.4),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QueueDraft {
  const _QueueDraft({
    required this.name,
    required this.maxConcurrent,
    required this.schedule,
    required this.finishAction,
    required this.startOnStartup,
  });
  final String name;
  final int maxConcurrent;
  final BridgeSchedule schedule;
  final String finishAction;
  final bool startOnStartup;
}

class _QueueEditorSheet extends StatefulWidget {
  const _QueueEditorSheet();

  @override
  State<_QueueEditorSheet> createState() => _QueueEditorSheetState();
}

class _QueueEditorSheetState extends State<_QueueEditorSheet> {
  final TextEditingController _name = TextEditingController();
  int _maxConcurrent = 2;
  String _scheduleKind = 'immediate';
  int _hour = 2;
  int _minute = 0;
  DateTime _onceAt = DateTime.now().add(const Duration(hours: 1));
  String _finishAction = 'none';
  bool _startOnStartup = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour, minute: _minute),
    );
    if (picked != null) {
      setState(() {
        _hour = picked.hour;
        _minute = picked.minute;
      });
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _onceAt.isBefore(now) ? now : _onceAt,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        _onceAt = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _onceAt.hour,
          _onceAt.minute,
        );
      });
    }
  }

  Future<void> _pickOnceTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _onceAt.hour, minute: _onceAt.minute),
    );
    if (picked != null) {
      setState(() {
        _onceAt = DateTime(
          _onceAt.year,
          _onceAt.month,
          _onceAt.day,
          picked.hour,
          picked.minute,
        );
      });
    }
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = context.s.t('queue_name_required'));
      return;
    }
    final BridgeSchedule schedule;
    switch (_scheduleKind) {
      case 'daily':
        schedule = BridgeSchedule.daily(hour: _hour, minute: _minute);
      case 'once':
        if (_onceAt.isBefore(DateTime.now())) {
          setState(() => _error = context.s.t('queue_future_required'));
          return;
        }
        schedule = BridgeSchedule.once(
          at: _onceAt.toUtc().toIso8601String(),
        );
      default:
        schedule = const BridgeSchedule.immediate();
    }
    Navigator.of(context).pop(
      _QueueDraft(
        name: name,
        maxConcurrent: _maxConcurrent,
        schedule: schedule,
        finishAction: _finishAction,
        startOnStartup: _startOnStartup,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final insets = MediaQuery.of(context).viewInsets;
    final strings = context.s;
    final finishActions = <(String, String)>[
      ('none', strings.t('finish_none')),
      ('exit_app', strings.t('finish_exit_app')),
      ('sleep', strings.t('finish_sleep')),
      ('hibernate', strings.t('finish_hibernate')),
      ('shutdown', strings.t('finish_shutdown')),
    ];
    final scheduleKinds = <(String, String)>[
      ('immediate', strings.t('sched_immediate')),
      ('daily', strings.t('sched_daily_word')),
      ('once', strings.t('sched_once_word')),
    ];
    const concurrentOptions = <int>[1, 2, 3, 4, 6, 8];
    return Padding(
      padding: EdgeInsets.only(bottom: insets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height - insets.bottom,
        ),
        child: OdmGlassSurface(
          level: OdmGlassLevel.strong,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.35),
                      borderRadius: OdmShapes.pill,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(context.s.t('queue_new'), style: text.titleLarge),
                const SizedBox(height: 12),
                TextField(
                  controller: _name,
                  autofocus: true,
                  style: text.bodyMedium,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: context.s.t('queue_name_hint'),
                    prefixIcon: Icon(Icons.label_outline_rounded),
                  ),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: text.labelSmall?.copyWith(color: OdmColors.error),
                  ),
                ],
                const SizedBox(height: 14),
                Text(context.s.t('queue_schedule_lbl'), style: text.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final (key, label) in scheduleKinds)
                      _SelectChip(
                        label: label,
                        selected: _scheduleKind == key,
                        onTap: () => setState(() => _scheduleKind = key),
                      ),
                  ],
                ),
                if (_scheduleKind == 'daily') ...<Widget>[
                  const SizedBox(height: 10),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      onPressed: _pickTime,
                      icon: const Icon(Icons.schedule_rounded, size: 18),
                      label: Text(context.s.t('queue_time_lbl', <Object?>[formatClock(_hour, _minute)])),
                    ),
                  ),
                ],
                if (_scheduleKind == 'once') ...<Widget>[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: _pickDate,
                        icon: const Icon(Icons.calendar_today_rounded, size: 16),
                        label: Text(
                          '${_onceAt.year}/${twoDigits(_onceAt.month)}/${twoDigits(_onceAt.day)}',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _pickOnceTime,
                        icon: const Icon(Icons.schedule_rounded, size: 16),
                        label: Text(
                          formatClock(_onceAt.hour, _onceAt.minute),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                Text(context.s.t('queue_max_concurrent'), style: text.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final n in concurrentOptions)
                      _SelectChip(
                        label: '$n',
                        selected: _maxConcurrent == n,
                        onTap: () => setState(() => _maxConcurrent = n),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(context.s.t('queue_on_finish'), style: text.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final (key, label) in finishActions)
                      _SelectChip(
                        label: label,
                        selected: _finishAction == key,
                        onTap: () => setState(() => _finishAction = key),
                      ),
                  ],
                ),
                if (_finishAction != 'none' && _finishAction != 'exit_app') ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    context.s.t('queue_finish_note'),
                    style: text.labelSmall,
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        context.s.t('queue_auto_startup'),
                        style: text.bodySmall,
                      ),
                    ),
                    Switch.adaptive(
                      value: _startOnStartup,
                      activeTrackColor: OdmColors.accentBlue,
                      onChanged: (v) => setState(() => _startOnStartup = v),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _submit,
                  icon: const Icon(Icons.check_rounded),
                  label: Text(context.s.t('create_queue')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectChip extends StatelessWidget {
  const _SelectChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final surface = isDark ? Colors.white : Colors.black;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.pill,
          gradient: selected
              ? LinearGradient(colors: OdmColors.accentGradient)
              : null,
          color: selected
              ? null
              : surface.withValues(alpha: isDark ? 0.07 : 0.05),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : surface.withValues(alpha: isDark ? 0.12 : 0.10),
          ),
        ),
        child: Text(
          label,
          style: text.labelSmall?.copyWith(
            color: selected
                ? Colors.white
                : (isDark
                    ? OdmColors.darkTextSecondary
                    : OdmColors.lightTextSecondary),
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _PickDownloadSheet extends StatelessWidget {
  const _PickDownloadSheet({required this.downloads});
  final List<BridgeDownload> downloads;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: OdmGlassSurface(
        level: OdmGlassLevel.strong,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.35),
                  borderRadius: OdmShapes.pill,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(context.s.t('queue_add_to_title'), style: text.titleLarge),
            const SizedBox(height: 10),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: downloads.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final d = downloads[i];
                  final name = d.destination.split('/').last;
                  final color = OdmColors.forStatus(d.status);
                  return GestureDetector(
                    onTap: () => Navigator.of(context).pop(d),
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        borderRadius: OdmShapes.md,
                        color: color.withValues(alpha: 0.08),
                        border: Border.all(color: color.withValues(alpha: 0.28)),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textDirection: TextDirection.ltr,
                              style: text.labelMedium,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            queueItemStatusLabel(d.status, context.s),
                            style: text.labelSmall?.copyWith(color: color),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
