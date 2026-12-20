// «مكان الحفظ» — where new downloads are saved.
//
// Shows the current folder (default: `Download/ODM`), lets the user reset to
// the default or pick another folder (system folder picker on Android, a path
// field on desktop), and — on Android — guides them to grant "All files
// access" so files land in the public Downloads folder. Until then the app
// keeps working in its own private folder.

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/odm_storage.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';

class DownloadLocationSheet extends StatefulWidget {
  const DownloadLocationSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: OdmGlass.scrimFor(Theme.of(context).brightness),
      builder: (_) => const DownloadLocationSheet(),
    );
  }

  @override
  State<DownloadLocationSheet> createState() => _DownloadLocationSheetState();
}

class _DownloadLocationSheetState extends State<DownloadLocationSheet> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    OdmStorage.refresh();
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

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      _toast(describeError(e), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFolder() async {
    if (!Platform.isAndroid) {
      await _pickDesktopFolder();
      return;
    }
    final current = OdmStorage.info.value;
    if (current != null && !current.hasAccess) {
      _toast(
        context.s.t('loc_need_access_first'),
        isError: true,
      );
      return;
    }
    final path = await OdmStorage.pickFolder();
    if (path == null) return;
    final ok = await OdmStorage.setFolder(path);
    if (ok) {
      _toast(context.s.t('loc_changed'));
    } else {
      _toast(context.s.t('loc_use_failed_hint'), isError: true);
    }
  }

  Future<void> _pickDesktopFolder() async {
    var chosen = OdmStorage.info.value?.downloadDir ?? '';
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final text = dialogContext.odmText;
        return AlertDialog(
          title: Text(dialogContext.s.t('loc_pick_folder'), style: text.titleMedium),
          content: TextFormField(
            initialValue: chosen,
            autofocus: true,
            style: text.bodyMedium,
            onChanged: (value) => chosen = value,
            decoration: InputDecoration(
              hintText: dialogContext.s.t('loc_path_label'),
              prefixIcon: Icon(Icons.folder_outlined),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(dialogContext.s.t('cancel')),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(chosen.trim()),
              child: Text(dialogContext.s.t('save')),
            ),
          ],
        );
      },
    );
    if (picked == null || picked.trim().isEmpty) return;
    chosen = picked;
    final ok = await OdmStorage.setFolder(chosen.trim());
    if (!ok) {
      _toast(context.s.t('loc_use_failed'), isError: true);
      return;
    }
    _toast(context.s.t('loc_changed'));
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final insets = MediaQuery.of(context).viewInsets;

    return Padding(
      padding: EdgeInsets.only(bottom: insets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height - insets.bottom,
        ),
        child: OdmGlassSurface(
          level: OdmGlassLevel.strong,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
          child: SingleChildScrollView(
            child: ValueListenableBuilder<OdmStorageInfo?>(
              valueListenable: OdmStorage.info,
              builder: (context, info, _) {
                return Column(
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
                    Text(
                      context.s.t('loc_title'),
                      style: text.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.s.t('loc_question'),
                      style: text.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    _CurrentFolderCard(info: info),
                    if (Platform.isAndroid &&
                        info != null &&
                        !info.hasAccess) ...<Widget>[
                      const SizedBox(height: 12),
                      _AccessCard(
                        onGrant: () => OdmStorage.requestStorageAccess(),
                      ),
                    ],
                    const SizedBox(height: 16),
                    _OptionTile(
                      icon: Icons.download_rounded,
                      title: info?.defaultDisplayPath ?? 'Download/ODM',
                      subtitle: context.s.t('loc_default_sub'),
                      selected: info != null &&
                          !info.isCustom &&
                          !info.usingFallback,
                      onTap: _busy
                          ? null
                          : () => _run(() async {
                                await OdmStorage.resetFolder();
                                if (mounted) _toast(context.s.t('loc_reset_done'));
                              }),
                    ),
                    const SizedBox(height: 10),
                    _OptionTile(
                      icon: Icons.drive_folder_upload_rounded,
                      title: context.s.t('loc_pick_other'),
                      subtitle: Platform.isAndroid
                          ? context.s.t('loc_pick_from_files')
                          : context.s.t('loc_enter_path'),
                      selected: false,
                      onTap: _busy ? null : () => _run(_pickFolder),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      context.s.t('loc_saved_new_only'),
                      style: text.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _CurrentFolderCard extends StatelessWidget {
  const _CurrentFolderCard({required this.info});
  final OdmStorageInfo? info;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final path = info == null ? '…' : shortenPath(info!.downloadDir, context.s.t('app_folder'));
    final badge = info == null
        ? null
        : info!.usingFallback
            ? context.s.t('loc_app_badge')
            : info!.isCustom
                ? context.s.t('loc_custom_badge')
                : context.s.t('loc_default_badge');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.lg,
        color: OdmColors.accentBlue.withValues(alpha: 0.10),
        border: Border.all(
          color: OdmColors.accentBlue.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: OdmColors.accentBlue.withValues(alpha: 0.18),
              border: Border.all(
                color: OdmColors.accentCyan.withValues(alpha: 0.4),
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.folder_rounded,
              color: OdmColors.accentText(context.isDark),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall?.copyWith(
                      color: isDark
                          ? Colors.white
                          : OdmColors.lightTextPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  badge == null ? '…' : context.s.t('loc_current', <Object?>[badge]),
                  style: text.labelSmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccessCard extends StatelessWidget {
  const _AccessCard({required this.onGrant});
  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.lg,
        color: OdmColors.warning.withValues(alpha: 0.10),
        border: Border.all(
          color: OdmColors.warning.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.warning_amber_rounded,
                color: OdmColors.warning,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.s.t('loc_need_access_title'),
                  style: text.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.s.t('loc_need_access_body'),
            style: text.bodySmall,
          ),
          const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: onGrant,
              icon: const Icon(Icons.lock_open_rounded, size: 18),
              label: Text(context.s.t('loc_enable_access')),
            ),
          ),
        ],
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final edge = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: selected ? 0.35 : 0.14);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.lg,
          color: selected
              ? OdmColors.accentBlue.withValues(alpha: 0.14)
              : (isDark ? Colors.white : Colors.black).withValues(alpha: 0.04),
          border: Border.all(color: edge),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              icon,
              size: 21,
              color: selected ? OdmColors.accentText(context.isDark) : text.bodyMedium?.color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, style: text.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.chevron_left_rounded,
              size: 20,
              color: selected ? OdmColors.success : text.bodySmall?.color,
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact pill used in the add-download sheet: shows the current folder and
/// opens the location sheet when tapped.
class DownloadLocationPill extends StatelessWidget {
  const DownloadLocationPill({super.key});

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return ValueListenableBuilder<OdmStorageInfo?>(
      valueListenable: OdmStorage.info,
      builder: (context, info, _) {
        final label = info == null ? '…' : shortenPath(info.downloadDir, context.s.t('app_folder'));
        final warn = info != null && info.usingFallback;
        return GestureDetector(
          onTap: () => DownloadLocationSheet.show(context),
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: OdmShapes.lg,
              color: (warn ? OdmColors.warning : OdmColors.accentBlue)
                  .withValues(alpha: 0.08),
              border: Border.all(
                color: (warn ? OdmColors.warning : OdmColors.accentBlue)
                    .withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  warn ? Icons.warning_amber_rounded : Icons.folder_rounded,
                  size: 19,
                  color: warn
                      ? OdmColors.warning
                      : OdmColors.accentText(context.isDark),
                ),
                const SizedBox(width: 8),
                Text(context.s.t('save_to'), style: text.labelMedium),
                const SizedBox(width: 8),
                Expanded(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(
                        color: warn
                            ? OdmColors.warning
                            : (context.isDark
                                ? OdmColors.darkTextPrimary
                                : OdmColors.lightTextPrimary),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  context.s.t('change'),
                  style: text.labelMedium?.copyWith(
                    color: OdmColors.accentText(context.isDark),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
