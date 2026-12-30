import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_models.dart';
import '../services/storage_service.dart';
import '../theme/tella_theme.dart';

class SettingsScreen extends StatefulWidget {
  final TellaAccent palette;
  final AppSettings settings;
  final List<SavedFolder> folders;
  final List<SavedMoment> moments;
  final List<ArtAlbum> artAlbums;
  final List<ArtItem> artItems;
  final Future<void> Function(AppSettings updated) onUpdateSettings;
  final Future<void> Function(ArchiveData restored) onImportArchive;
  final Future<({int moments, int artworks})> Function(ArchiveData restored)?
      onRestoreFullBackup;

  const SettingsScreen({
    super.key,
    required this.palette,
    required this.settings,
    required this.folders,
    required this.moments,
    this.artAlbums = const [],
    this.artItems = const [],
    required this.onUpdateSettings,
    required this.onImportArchive,
    this.onRestoreFullBackup,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _presetCtrl;
  bool _zipExporting = false;
  bool _zipRestoring = false;

  @override
  void initState() {
    super.initState();
    _presetCtrl = TextEditingController(text: widget.settings.satellaPreset);
  }

  @override
  void dispose() {
    _presetCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickWallpaper() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      compressionQuality: 0,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null) return;

    final savedPath = await StorageService.saveWallpaperCopy(path);
    await widget
        .onUpdateSettings(widget.settings.copyWith(wallpaperPath: savedPath));
  }

  void _showBackupErrorDialog(String title, Object error) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: TellaType.header(size: 16)),
        content: SingleChildScrollView(
          child: SelectableText(
            error.toString(),
            style: const TextStyle(
              color: TellaTokens.textSecondary,
              fontSize: 13,
              height: 1.45,
            ),
          ),
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.palette.accent,
              foregroundColor: widget.palette.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(TellaTokens.rControl),
              ),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportFullZip() async {
    if (_zipExporting || _zipRestoring) return;
    setState(() => _zipExporting = true);
    File? tempZip;
    try {
      tempZip = await StorageService.exportFullZipBackup(
        folders: widget.folders,
        moments: widget.moments,
        artAlbums: widget.artAlbums,
        artItems: widget.artItems,
      );
      final savedPath = await FileSaver.instance.saveAs(
        name: 'tella_full_backup',
        filePath: tempZip.path,
        fileExtension: 'zip',
        mimeType: MimeType.zip,
      );
      if (savedPath != null && savedPath.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Full backup saved')),
        );
      }
    } catch (e) {
      _showBackupErrorDialog('Export Backup Failed', e);
    } finally {
      if (tempZip != null) {
        try {
          if (await tempZip.exists()) await tempZip.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _zipExporting = false);
    }
  }

