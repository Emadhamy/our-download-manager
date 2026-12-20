// Shared card for a yt-dlp video/audio download task. Rendered both inside
// the video screen and in the main downloads list so a video download started
// from the quick sheet shows up on the main screen too.

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../data/file_opener.dart';
import '../data/video_engine.dart';
import '../l10n/odm_strings.dart';
import '../screens/folder_screen.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';

Future<void> _openFolder(BuildContext context, String dir) async {
  final s = context.s;
  final messenger = ScaffoldMessenger.of(context);
  try {
    final ok = await OdmFileOpener.openFolder(dir);
    if (!ok && context.mounted) {
      await FolderScreen.show(context, dir);
    }
  } on PlatformException catch (e) {
    final message = e.message?.trim();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          message != null && message.isNotEmpty
              ? message
              : s.t('open_folder_failed', <Object?>[describeError(e)]),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: OdmColors.error,
      ),
    );
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(s.t('open_folder_failed', <Object?>[describeError(e)])),
        behavior: SnackBarBehavior.floating,
        backgroundColor: OdmColors.error,
      ),
    );
  }
}

/// Action buttons for a video/audio task, shared by [VideoTaskCard] and the
/// quick download sheet so both surfaces offer the same control set:
/// pause / refresh / re-download / cancel, or resume / retry when stopped.
class VideoTaskActions extends StatelessWidget {
  const VideoTaskActions({super.key, required this.engine, required this.task});

  final VideoEngine engine;
  final VideoTask task;

  Future<void> _confirmRedownload(BuildContext context) async {
    final text = context.odmText;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final d = dialogContext.s;
        return AlertDialog(
          title: Text(d.t('video_redownload'), style: text.titleMedium),
          content: Text(
            d.t('video_redownload_confirm'),
            style: text.bodyMedium,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(d.t('video_cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(d.t('video_redownload')),
            ),
          ],
        );
      },
    );
    if (ok == true) await engine.redownload(task.id);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final compact = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );

    TextButton action(
      IconData icon,
      String label,
      VoidCallback onTap,
    ) {
      return TextButton.icon(
        onPressed: onTap,
        style: compact,
        icon: Icon(icon, size: 16),
        label: Text(label),
      );
    }

    final buttons = <Widget>[];
    if (task.isActive) {
      buttons.addAll(<Widget>[
        action(
          Icons.pause_rounded,
          s.t('video_pause'),
          () => engine.pause(task.id),
        ),
        action(
          Icons.refresh_rounded,
          s.t('video_refresh'),
          () => engine.refreshTask(task.id),
        ),
        action(
          Icons.restart_alt_rounded,
          s.t('video_redownload'),
          () => _confirmRedownload(context),
        ),
        action(
          Icons.close_rounded,
          s.t('video_cancel'),
          () => engine.cancel(task.id),
        ),
        action(
          Icons.folder_open_rounded,
          s.t('video_folder_short'),
          () => _openFolder(context, task.outputDir),
        ),
      ]);
    } else if (task.status == VideoTaskStatus.paused) {
      buttons.addAll(<Widget>[
        action(
          Icons.play_arrow_rounded,
          s.t('video_resume'),
          () => engine.resume(task.id),
        ),
        action(
          Icons.restart_alt_rounded,
          s.t('video_redownload'),
          () => _confirmRedownload(context),
        ),
        action(
          Icons.close_rounded,
          s.t('video_cancel'),
          () => engine.cancel(task.id),
        ),
        action(
          Icons.folder_open_rounded,
          s.t('video_folder_short'),
          () => _openFolder(context, task.outputDir),
        ),
        action(
          Icons.delete_outline_rounded,
          s.t('video_remove'),
          () => engine.removeTask(task.id, deleteFiles: true),
        ),
      ]);
    } else if (task.status == VideoTaskStatus.cancelled) {
      // Cancelling already cleaned the partial files, so the follow-up
      // action starts a fresh download.
      buttons.addAll(<Widget>[
        action(
          Icons.refresh_rounded,
          s.t('video_retry'),
          () => engine.redownload(task.id),
        ),
        action(
          Icons.folder_open_rounded,
          s.t('video_folder_short'),
          () => _openFolder(context, task.outputDir),
        ),
        action(
          Icons.delete_outline_rounded,
          s.t('video_remove'),
          () => engine.removeTask(task.id, deleteFiles: true),
        ),
      ]);
    } else if (task.status == VideoTaskStatus.failed) {
      buttons.addAll(<Widget>[
        action(
          Icons.refresh_rounded,
          s.t('video_retry'),
          () => engine.resume(task.id),
        ),
        action(
          Icons.restart_alt_rounded,
          s.t('video_redownload'),
          () => _confirmRedownload(context),
        ),
        action(
          Icons.folder_open_rounded,
          s.t('video_folder_short'),
          () => _openFolder(context, task.outputDir),
        ),
        action(
          Icons.delete_outline_rounded,
          s.t('video_remove'),
          () => engine.removeTask(task.id, deleteFiles: true),
        ),
      ]);
    }
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 2, runSpacing: 2, children: buttons);
  }
}

