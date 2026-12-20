// «المجلد» — built-in folder browser shown when no system file manager
// accepts the folder (OEM pickers etc.). Lists the downloaded files and opens
// any of them through [OdmFileOpener.openFile], so «فتح المجلد» always does
// something visible.

import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../data/file_opener.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';

class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, required this.path, this.opener});

  final String path;

  /// Test seam — defaults to [OdmFileOpener.openFile].
  final Future<bool> Function(String path)? opener;

  static Future<void> show(BuildContext context, String path) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => FolderScreen(path: path)),
    );
  }

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderEntry {
  const _FolderEntry({
    required this.file,
    required this.name,
    required this.size,
    required this.modified,
  });

  final File file;
  final String name;
  final int size;
  final DateTime modified;
}

class _FolderScreenState extends State<FolderScreen> {
  bool _loading = true;
  String? _error;
  List<_FolderEntry> _items = const <_FolderEntry>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dir = Directory(widget.path);
      final entries = <_FolderEntry>[];
      if (await dir.exists()) {
        await for (final e in dir.list(followLinks: false)) {
          if (e is! File) continue;
          try {
            final st = await e.stat();
            final parts =
                e.path.split('/').where((p) => p.isNotEmpty).toList();
            entries.add(_FolderEntry(
              file: e,
              name: parts.isEmpty ? e.path : parts.last,
              size: st.size,
              modified: st.modified,
            ));
          } catch (_) {
            // Skip files that vanish while listing.
          }
        }
      }
      entries.sort((a, b) => b.modified.compareTo(a.modified));
      if (!mounted) return;
      setState(() {
        _items = entries;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = describeError(e);
        _loading = false;
      });
    }
  }

  Future<void> _open(_FolderEntry entry) async {
    final s = context.s;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final opener = widget.opener ?? OdmFileOpener.openFile;
      final ok = await opener(entry.file.path);
      if (!ok) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(s.t('open_file_failed_generic')),
            behavior: SnackBarBehavior.floating,
            backgroundColor: OdmColors.error,
          ),
        );
      }
    } on PlatformException catch (e) {
      final message = e.message?.trim();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            message != null && message.isNotEmpty
                ? message
                : s.t('open_file_failed', <Object?>[describeError(e)]),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(s.t('open_file_failed', <Object?>[describeError(e)])),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    }
  }

  String _folderName() {
    final parts = widget.path.split('/').where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? widget.path : parts.last;
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: OdmWallpaper(
        intensity: isDark ? 1.0 : 0.7,
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: <Widget>[
                    OdmGlassSurface(
                      level: OdmGlassLevel.subtle,
                      borderRadius: OdmShapes.pill,
                      child: IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        tooltip: s.t('back'),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints.tightFor(width: 38, height: 38),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            _folderName(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.headlineSmall,
                          ),
                          Text(
                            widget.path,
                            textDirection: TextDirection.ltr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelSmall?.copyWith(color: secondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                s.t('folder_error', <Object?>[_error!]),
                                textAlign: TextAlign.center,
                                style: text.bodySmall
                                    ?.copyWith(color: OdmColors.error),
                              ),
                            ),
                          )
                        : _items.isEmpty
                            ? Center(
                                child: OdmGlassSurface(
                                  level: OdmGlassLevel.subtle,
                                  borderRadius: OdmShapes.lg,
                                  padding: const EdgeInsets.all(20),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        Icons.folder_open_rounded,
                                        size: 36,
                                        color: secondary,
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        s.t('folder_empty'),
                                        style: text.bodyMedium,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : ListView(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 4, 16, 28),
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          s.t('folder_hint'),
                                          style: text.labelSmall
                                              ?.copyWith(color: secondary),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        s.t('folder_files_count', <Object?>[
                                          localizeDigits('${_items.length}'),
                                        ]),
                                        style: text.labelSmall?.copyWith(
                                          color: secondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  for (final entry in _items)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _entryCard(context, entry),
                                    ),
                                ],
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _entryCard(BuildContext context, _FolderEntry entry) {
    final text = context.odmText;
    final isDark = context.isDark;
    final secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    final ext = entry.name.contains('.')
        ? entry.name.split('.').last.toLowerCase()
        : '';
    final color = _iconColor(ext, isDark);
    return GestureDetector(
      onTap: () => _open(entry),
      behavior: HitTestBehavior.opaque,
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: isDark ? 0.20 : 0.12),
                borderRadius: OdmShapes.md,
              ),
              child: Icon(_iconFor(ext), size: 20, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    entry.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formatBytes(BigInt.from(entry.size)),
                    style: text.labelSmall?.copyWith(color: secondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.play_arrow_rounded,
              size: 20,
              color: OdmColors.accentText(isDark),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _iconFor(String ext) {
    switch (ext) {
      case 'mp4':
      case 'mkv':
      case 'webm':
      case 'avi':
      case 'mov':
      case 'm4v':
      case '3gp':
      case 'flv':
      case 'ts':
        return Icons.movie_rounded;
      case 'mp3':
      case 'm4a':
      case 'opus':
      case 'flac':
      case 'wav':
      case 'aac':
      case 'ogg':
        return Icons.audiotrack_rounded;
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'gif':
      case 'webp':
      case 'bmp':
      case 'heic':
        return Icons.image_rounded;
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'zip':
      case 'rar':
      case '7z':
      case 'tar':
      case 'gz':
        return Icons.folder_zip_rounded;
      case 'apk':
        return Icons.android_rounded;
      case 'doc':
      case 'docx':
      case 'txt':
      case 'md':
        return Icons.description_rounded;
      default:
        return Icons.insert_drive_file_rounded;
    }
  }

  static Color _iconColor(String ext, bool isDark) {
    switch (ext) {
      case 'mp4':
      case 'mkv':
      case 'webm':
      case 'avi':
      case 'mov':
      case 'm4v':
      case '3gp':
      case 'flv':
      case 'ts':
        return isDark ? const Color(0xFF7CC4FF) : OdmColors.accentBlue;
      case 'mp3':
      case 'm4a':
      case 'opus':
      case 'flac':
      case 'wav':
      case 'aac':
      case 'ogg':
        return OdmColors.success;
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'gif':
      case 'webp':
      case 'bmp':
      case 'heic':
      case 'pdf':
        return OdmColors.warning;
      case 'zip':
      case 'rar':
      case '7z':
      case 'tar':
      case 'gz':
        return isDark ? const Color(0xFFD7B8FF) : OdmColors.accentBlue;
      default:
        return isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    }
  }
}
