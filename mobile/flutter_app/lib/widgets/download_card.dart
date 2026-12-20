// One download row: glass card with type icon, name, live progress, speed and
// the contextual actions (pause / resume / cancel).

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../data/app_settings.dart';
import '../data/downloads_controller.dart';
import '../data/file_opener.dart';
import '../screens/folder_screen.dart';

import '../bridge/dto.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';
import '../utils/url.dart';

class DownloadCard extends StatelessWidget {
  const DownloadCard({
    super.key,
    required this.download,
    required this.controller,
  });

  final BridgeDownload download;
  final DownloadsController controller;

  static String _statusLabel(OdmStrings strings, String status) {
    switch (status) {
      case 'queued': return strings.t('st_queued');
      case 'downloading': return strings.t('st_downloading');
      case 'paused': return strings.t('st_paused');
      case 'completed': return strings.t('st_completed');
      case 'failed': return strings.t('st_failed');
      case 'cancelled': return strings.t('st_cancelled');
      case 'retrying': return strings.t('st_retrying');
      case 'checking': return strings.t('st_checking');
      default: return status;
    }
  }

  OdmProgressState get _progressState {
    switch (download.status) {
      case 'downloading':
      case 'retrying':
      case 'checking':
        return OdmProgressState.active;
      case 'completed':
        return OdmProgressState.completed;
      case 'failed':
        return OdmProgressState.failed;
      default:
        return OdmProgressState.paused;
    }
  }

  String get _fileName {
    final path = download.destination;
    final slash = path.lastIndexOf('/');
    return slash >= 0 && slash < path.length - 1
        ? path.substring(slash + 1)
        : path;
  }

  /// If the engine renamed this file to avoid overwriting an existing one
  /// (`movie (1).mp4`), returns `(baseName, copyNumber)`; otherwise null.
  /// The card then shows the original name plus a "نسخة 1" badge so the user
  /// clearly sees this is an extra copy, not a replacement.
  static final RegExp _copyPattern =
      RegExp(r'^(.+?) \((\d+)\)(\.[^.]+)?$');
  ({String baseName, int copy})? get _duplicateInfo {
    final name = _fileName;
    final match = _copyPattern.firstMatch(name);
    if (match == null) return null;
    final copy = int.tryParse(match.group(2) ?? '');
    if (copy == null || copy < 1) return null;
    final stem = match.group(1) ?? name;
    final ext = match.group(3) ?? '';
    return (baseName: '$stem$ext', copy: copy);
  }

  String get _extension {
    final name = _fileName;
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot < name.length - 1) return 'FILE';
    final ext = name.substring(dot + 1).toUpperCase();
    return ext.length > 4 ? ext.substring(0, 4) : ext;
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final categoryColor = OdmColors.forCategory(download.category);
    final statusColor = OdmColors.forStatus(download.status);
    final speed = controller.speedOf(download.id);
    final progress = (download.progressPercent / 100.0).clamp(0.0, 1.0);
    final duplicate = _duplicateInfo;

    final String metaLine;
    {
      final parts = <String>[_statusLabel(context.s, download.status)];
      if (speed > 0 && _progressState == OdmProgressState.active) {
        parts.add(formatSpeed(speed));
      }
      if (download.totalSize > BigInt.zero) {
        // Isolate the LTR "downloaded / total" pair so RTL reshaping does not
        // visually swap the two numbers around the slash.
        final size =
            '${formatBytes(download.downloaded)} / ${formatBytes(download.totalSize)}';
        parts.add('\u2066$size\u2069');
      }
      metaLine = parts.join(' · ');
    }

