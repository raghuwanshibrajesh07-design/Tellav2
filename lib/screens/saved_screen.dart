import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_models.dart';
import '../services/storage_service.dart';
import '../theme/tella_theme.dart';
import '../widgets/scene_widgets.dart';

class SavedScreen extends StatefulWidget {
  final TellaAccent palette;
  final List<SavedFolder> folders;
  final List<SavedMoment> moments;
  final bool useSerif;
  final Future<SavedFolder> Function(String name) onCreateFolder;
  final Future<void> Function(String folderId, String newName) onRenameFolder;
  final Future<void> Function(String folderId, bool deleteMoments)
      onDeleteFolder;
  final Future<void> Function({
    required String folderId,
    required String bookTag,
    required String chapterTitle,
    required String bodyText,
    required String note,
  }) onAddManualMoment;
  final Future<void> Function(SavedMoment updated) onUpdateMoment;
  final Future<void> Function(String momentId) onDeleteMoment;
  final Future<void> Function(SavedMoment restored) onRestoreMoment;

  const SavedScreen({
    super.key,
    required this.palette,
    required this.folders,
    required this.moments,
    this.useSerif = true,
    required this.onCreateFolder,
    required this.onRenameFolder,
    required this.onDeleteFolder,
    required this.onAddManualMoment,
    required this.onUpdateMoment,
    required this.onDeleteMoment,
    required this.onRestoreMoment,
  });

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  String? _selectedFolderId;
  String _searchQuery = '';
  bool _showSearch = false;

  SavedFolder? get _activeFolder {
    if (_selectedFolderId == null) return null;
    for (final f in widget.folders) {
      if (f.id == _selectedFolderId) return f;
    }
    return null;
  }

  String _folderNameById(String id) {
    for (final f in widget.folders) {
      if (f.id == id) return f.name;
    }
    return 'Uncategorized';
  }

  List<SavedMoment> get _filteredMoments {
    final q = _searchQuery.trim().toLowerCase();
    return widget.moments.where((m) {
      if (_selectedFolderId != null && m.folderId != _selectedFolderId) {
        return false;
      }
      if (q.isEmpty) return true;
      return m.chapterTitle.toLowerCase().contains(q) ||
          m.bookTag.toLowerCase().contains(q) ||
          m.note.toLowerCase().contains(q) ||
          m.plainText().toLowerCase().contains(q);
    }).toList();
  }

  int _countForFolder(String folderId) {
    return widget.moments.where((m) => m.folderId == folderId).length;
  }