  Future<void> _restoreFullZip() async {
    if (_zipExporting || _zipRestoring) return;
    setState(() => _zipRestoring = true);
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: false,
        allowMultiple: false,
      );
      if (res == null || res.files.isEmpty) return;
      final path = res.files.first.path;
      if (path == null || path.isEmpty) {
        throw const FormatException('Could not access the selected file path.');
      }
      if (!path.toLowerCase().endsWith('.zip')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Select a valid .zip backup file.'),
            ),
          );
        }
        return;
      }

      final restored = await StorageService.restoreFullZipBackup(path);
      if (restored == null) {
        _showBackupErrorDialog(
          'Restore Backup Failed',
          'Invalid Tella full backup (.zip) file.',
        );
        return;
      }

      int addedMoments = restored.moments.length;
      int addedArt = restored.artItems.length;
      if (widget.onRestoreFullBackup != null) {
        final counts = await widget.onRestoreFullBackup!(restored);
        addedMoments = counts.moments;
        addedArt = counts.artworks;
      } else {
        await widget.onImportArchive(restored);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Restored $addedMoments quotes & $addedArt artworks'),
          ),
        );
      }
    } catch (e) {
      _showBackupErrorDialog('Restore Backup Failed', e);
    } finally {
      if (mounted) setState(() => _zipRestoring = false);
    }
  }

  Future<void> _exportBackup() async {
    final jsonStr = StorageService.buildBackupJson(
      widget.folders,
      widget.moments,
      artAlbums: widget.artAlbums,
      artItems: widget.artItems,
    );
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Tella Backup',
      fileName: 'tella_v3_backup.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: Uint8List.fromList(utf8.encode(jsonStr)),
    );
    if (path != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('JSON backup saved')),
      );
    }
  }

  Future<void> _importBackup() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      allowMultiple: false,
    );
    if (res == null || res.files.isEmpty) return;
    final path = res.files.first.path;
    if (path == null) return;

    final raw = await File(path).readAsString();
    final parsed = StorageService.parseBackupJson(raw);
    if (parsed == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invalid Tella backup file.')),
        );
      }
      return;
    }

    await widget.onImportArchive(parsed);
    if (mounted) {
      final hasArt = parsed.artAlbums.isNotEmpty || parsed.artItems.isNotEmpty;
      final summary = hasArt
          ? 'Restored ${parsed.folders.length} folders, ${parsed.moments.length} quotes, ${parsed.artAlbums.length} albums & ${parsed.artItems.length} art entries'
          : 'Restored ${parsed.folders.length} folders & ${parsed.moments.length} quotes';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(summary)),
      );
    }
  }

  Widget _section({required String title, required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: TellaTokens.surfaceElevated,
        borderRadius: BorderRadius.circular(TellaTokens.rCard),
        border: Border.all(color: TellaTokens.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: TellaType.mono(
              size: 10.5,
              color: TellaTokens.textMuted,
              letterSpacing: 0.9,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final s = widget.settings;

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 108),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Settings', style: TellaType.header(size: 24)),
                const SizedBox(height: 2),
                Text(
                  'Tella 4.0.0',
                  style: TellaType.mono(
                    size: 11.5,
                    color: TellaTokens.textMuted,
                  ),
                ),
              ],
            ),
          ),

          // Restrained Accent Swatches
          _section(
            title: 'Accent',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: TellaThemes.all.map((theme) {
                final selected = theme.id == s.accentId;
                return GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.onUpdateSettings(s.copyWith(accentId: theme.id));
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? theme.accentSoft
                          : TellaTokens.surfaceInteractive,
                      borderRadius: BorderRadius.circular(TellaTokens.rControl),
                      border: Border.all(
                        color: selected
                            ? theme.accent.withAlpha(150)
                            : TellaTokens.hairline,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: theme.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          theme.name,
                          style: TextStyle(
                            color: selected
                                ? TellaTokens.textPrimary
                                : TellaTokens.textSecondary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),

          // Wallpaper & Scrim
          _section(
            title: 'Wallpaper',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: TellaTokens.textPrimary,
                          side: const BorderSide(
                            color: TellaTokens.hairlineStrong,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(TellaTokens.rControl),
                          ),
                        ),
                        onPressed: _pickWallpaper,
                        icon: Icon(
                          Icons.wallpaper_rounded,
                          size: 17,
                          color: p.accent,
                        ),
                        label: Text(
                          s.wallpaperPath == null ? 'Choose image' : 'Change image',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                    if (s.wallpaperPath != null) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: TellaTokens.textSecondary,
                          side: const BorderSide(color: TellaTokens.hairline),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(TellaTokens.rControl),
                          ),
                        ),
                        onPressed: () => widget
                            .onUpdateSettings(s.copyWith(clearWallpaper: true)),
                        child: const Text('Clear', style: TextStyle(fontSize: 13)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text(
                      'Blur',
                      style: TextStyle(
                        color: TellaTokens.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      s.wallpaperBlur.toStringAsFixed(0),
                      style: TellaType.mono(size: 11.5, color: p.accent),
                    ),
                  ],
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    activeTrackColor: p.accent,
                    inactiveTrackColor: Colors.white.withAlpha(20),
                    thumbColor: p.accent,
                  ),
                  child: Slider(
                    value: s.wallpaperBlur.clamp(0, 28),
                    min: 0,
                    max: 28,
                    onChanged: (v) =>
                        widget.onUpdateSettings(s.copyWith(wallpaperBlur: v)),
                  ),
                ),
                Row(
                  children: [
                    const Text(
                      'Scrim opacity',
                      style: TextStyle(
                        color: TellaTokens.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${(s.wallpaperDim * 100).round()}%',
                      style: TellaType.mono(size: 11.5, color: p.accent),
                    ),
                  ],
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    activeTrackColor: p.accent,
                    inactiveTrackColor: Colors.white.withAlpha(20),
                    thumbColor: p.accent,
                  ),
                  child: Slider(
                    value: s.wallpaperDim.clamp(0.30, 0.94),
                    min: 0.30,
                    max: 0.94,
                    onChanged: (v) =>
                        widget.onUpdateSettings(s.copyWith(wallpaperDim: v)),
                  ),
                ),
              ],
            ),
          ),

          // Extractor Defaults
          _section(
            title: 'Search Engine',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Context paragraphs',
                  style: TextStyle(
                    color: TellaTokens.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [1, 2, 3].map((ctxVal) {
                    final active = s.contextParagraphs == ctxVal;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: ctxVal < 3 ? 8 : 0),
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            widget.onUpdateSettings(
                              s.copyWith(contextParagraphs: ctxVal),
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: active
                                  ? p.accentSoft
                                  : TellaTokens.surfaceInteractive,
                              borderRadius:
                                  BorderRadius.circular(TellaTokens.rControl),
                              border: Border.all(
                                color: active
                                    ? p.accent.withAlpha(140)
                                    : TellaTokens.hairline,
                              ),
                            ),
                            child: Text(
                              '±$ctxVal',
                              style: TellaType.mono(
                                size: 12,
                                color: active
                                    ? p.accent
                                    : TellaTokens.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Preset keywords',
                  style: TextStyle(
                    color: TellaTokens.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _presetCtrl,
                  style: const TextStyle(
                    color: TellaTokens.textPrimary,
                    fontSize: 13,
                  ),
                  onSubmitted: (v) {
                    if (v.trim().isNotEmpty) {
                      widget.onUpdateSettings(
                        s.copyWith(satellaPreset: v.trim()),
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Preset saved')),
                      );
                    }
                  },
                  decoration: InputDecoration(
                    hintText: 'Comma-separated keywords',
                    suffixIcon: IconButton(
                      icon: Icon(Icons.check_rounded, size: 18, color: p.accent),
                      onPressed: () {
                        final v = _presetCtrl.text.trim();
                        if (v.isNotEmpty) {
                          widget.onUpdateSettings(s.copyWith(satellaPreset: v));
                          FocusScope.of(context).unfocus();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Preset saved')),
                          );
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Full Lossless Backup (.zip)
          _section(
            title: 'Full Backup (Quotes + Art)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Streaming uncompressed .zip archive with quotes, metadata, and original artwork files.',
                  style: TextStyle(
                    color: TellaTokens.textSecondary,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      foregroundColor: p.onAccent,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(TellaTokens.rControl),
                      ),
                    ),
                    onPressed:
                        (_zipExporting || _zipRestoring) ? null : _exportFullZip,
                    icon: _zipExporting
                        ? SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.onAccent,
                            ),
                          )
                        : const Icon(Icons.archive_outlined, size: 17),
                    label: Text(
                      _zipExporting
                          ? 'Exporting backup'
                          : 'Export Full Backup (.zip)',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: TellaTokens.textPrimary,
                      side: const BorderSide(color: TellaTokens.hairlineStrong),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(TellaTokens.rControl),
                      ),
                    ),
                    onPressed:
                        (_zipExporting || _zipRestoring) ? null : _restoreFullZip,
                    icon: _zipRestoring
                        ? SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.accent,
                            ),
                          )
                        : const Icon(Icons.unarchive_outlined, size: 17),
                    label: Text(
                      _zipRestoring
                          ? 'Restoring backup'
                          : 'Restore Full Backup (.zip)',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // JSON Archive Backup (v2 compatible)
          _section(
            title: 'JSON Archive',
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: TellaTokens.textPrimary,
                      side: const BorderSide(color: TellaTokens.hairlineStrong),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(TellaTokens.rControl),
                      ),
                    ),
                    onPressed: _exportBackup,
                    icon: Icon(
                      Icons.backup_outlined,
                      size: 17,
                      color: p.accent,
                    ),
                    label: const Text(
                      'Export JSON',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: TellaTokens.textSecondary,
                      side: const BorderSide(color: TellaTokens.hairline),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(TellaTokens.rControl),
                      ),
                    ),
                    onPressed: _importBackup,
                    icon: const Icon(Icons.restore_rounded, size: 17),
                    label: const Text(
                      'Restore JSON',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