    return OdmGlassSurface(
      level: OdmGlassLevel.regular,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Top row: type chip + name/meta. Actions live on their own row
          // below so the file name gets the full width on narrow phones
          // instead of being squeezed to "MisterDownl…" by the buttons.
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: OdmShapes.md,
                  color: categoryColor.withValues(alpha: isDark ? 0.22 : 0.18),
                  border: Border.all(color: categoryColor.withValues(alpha: 0.5)),
                ),
                alignment: Alignment.center,
                child: Text(
                  _extension,
                  style: text.labelSmall?.copyWith(
                    color: categoryColor,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            duplicate?.baseName ?? _fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                            style: text.titleSmall,
                          ),
                        ),
                        if (duplicate != null) ...<Widget>[
                          const SizedBox(width: 6),
                          _DuplicateBadge(copy: duplicate.copy),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            metaLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelSmall,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _ConnBadge(
                          connections: download.maxConnections,
                          color: statusColor,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OdmLiquidProgress(
            value: progress,
            state: _progressState,
            height: 7,
          ),
          if (download.status == 'failed' &&
              download.errorMessage != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              download.errorMessage!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(color: OdmColors.error),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              _Actions(download: download, controller: controller),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConnBadge extends StatelessWidget {
  const _ConnBadge({required this.connections, required this.color});
  final int connections;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.pill,
        color: color.withValues(alpha: 0.16),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text('$connections', style: text.labelSmall?.copyWith(color: color)),
    );
  }
}

/// Marks a download saved as an extra copy (`name (1).ext`) because a file
/// with the same name already existed — nothing was overwritten.
class _DuplicateBadge extends StatelessWidget {
  const _DuplicateBadge({required this.copy});
  final int copy;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.pill,
        color: OdmColors.warning.withValues(alpha: 0.16),
        border: Border.all(color: OdmColors.warning.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.copy_rounded, size: 11, color: OdmColors.warning),
          const SizedBox(width: 3),
          Text(
            context.s.t('copy_badge', <Object?>[copy]),
            style: text.labelSmall?.copyWith(
              color: OdmColors.warning,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.download, required this.controller});
  final BridgeDownload download;
  final DownloadsController controller;

  Future<void> _editUrl(BuildContext context) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _UpdateUrlDialog(initialUrl: download.url),
    );
    if (result == null) return;
    final clean = normalizeUrlInput(result);
    if (!isUsableDownloadUrl(clean)) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('url_invalid')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
      return;
    }
    try {
      await controller.updateUrl(download.id, clean);
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('url_updated')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.success,
        ),
      );
    } catch (e) {
      var message = describeError(e);
      if (message.contains('different file size')) {
        message = strings.t('url_size_mismatch');
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('url_update_failed', <Object?>[message])),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    }
  }

  Future<void> _remove(BuildContext context) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    final completed = download.status == 'completed';
    final active = const <String>{'downloading', 'retrying', 'checking'}
        .contains(download.status);

    // «تأكيد قبل الحذف» off: skip the question and keep the files (safe
    // default for a no-confirmation remove).
    if (!AppSettings.instance.config.confirmBeforeDelete) {
      await controller.remove(download.id, deleteFiles: false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('removed_list_kept')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.success,
        ),
      );
      return;
    }

    // Ask what "remove" means: just take it out of the app, or delete the
    // file from storage as well (never delete silently).
    final deleteFiles = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final text = dialogContext.odmText;
        final String question;
        if (completed) {
          question = dialogContext.s.t('remove_ask_completed');
        } else if (active) {
          question = dialogContext.s.t('remove_ask_active');
        } else {
          question = dialogContext.s.t('remove_ask_partial');
        }
        return AlertDialog(
          title: Text(dialogContext.s.t('remove_download'), style: text.titleMedium),
          content: Text(question, style: text.bodyMedium),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(dialogContext.s.t('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(dialogContext.s.t('remove_only_list')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: OdmColors.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(dialogContext.s.t('delete_file')),
            ),
          ],
        );
      },
    );
    if (deleteFiles == null) return;

    try {
      await controller.remove(download.id, deleteFiles: deleteFiles);
      messenger.showSnackBar(
        SnackBar(
          content: Text(deleteFiles
              ? strings.t('removed_with_file')
              : strings.t('removed_list_only')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.success,
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('remove_failed', <Object?>[describeError(e)])),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    }
  }

  String get _fileName {
    final path = download.destination;
    final slash = path.lastIndexOf('/');
    return slash >= 0 && slash < path.length - 1
        ? path.substring(slash + 1)
        : path;
  }

  String get _folderDir {
    final path = download.destination;
    final slash = path.lastIndexOf('/');
    return slash > 0 ? path.substring(0, slash) : path;
  }

  Future<void> _openFolder(BuildContext context) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ok = await OdmFileOpener.openFolder(_folderDir);
      if (!ok && context.mounted) {
        // No system file manager accepted the folder — show the built-in
        // folder browser instead of leaving the tap unanswered.
        await FolderScreen.show(context, _folderDir);
      }
    } on PlatformException catch (e) {
      final message = e.message?.trim();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            message != null && message.isNotEmpty
                ? message
                : strings.t('open_folder_failed', <Object?>[describeError(e)]),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('open_folder_failed', <Object?>[describeError(e)])),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    }
  }

  Future<void> _openFile(BuildContext context) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ok = await OdmFileOpener.openFile(download.destination);
      if (!ok) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(strings.t('no_app_for_file')),
            behavior: SnackBarBehavior.floating,
            backgroundColor: OdmColors.error,
          ),
        );
      }
    } on PlatformException catch (e) {
      // e.g. Android's "install unknown apps" permission for APKs — the
      // native side already opened the right settings screen for the user.
      final message = e.message?.trim();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            message != null && message.isNotEmpty
                ? message
                : strings.t('open_file_failed', <Object?>[describeError(e)]),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('open_file_failed', <Object?>[describeError(e)])),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    }
  }

  Future<void> _rename(BuildContext context) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initialName: _fileName),
    );
    if (result == null) return;
    final name = result.trim();
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('rename_invalid_chars')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
      return;
    }
    try {
      await controller.rename(download.id, name);
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('rename_done')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.success,
        ),
      );
    } catch (e) {
      var message = describeError(e);
      if (message.contains('already exists')) {
        message = strings.t('rename_exists');
      } else if (message.contains('stop the download')) {
        message = strings.t('rename_stop_first');
      } else if (message.contains('invalid file name')) {
        message = strings.t('rename_invalid_short');
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(strings.t('rename_failed', <Object?>[message])),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = download.status;
    final active = const <String>{'downloading', 'retrying', 'checking'}
        .contains(status);
    final resumable = status == 'paused' ||
        status == 'failed' ||
        status == 'cancelled' ||
        download.isResumable;

    if (status == 'completed') {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Tooltip(
            message: context.s.t('open_file'),
            child: _RoundButton(
              icon: Icons.open_in_new_rounded,
              color: OdmColors.success,
              onTap: () => _openFile(context),
            ),
          ),
          const SizedBox(width: 10),
          Tooltip(
            message: context.s.t('open_folder'),
            child: _RoundButton(
              icon: Icons.folder_open_rounded,
              color: OdmColors.accentText(context.isDark),
              onTap: () => _openFolder(context),
            ),
          ),
          const SizedBox(width: 10),
          Tooltip(
            message: context.s.t('rename'),
            child: _RoundButton(
              icon: Icons.edit_rounded,
              color: OdmColors.accentBlue,
              onTap: () => _rename(context),
            ),
          ),
          const SizedBox(width: 10),
          Tooltip(
            message: context.s.t('remove_download'),
            child: _RoundButton(
              icon: Icons.close_rounded,
              color: OdmColors.error,
              onTap: () => _remove(context),
            ),
          ),
        ],
      );
    }

    final buttons = <Widget>[
      Tooltip(
        message: context.s.t('update_link'),
        child: _RoundButton(
          icon: Icons.link_rounded,
          color: OdmColors.accentBlue,
          onTap: () => _editUrl(context),
        ),
      ),
    ];
    if (active) {
      buttons.add(Tooltip(
        message: context.s.t('pause_download'),
        child: _RoundButton(
          icon: Icons.pause_rounded,
          color: OdmColors.warning,
          onTap: () => controller.pause(download.id),
        ),
      ));
    } else if (resumable) {
      buttons.add(Tooltip(
        message: context.s.t('resume_download'),
        child: _RoundButton(
          icon: Icons.play_arrow_rounded,
          color: OdmColors.accentText(context.isDark),
          onTap: () => controller.resume(download.id),
        ),
      ));
    }
    buttons.add(Tooltip(
      message: context.s.t('open_folder'),
      child: _RoundButton(
        icon: Icons.folder_open_rounded,
        color: OdmColors.accentText(context.isDark),
        onTap: () => _openFolder(context),
      ),
    ));
    buttons.add(Tooltip(
      message: context.s.t('remove_download'),
      child: _RoundButton(
        icon: Icons.close_rounded,
        color: OdmColors.error,
        onTap: () => _remove(context),
      ),
    ));

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < buttons.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 10),
          buttons[i],
        ],
      ],
    );
  }
}