class VideoTaskCard extends StatelessWidget {
  const VideoTaskCard({super.key, required this.engine, required this.task});

  final VideoEngine engine;
  final VideoTask task;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final text = context.odmText;
    final isDark = context.isDark;
    final secondary = isDark
        ? OdmColors.darkTextSecondary
        : OdmColors.lightTextSecondary;
    final String statusLabel;
    final Color statusColor;
    switch (task.status) {
      case VideoTaskStatus.running:
        statusLabel = s.t('video_task_running');
        statusColor = OdmColors.accentText(isDark);
      case VideoTaskStatus.merging:
        statusLabel = s.t('video_task_merging');
        statusColor = OdmColors.warning;
      case VideoTaskStatus.paused:
        statusLabel = s.t('video_task_paused');
        statusColor = OdmColors.warning;
      case VideoTaskStatus.done:
        statusLabel = s.t('video_task_done');
        statusColor = OdmColors.success;
      case VideoTaskStatus.failed:
        statusLabel = s.t('video_task_failed');
        statusColor = OdmColors.error;
      case VideoTaskStatus.cancelled:
        statusLabel = s.t('video_task_cancelled');
        statusColor = secondary;
    }
    final pct = task.progress >= 0 ? task.progress : null;
    final showBar = task.isActive ||
        task.status == VideoTaskStatus.paused ||
        task.status == VideoTaskStatus.cancelled;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  task.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                statusLabel,
                style: text.labelSmall?.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (task.status == VideoTaskStatus.done) ...<Widget>[
                const SizedBox(width: 4),
                Tooltip(
                  message: s.t('video_hide'),
                  child: GestureDetector(
                    onTap: () => engine.removeTask(task.id),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: secondary,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (showBar) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: OdmShapes.pill,
              child: LinearProgressIndicator(
                value: pct != null ? (pct / 100).clamp(0.0, 1.0) : null,
                minHeight: 6,
                backgroundColor: (isDark ? Colors.white : Colors.black)
                    .withValues(alpha: 0.12),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Text(
                  pct != null
                      ? localizeDigits('${pct.round()}%')
                      : '…',
                  style: text.labelSmall?.copyWith(color: secondary),
                ),
                if (task.eta > 0 && task.isActive) ...<Widget>[
                  const SizedBox(width: 8),
                  Text(
                    '${s.t('video_eta')} ${formatDuration(task.eta)}',
                    style: text.labelSmall?.copyWith(color: secondary),
                  ),
                ],
              ],
            ),
          ],
          if (task.status == VideoTaskStatus.failed) ...<Widget>[
            if (task.error != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                task.error!,
                style: text.labelSmall?.copyWith(color: OdmColors.error),
              ),
            ],
          ],
          if (task.status != VideoTaskStatus.done) ...<Widget>[
            const SizedBox(height: 4),
            VideoTaskActions(engine: engine, task: task),
          ],
          if (task.status == VideoTaskStatus.done) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '${s.t('video_done_folder')}: ${task.outputDir}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(color: secondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                if (task.files.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () =>
                        OdmFileOpener.openFile(task.files.first).catchError(
                      (Object _) => false,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(s.t('video_open_file')),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _openFolder(context, task.outputDir),
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: Text(s.t('video_open_folder')),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
