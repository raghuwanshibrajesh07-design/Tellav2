import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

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
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _presetCtrl;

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
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null) return;

    final savedPath = await StorageService.saveWallpaperCopy(path);
    await widget.onUpdateSettings(widget.settings.copyWith(wallpaperPath: savedPath));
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
        const SnackBar(content: Text('Backup saved successfully')),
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
          ? 'Restored ${parsed.folders.length} folders, ${parsed.moments.length} moments, ${parsed.artAlbums.length} art albums & ${parsed.artItems.length} art entries'
          : 'Restored ${parsed.folders.length} folders & ${parsed.moments.length} moments';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(summary)),
      );
    }
  }

  Widget _sectionCard({required String title, required Widget child}) {
    final p = widget.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.cardBase.withAlpha(205),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withAlpha(22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              color: Colors.white.withAlpha(135),
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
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
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 115),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Settings',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: p.accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Tella v3 • Rust Native Core',
                  style: TextStyle(color: Colors.white.withAlpha(140), fontSize: 13),
                ),
              ],
            ),
          ),

          // Accent Theme Picker (with Tella first!)
          _sectionCard(
            title: 'Accent Theme',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: TellaThemes.all.map((theme) {
                final selected = theme.id == s.accentId;
                return GestureDetector(
                  onTap: () => widget.onUpdateSettings(s.copyWith(accentId: theme.id)),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: selected ? theme.accentSoft.withAlpha(240) : Colors.white.withAlpha(10),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: selected ? theme.accent : Colors.white.withAlpha(20),
                        width: selected ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: theme.accent,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: theme.accent.withAlpha(110),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          theme.name,
                          style: TextStyle(
                            color: selected ? theme.accent : const Color(0xFFE0DCEB),
                            fontSize: 13,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),

          // Wallpaper & Glass Controls
          _sectionCard(
            title: 'Wallpaper & Glass',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: p.onAccent,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: _pickWallpaper,
                        icon: const Icon(Icons.wallpaper_rounded, size: 18),
                        label: Text(
                          s.wallpaperPath == null ? 'Pick Wallpaper' : 'Change Wallpaper',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    if (s.wallpaperPath != null) ...[
                      const SizedBox(width: 10),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFD5D0E2),
                          side: BorderSide(color: Colors.white.withAlpha(35)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () =>
                            widget.onUpdateSettings(s.copyWith(clearWallpaper: true)),
                        child: const Text('Clear'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Background Blur', style: TextStyle(fontSize: 13.5)),
                    Text(
                      s.wallpaperBlur.toStringAsFixed(0),
                      style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                Slider(
                  value: s.wallpaperBlur.clamp(0, 28),
                  min: 0,
                  max: 28,
                  activeColor: p.accent,
                  onChanged: (v) => widget.onUpdateSettings(s.copyWith(wallpaperBlur: v)),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Overlay Dimmer', style: TextStyle(fontSize: 13.5)),
                    Text(
                      '${(s.wallpaperDim * 100).round()}%',
                      style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                Slider(
                  value: s.wallpaperDim.clamp(0.30, 0.90),
                  min: 0.30,
                  max: 0.90,
                  activeColor: p.accent,
                  onChanged: (v) => widget.onUpdateSettings(s.copyWith(wallpaperDim: v)),
                ),
              ],
            ),
          ),

          // Extractor Settings
          _sectionCard(
            title: 'Rust Extractor',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Context Paragraphs Around Matches', style: TextStyle(fontSize: 13.5)),
                const SizedBox(height: 8),
                Row(
                  children: [1, 2, 3].map((ctxVal) {
                    final active = s.contextParagraphs == ctxVal;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: ctxVal < 3 ? 8 : 0),
                        child: GestureDetector(
                          onTap: () =>
                              widget.onUpdateSettings(s.copyWith(contextParagraphs: ctxVal)),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: active ? p.accentSoft : Colors.white.withAlpha(10),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: active ? p.accent : Colors.white.withAlpha(20),
                              ),
                            ),
                            child: Text(
                              '±$ctxVal',
                              style: TextStyle(
                                color: active ? p.accent : const Color(0xFFD5D0E2),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const Text('Satella Preset Keywords', style: TextStyle(fontSize: 13.5)),
                const SizedBox(height: 8),
                TextField(
                  controller: _presetCtrl,
                  style: const TextStyle(color: Color(0xFFF3F0FA), fontSize: 13.5),
                  onSubmitted: (v) {
                    if (v.trim().isNotEmpty) {
                      widget.onUpdateSettings(s.copyWith(satellaPreset: v.trim()));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Satella preset updated')),
                      );
                    }
                  },
                  decoration: InputDecoration(
                    hintText: 'Comma-separated keywords',
                    filled: true,
                    fillColor: Colors.white.withAlpha(12),
                    suffixIcon: IconButton(
                      icon: Icon(Icons.check_rounded, color: p.accent),
                      onPressed: () {
                        final v = _presetCtrl.text.trim();
                        if (v.isNotEmpty) {
                          widget.onUpdateSettings(s.copyWith(satellaPreset: v));
                          FocusScope.of(context).unfocus();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Satella preset saved')),
                          );
                        }
                      },
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: Colors.white.withAlpha(20)),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Backup & Restore
          _sectionCard(
            title: 'Saved Archive Backup',
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.accent,
                      side: BorderSide(color: p.accent.withAlpha(110)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _exportBackup,
                    icon: const Icon(Icons.backup_outlined, size: 18),
                    label: const Text('Export JSON'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFE0DCEB),
                      side: BorderSide(color: Colors.white.withAlpha(35)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _importBackup,
                    icon: const Icon(Icons.restore_rounded, size: 18),
                    label: const Text('Restore JSON'),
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