/// Owns its [TextEditingController] so it is disposed only after the dialog
/// route has fully unmounted. Disposing it right after `showDialog` returns
/// (while the exit animation is still running) crashes debug builds with
/// "A TextEditingController was used after being disposed".
class _UpdateUrlDialog extends StatefulWidget {
  const _UpdateUrlDialog({required this.initialUrl});
  final String initialUrl;

  @override
  State<_UpdateUrlDialog> createState() => _UpdateUrlDialogState();
}

class _UpdateUrlDialogState extends State<_UpdateUrlDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return AlertDialog(
      scrollable: true,
      title: Text(context.s.t('update_link'), style: text.titleMedium),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.s.t('update_link_desc'),
            style: text.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            style: text.bodyMedium,
            decoration: const InputDecoration(
              hintText: 'https://example.com/file.zip',
              prefixIcon: Icon(Icons.link_rounded),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.s.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(context.s.t('update_and_continue')),
        ),
      ],
    );
  }
}

/// Rename dialog: owns its controller so it is disposed only after the
/// dialog route has completely unmounted (same fix as the URL dialog above).
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialName});
  final String initialName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName)
      ..selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.initialName.length,
      );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return AlertDialog(
      scrollable: true,
      title: Text(context.s.t('rename'), style: text.titleMedium),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.s.t('rename_desc'),
            style: text.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            style: text.bodyMedium,
            textInputAction: TextInputAction.done,
            onSubmitted: (value) => Navigator.of(context).pop(value),
            decoration: InputDecoration(
              hintText: context.s.t('rename_hint'),
              prefixIcon: Icon(Icons.edit_rounded),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.s.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(context.s.t('rename_save')),
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: enabled ? 0.18 : 0.10),
          border: Border.all(color: color.withValues(alpha: enabled ? 0.5 : 0.3)),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 20, color: enabled ? color : color.withValues(alpha: 0.5)),
      ),
    );
  }
}