  Future<void> _showCreateFolderDialog() async {
    final ctrl = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('New Folder', style: TellaType.header(size: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: TellaTokens.textPrimary),
          decoration: const InputDecoration(hintText: 'Folder name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.palette.accent,
              foregroundColor: widget.palette.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(TellaTokens.rControl),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (created != null && created.isNotEmpty) {
      final folder = await widget.onCreateFolder(created);
      if (mounted) {
        setState(() => _selectedFolderId = folder.id);
      }
    }
  }

  Future<void> _showFolderOptions(SavedFolder folder) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).padding.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(folder.name, style: TellaType.header(size: 16)),
            const SizedBox(height: 10),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.edit_outlined,
                size: 19,
                color: widget.palette.accent,
              ),
              title: const Text('Rename folder'),
              onTap: () async {
                Navigator.pop(ctx);
                final ctrl = TextEditingController(text: folder.name);
                final newName = await showDialog<String>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: Text('Rename Folder', style: TellaType.header(size: 16)),
                    content: TextField(
                      controller: ctrl,
                      autofocus: true,
                      style: const TextStyle(color: TellaTokens.textPrimary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: widget.palette.accent,
                          foregroundColor: widget.palette.onAccent,
                        ),
                        onPressed: () => Navigator.pop(dCtx, ctrl.text.trim()),
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                );
                if (newName != null && newName.isNotEmpty) {
                  await widget.onRenameFolder(folder.id, newName);
                }
              },
            ),
            const Divider(height: 1),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.ios_share_rounded,
                size: 19,
                color: widget.palette.accent,
              ),
              title: const Text('Export as .txt'),
              onTap: () {
                Navigator.pop(ctx);
                final list = widget.moments
                    .where((m) => m.folderId == folder.id)
                    .toList();
                _exportMoments(folder.name, list);
              },
            ),
            const Divider(height: 1),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.delete_outline_rounded,
                size: 19,
                color: TellaTokens.danger,
              ),
              title: const Text(
                'Delete folder',
                style: TextStyle(color: TellaTokens.danger),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final count = _countForFolder(folder.id);
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: Text(
                      'Delete "${folder.name}"?',
                      style: TellaType.header(size: 16),
                    ),
                    content: Text(
                      count == 0
                          ? 'This empty folder will be removed.'
                          : 'Removes this folder and $count ${count == 1 ? "quote" : "quotes"}.',
                      style: const TextStyle(color: TellaTokens.textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: TellaTokens.danger,
                          foregroundColor: TellaTokens.surfaceBase,
                        ),
                        onPressed: () => Navigator.pop(dCtx, true),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  if (_selectedFolderId == folder.id) {
                    setState(() => _selectedFolderId = null);
                  }
                  await widget.onDeleteFolder(folder.id, true);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddOrEditMomentSheet({SavedMoment? existing}) async {
    if (widget.folders.isEmpty) {
      await widget.onCreateFolder('Shadow Garden');
    }
    final defaultFolderId = existing?.folderId ??
        _selectedFolderId ??
        (widget.folders.isNotEmpty ? widget.folders.first.id : '');

    String pickedFolderId = defaultFolderId;
    String? pickedColor = existing?.highlightColor;
    final tagCtrl = TextEditingController(text: existing?.bookTag ?? '');
    final titleCtrl = TextEditingController(text: existing?.chapterTitle ?? '');
    final bodyCtrl = TextEditingController(text: existing?.plainText() ?? '');
    final noteCtrl = TextEditingController(text: existing?.note ?? '');

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 14,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 34,
                        height: 3.5,
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(42),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      existing == null ? 'New Quote' : 'Edit Quote',
                      style: TellaType.header(size: 16),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: widget.folders.map((f) {
                        final selected = f.id == pickedFolderId;
                        return ChoiceChip(
                          label: Text(f.name),
                          selected: selected,
                          selectedColor: widget.palette.accentSoft,
                          backgroundColor: TellaTokens.surfaceInteractive,
                          labelStyle: TextStyle(
                            color: selected
                                ? widget.palette.accent
                                : TellaTokens.textSecondary,
                            fontSize: 12.5,
                          ),
                          side: BorderSide(
                            color: selected
                                ? widget.palette.accent.withAlpha(130)
                                : TellaTokens.hairline,
                          ),
                          onSelected: (_) =>
                              setSheetState(() => pickedFolderId = f.id),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        for (final opt in [
                          (null, 'None', null),
                          ('amber', 'Amber', TellaTokens.inkAmber),
                          ('rose', 'Rose', TellaTokens.inkRose),
                          ('slate', 'Slate', TellaTokens.inkSlate),
                        ])
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                right: opt.$1 == 'slate' ? 0 : 6,
                              ),
                              child: GestureDetector(
                                onTap: () =>
                                    setSheetState(() => pickedColor = opt.$1),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 7),
                                  decoration: BoxDecoration(
                                    color: pickedColor == opt.$1 && opt.$3 != null
                                        ? opt.$3!.withAlpha(36)
                                        : TellaTokens.surfaceInteractive,
                                    borderRadius: BorderRadius.circular(
                                      TellaTokens.rControl,
                                    ),
                                    border: Border.all(
                                      color: pickedColor == opt.$1
                                          ? (opt.$3 ?? TellaTokens.textSecondary)
                                          : TellaTokens.hairline,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    opt.$2,
                                    style: TextStyle(
                                      color: pickedColor == opt.$1
                                          ? TellaTokens.textPrimary
                                          : TellaTokens.textSecondary,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        SizedBox(
                          width: 90,
                          child: TextField(
                            controller: tagCtrl,
                            style: const TextStyle(
                              color: TellaTokens.textPrimary,
                              fontSize: 13.5,
                            ),
                            decoration: const InputDecoration(hintText: 'Tag'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: titleCtrl,
                            style: const TextStyle(
                              color: TellaTokens.textPrimary,
                              fontSize: 13.5,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'Chapter or title',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: bodyCtrl,
                      maxLines: 6,
                      minLines: 4,
                      style: TellaType.prose(
                        size: 14.5,
                        height: 1.55,
                        color: TellaTokens.textPrimary,
                      ),
                      decoration: const InputDecoration(hintText: 'Excerpt'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 2,
                      style: const TextStyle(
                        color: TellaTokens.textPrimary,
                        fontSize: 13.5,
                      ),
                      decoration:
                          const InputDecoration(hintText: 'Note (optional)'),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: widget.palette.accent,
                          foregroundColor: widget.palette.onAccent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              TellaTokens.rControl,
                            ),
                          ),
                        ),
                        onPressed: () async {
                          final body = bodyCtrl.text.trim();
                          if (body.isEmpty) return;
                          final title = titleCtrl.text.trim().isEmpty
                              ? 'Saved Quote'
                              : titleCtrl.text.trim();
                          final tag = tagCtrl.text.trim();
                          final note = noteCtrl.text.trim();

                          if (existing == null) {
                            await widget.onAddManualMoment(
                              folderId: pickedFolderId,
                              bookTag: tag,
                              chapterTitle: title,
                              bodyText: body,
                              note: note,
                            );
                          } else {
                            final paras = body
                                .split(RegExp(r'\n\s*\n'))
                                .map((t) => t.trim())
                                .where((t) => t.isNotEmpty)
                                .map((t) => SceneParagraph(text: t, isHit: true))
                                .toList();
                            await widget.onUpdateMoment(
                              existing.copyWith(
                                folderId: pickedFolderId,
                                bookTag: tag,
                                chapterTitle: title,
                                paragraphs: paras,
                                note: note,
                                highlightColor: pickedColor,
                                clearHighlightColor: pickedColor == null,
                              ),
                            );
                          }
                          HapticFeedback.selectionClick();
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                        },
                        child: Text(
                          existing == null ? 'Save' : 'Update',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _exportMoments(String title, List<SavedMoment> list) async {
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No saved quotes to export.')),
      );
      return;
    }
    final text = StorageService.formatMomentsAsText(title, list);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).padding.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Export "$title"', style: TellaType.header(size: 16)),
            const SizedBox(height: 10),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.save_alt_rounded,
                size: 19,
                color: widget.palette.accent,
              ),
              title: const Text('Save as .txt'),
              onTap: () async {
                Navigator.pop(ctx);
                final safe = title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
                final path = await FilePicker.platform.saveFile(
                  dialogTitle: 'Export Folder',
                  fileName: 'tella_${safe.isEmpty ? "saved" : safe}.txt',
                  type: FileType.custom,
                  allowedExtensions: ['txt'],
                  bytes: Uint8List.fromList(utf8.encode(text)),
                );
                if (path != null && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Exported .txt')),
                  );
                }
              },
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.copy_all_rounded,
                size: 19,
                color: widget.palette.accent,
              ),
              title: const Text('Copy all to clipboard'),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: text));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Copied archive')),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _folderChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    final p = widget.palette;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color:
              selected ? p.accentSoft.withAlpha(235) : p.cardBase.withAlpha(185),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color:
                selected ? p.accent.withAlpha(155) : Colors.white.withAlpha(22),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? p.accent : const Color(0xFFD5D0E2),
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildMomentCard(SavedMoment m, TellaAccent p) {
    final folderName = _folderNameById(m.folderId);
    final inkColor = TellaTokens.highlightColorById(m.highlightColor);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: p.cardBase.withAlpha(205),
        borderRadius: BorderRadius.circular(18),
        border: Border(
          left: BorderSide(
            color: inkColor ?? Colors.white.withAlpha(22),
            width: inkColor != null ? 3.0 : 1.0,
          ),
          top: BorderSide(color: Colors.white.withAlpha(22)),
          right: BorderSide(color: Colors.white.withAlpha(22)),
          bottom: BorderSide(color: Colors.white.withAlpha(22)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (m.bookTag.isNotEmpty) ...[
                TagPill(text: m.bookTag, palette: p),
                const SizedBox(width: 6),
              ],
              if (_selectedFolderId == null) ...[
                TagPill(text: folderName, palette: p, subtle: true),
                const SizedBox(width: 6),
              ],
              if (m.isManual)
                Text(
                  'Manual',
                  style: TextStyle(
                    color: Colors.white.withAlpha(115),
                    fontSize: 11.5,
                  ),
                ),
              const Spacer(),
              GlassIconBtn(
                tooltip: 'Edit or move folder',
                icon: Icons.edit_outlined,
                onTap: () => _showAddOrEditMomentSheet(existing: m),
              ),
              const SizedBox(width: 6),
              GlassIconBtn(
                tooltip: 'Copy moment',
                icon: Icons.copy_rounded,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: m.plainText()));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied to clipboard')),
                  );
                },
              ),
              const SizedBox(width: 6),
              GlassIconBtn(
                tooltip: 'Delete moment',
                icon: Icons.delete_outline_rounded,
                iconColor: const Color(0xFFA09BAE),
                onTap: () async {
                  await widget.onDeleteMoment(m.id);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: const Text('Moment removed'),
                      action: SnackBarAction(
                        label: 'Undo',
                        textColor: p.accent,
                        onPressed: () => widget.onRestoreMoment(m),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.chapterTitle,
                  style: const TextStyle(
                    color: Color(0xFFF6F4FC),
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                  ),
                ),
                const SizedBox(height: 8),
                ...m.paragraphs.map(
                  (para) => HighlightedParagraph(
                    paragraph: para,
                    palette: p,
                    fontSize: 14.8,
                    lineHeight: 1.62,
                    useSerif: widget.useSerif,
                  ),
                ),
                if (m.note.trim().isNotEmpty) ...[
                  Divider(
                    height: 14,
                    color: Colors.white.withAlpha(20),
                  ),
                  Text(
                    m.note.trim(),
                    style: TellaType.prose(
                      size: 13,
                      height: 1.45,
                      color: inkColor ?? const Color(0xFFD5D0E2),
                      italic: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final list = _filteredMoments;
    final activeFolder = _activeFolder;

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // v3.1.1 Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 14, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activeFolder?.name ?? 'Saved',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: p.accent,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${list.length} ${list.length == 1 ? "moment" : "moments"} • ${widget.folders.length} ${widget.folders.length == 1 ? "folder" : "folders"}',
                            style: TextStyle(
                              color: Colors.white.withAlpha(145),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Search saved',
                      onPressed: () => setState(() {
                        _showSearch = !_showSearch;
                        if (!_showSearch) _searchQuery = '';
                      }),
                      icon: Icon(
                        _showSearch ? Icons.close_rounded : Icons.search_rounded,
                        color: p.accent,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Export saved',
                      onPressed: () =>
                          _exportMoments(activeFolder?.name ?? 'All Saved', list),
                      icon: Icon(Icons.ios_share_rounded, color: p.accent),
                    ),
                    if (activeFolder != null)
                      IconButton(
                        tooltip: 'Folder options',
                        onPressed: () => _showFolderOptions(activeFolder),
                        icon: Icon(Icons.more_horiz_rounded, color: p.accent),
                      ),
                  ],
                ),
              ),

              if (_showSearch)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    autofocus: true,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    style: const TextStyle(
                      color: Color(0xFFF3F0FA),
                      fontSize: 14,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Filter quotes, tags, or notes...',
                      hintStyle: TextStyle(color: Colors.white.withAlpha(90)),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: Colors.white.withAlpha(110),
                      ),
                      filled: true,
                      fillColor: p.cardBase.withAlpha(200),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(13),
                        borderSide: BorderSide(color: Colors.white.withAlpha(24)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(13),
                        borderSide: BorderSide(color: Colors.white.withAlpha(24)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(13),
                        borderSide: BorderSide(color: p.accent.withAlpha(160)),
                      ),
                    ),
                  ),
                ),

              // Horizontal Glass Folder Pill Bar
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _folderChip(
                      label: 'All (${widget.moments.length})',
                      selected: _selectedFolderId == null,
                      onTap: () => setState(() => _selectedFolderId = null),
                    ),
                    const SizedBox(width: 8),
                    ...widget.folders.map((folder) {
                      final count = _countForFolder(folder.id);
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _folderChip(
                          label: '${folder.name} ($count)',
                          selected: _selectedFolderId == folder.id,
                          onTap: () =>
                              setState(() => _selectedFolderId = folder.id),
                          onLongPress: () => _showFolderOptions(folder),
                        ),
                      );
                    }),
                    GestureDetector(
                      onTap: _showCreateFolderDialog,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(10),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: p.accent.withAlpha(85)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.add_rounded, size: 15, color: p.accent),
                            const SizedBox(width: 4),
                            Text(
                              'Folder',
                              style: TextStyle(
                                color: p.accent,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 36),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.bookmark_border_rounded,
                                size: 42,
                                color: p.accent.withAlpha(185),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                activeFolder == null
                                    ? 'No saved moments yet'
                                    : 'No moments in "${activeFolder.name}"',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFF6F4FC),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Clip paragraphs in the reader, save scenes from Extract, or tap Add Moment below.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(145),
                                  fontSize: 13.5,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 130),
                        itemCount: list.length,
                        itemBuilder: (ctx, idx) =>
                            _buildMomentCard(list[idx], p),
                      ),
              ),
            ],
          ),

          // Manual Add Floating Button positioned cleanly above floating pill nav
          Positioned(
            right: 18,
            bottom: 98,
            child: FloatingActionButton.extended(
              heroTag: 'tella_add_manual',
              backgroundColor: p.accent,
              foregroundColor: p.onAccent,
              elevation: 4,
              onPressed: () => _showAddOrEditMomentSheet(),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text(
                'Add Moment',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
