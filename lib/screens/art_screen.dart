import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../models/app_models.dart';
import '../services/storage_service.dart';
import '../theme/tella_theme.dart';

class ArtScreen extends StatefulWidget {
  final TellaAccent palette;
  final List<ArtAlbum> albums;
  final List<ArtItem> items;
  final String? currentWallpaperPath;
  final Future<ArtAlbum> Function(String name) onCreateAlbum;
  final Future<void> Function(String albumId, String newName) onRenameAlbum;
  final Future<void> Function(String albumId, bool deleteItems) onDeleteAlbum;
  final Future<void> Function(List<ArtItem> added) onAddArtItems;
  final Future<void> Function(ArtItem updated) onUpdateArtItem;
  final Future<void> Function(String itemId, {bool deleteFile}) onDeleteArtItem;
  final Future<void> Function(ArtItem restored) onRestoreArtItem;
  final Future<void> Function(String path) onSetWallpaper;
  final Future<void> Function(String path) onClearWallpaperIfMatches;

  const ArtScreen({
    super.key,
    required this.palette,
    required this.albums,
    required this.items,
    required this.currentWallpaperPath,
    required this.onCreateAlbum,
    required this.onRenameAlbum,
    required this.onDeleteAlbum,
    required this.onAddArtItems,
    required this.onUpdateArtItem,
    required this.onDeleteArtItem,
    required this.onRestoreArtItem,
    required this.onSetWallpaper,
    required this.onClearWallpaperIfMatches,
  });

  @override
  State<ArtScreen> createState() => _ArtScreenState();
}

class _ArtScreenState extends State<ArtScreen> {
  String? _selectedAlbumId;
  String _searchQuery = '';
  bool _showSearch = false;
  bool _importing = false;
  int _columns = 2;

  ArtAlbum? get _activeAlbum {
    if (_selectedAlbumId == null) return null;
    for (final a in widget.albums) {
      if (a.id == _selectedAlbumId) return a;
    }
    return null;
  }

  String _albumNameById(String id) {
    for (final a in widget.albums) {
      if (a.id == id) return a.name;
    }
    return 'Uncategorized';
  }

  int _countForAlbum(String albumId) {
    return widget.items.where((i) => i.albumId == albumId).length;
  }

  List<ArtItem> get _filteredItems {
    final q = _searchQuery.trim().toLowerCase();
    return widget.items.where((item) {
      if (_selectedAlbumId != null && item.albumId != _selectedAlbumId) {
        return false;
      }
      if (q.isEmpty) return true;
      final albumName = _albumNameById(item.albumId).toLowerCase();
      return item.title.toLowerCase().contains(q) ||
          item.artist.toLowerCase().contains(q) ||
          item.note.toLowerCase().contains(q) ||
          albumName.contains(q);
    }).toList();
  }

  String _cleanTitleFromFileName(String name) {
    final noExt = name.replaceAll(RegExp(r'\.[^.]+$'), '');
    final spaced = noExt.replaceAll(RegExp(r'[_-]+'), ' ').trim();
    return spaced.isEmpty ? 'Untitled' : spaced;
  }

  Future<void> _importArtworks() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: true,
      compressionQuality: 0,
    );
    if (res == null || res.files.isEmpty) return;

    setState(() => _importing = true);

    String targetAlbumId = _selectedAlbumId ??
        (widget.albums.isNotEmpty ? widget.albums.first.id : '');
    if (targetAlbumId.isEmpty) {
      final created = await widget.onCreateAlbum('Satella');
      targetAlbumId = created.id;
    }

    final added = <ArtItem>[];
    for (final pf in res.files) {
      final srcPath = pf.path;
      if (srcPath == null) continue;
      final srcFile = File(srcPath);
      if (!await srcFile.exists()) continue;

      try {
        final destPath = await StorageService.importArtCopy(
          srcPath,
          fileName: pf.name,
        );
        final now = DateTime.now().microsecondsSinceEpoch;
        added.add(
          ArtItem(
            id: 'art_$now',
            albumId: targetAlbumId,
            title: _cleanTitleFromFileName(pf.name),
            filePath: destPath,
            createdAtMs: now,
          ),
        );
      } catch (_) {}
    }

    if (added.isNotEmpty) {
      await widget.onAddArtItems(added);
      HapticFeedback.selectionClick();
    }

    if (!mounted) return;
    setState(() => _importing = false);
    if (added.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported ${added.length} ${added.length == 1 ? "image" : "images"}',
          ),
        ),
      );
    }
  }

  Future<void> _showCreateAlbumDialog() async {
    final ctrl = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('New Album', style: TellaType.header(size: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: TellaTokens.textPrimary),
          decoration: const InputDecoration(hintText: 'Album name'),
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
      final album = await widget.onCreateAlbum(created);
      if (mounted) {
        setState(() => _selectedAlbumId = album.id);
      }
    }
  }

  Future<void> _showAlbumOptions(ArtAlbum album) async {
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
            Text(album.name, style: TellaType.header(size: 16)),
            const SizedBox(height: 10),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.edit_outlined,
                size: 19,
                color: widget.palette.accent,
              ),
              title: const Text('Rename album'),
              onTap: () async {
                Navigator.pop(ctx);
                final ctrl = TextEditingController(text: album.name);
                final newName = await showDialog<String>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: Text('Rename Album', style: TellaType.header(size: 16)),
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
                  await widget.onRenameAlbum(album.id, newName);
                }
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
                'Delete album',
                style: TextStyle(color: TellaTokens.danger),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final count = _countForAlbum(album.id);
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: Text(
                      'Delete "${album.name}"?',
                      style: TellaType.header(size: 16),
                    ),
                    content: Text(
                      count == 0
                          ? 'This empty album will be removed.'
                          : 'Removes this album and $count ${count == 1 ? "image" : "images"}.',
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
                  if (_selectedAlbumId == album.id) {
                    setState(() => _selectedAlbumId = null);
                  }
                  await widget.onDeleteAlbum(album.id, true);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteWithUndo(ArtItem item) async {
    await widget.onDeleteArtItem(item.id, deleteFile: false);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(
      SnackBar(
        content: Text('Removed ${item.title}'),
        action: SnackBarAction(
          label: 'Undo',
          textColor: widget.palette.accent,
          onPressed: () {
            widget.onRestoreArtItem(item);
          },
        ),
      ),
    );
    final reason = await controller.closed;
    if (reason != SnackBarClosedReason.action) {
      await widget.onClearWallpaperIfMatches(item.filePath);
      try {
        final f = File(item.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  void _openViewer(List<ArtItem> items, int initialIndex) {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, anim, __) => FadeTransition(
          opacity: anim,
          child: _ArtVaultViewer(
            palette: widget.palette,
            initialItems: items,
            initialIndex: initialIndex,
            albums: widget.albums,
            initialWallpaperPath: widget.currentWallpaperPath,
            onUpdateItem: widget.onUpdateArtItem,
            onSetWallpaper: widget.onSetWallpaper,
            onDeleteItem: _deleteWithUndo,
          ),
        ),
      ),
    );
  }

  Widget _albumChip({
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

  Widget _buildMasonryTile(List<ArtItem> list, int index) {
    final item = list[index];
    final file = File(item.filePath);

    return GestureDetector(
      onTap: () => _openViewer(list, index),
      child: Hero(
        tag: 'art_${item.id}',
        child: Container(
          decoration: BoxDecoration(
            color: widget.palette.cardBase.withAlpha(205),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withAlpha(22)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.file(
            file,
            fit: BoxFit.fitWidth,
            cacheWidth: 540,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => AspectRatio(
              aspectRatio: 0.8,
              child: Container(
                color: widget.palette.cardBase.withAlpha(205),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.broken_image_outlined,
                  size: 24,
                  color: Color(0xFFA09BAE),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final list = _filteredItems;
    final activeAlbum = _activeAlbum;

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // v3.1.1 Dark-Glass Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 14, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activeAlbum?.name ?? 'Art',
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
                            '${list.length} ${list.length == 1 ? "artwork" : "artworks"} • ${widget.albums.length} ${widget.albums.length == 1 ? "album" : "albums"}',
                            style: TextStyle(
                              color: Colors.white.withAlpha(145),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: _columns == 2 ? '3 columns' : '2 columns',
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        setState(() => _columns = _columns == 2 ? 3 : 2);
                      },
                      icon: Icon(
                        _columns == 2
                            ? Icons.grid_view_rounded
                            : Icons.view_column_outlined,
                        color: p.accent,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Search artwork',
                      onPressed: () => setState(() {
                        _showSearch = !_showSearch;
                        if (!_showSearch) _searchQuery = '';
                      }),
                      icon: Icon(
                        _showSearch ? Icons.close_rounded : Icons.search_rounded,
                        color: p.accent,
                      ),
                    ),
                    if (activeAlbum != null)
                      IconButton(
                        tooltip: 'Album options',
                        onPressed: () => _showAlbumOptions(activeAlbum),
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
                      hintText: 'Filter by title, artist, or note...',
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

              // Horizontal Glass Album Pill Bar
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _albumChip(
                      label: 'All (${widget.items.length})',
                      selected: _selectedAlbumId == null,
                      onTap: () => setState(() => _selectedAlbumId = null),
                    ),
                    const SizedBox(width: 8),
                    ...widget.albums.map((album) {
                      final count = _countForAlbum(album.id);
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _albumChip(
                          label: '${album.name} ($count)',
                          selected: _selectedAlbumId == album.id,
                          onTap: () =>
                              setState(() => _selectedAlbumId = album.id),
                          onLongPress: () => _showAlbumOptions(album),
                        ),
                      );
                    }),
                    GestureDetector(
                      onTap: _showCreateAlbumDialog,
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
                              'Album',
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

              // True Uncropped Masonry Grid
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 36),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.collections_outlined,
                                size: 42,
                                color: p.accent.withAlpha(185),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                activeAlbum == null
                                    ? 'No artwork saved yet'
                                    : 'No artwork in "${activeAlbum.name}"',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFF6F4FC),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Import illustrations and wallpapers losslessly into persistent app storage so they stay safe even if removed from your gallery.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(145),
                                  fontSize: 13.5,
                                  height: 1.45,
                                ),
                              ),
                              const SizedBox(height: 18),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: p.accent,
                                  foregroundColor: p.onAccent,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: _importing ? null : _importArtworks,
                                icon: const Icon(
                                  Icons.add_photo_alternate_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  _importing ? 'Saving...' : 'Import Images',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : MasonryGridView.count(
                        crossAxisCount: _columns,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                        padding: const EdgeInsets.fromLTRB(10, 2, 10, 130),
                        itemCount: list.length,
                        itemBuilder: (ctx, idx) => _buildMasonryTile(list, idx),
                      ),
              ),
            ],
          ),

          // Import FAB positioned cleanly above the floating pill nav bar
          if (list.isNotEmpty)
            Positioned(
              right: 18,
              bottom: 98,
              child: FloatingActionButton.extended(
                heroTag: 'tella_import_art',
                backgroundColor: p.accent,
                foregroundColor: p.onAccent,
                elevation: 4,
                onPressed: _importing ? null : _importArtworks,
                icon: _importing
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: p.onAccent,
                        ),
                      )
                    : const Icon(Icons.add_photo_alternate_outlined, size: 20),
                label: Text(
                  _importing ? 'Importing...' : 'Import Art',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ArtVaultViewer extends StatefulWidget {
  final TellaAccent palette;
  final List<ArtItem> initialItems;
  final int initialIndex;
  final List<ArtAlbum> albums;
  final String? initialWallpaperPath;
  final Future<void> Function(ArtItem updated) onUpdateItem;
  final Future<void> Function(String path) onSetWallpaper;
  final Future<void> Function(ArtItem item) onDeleteItem;

  const _ArtVaultViewer({
    required this.palette,
    required this.initialItems,
    required this.initialIndex,
    required this.albums,
    required this.initialWallpaperPath,
    required this.onUpdateItem,
    required this.onSetWallpaper,
    required this.onDeleteItem,
  });

  @override
  State<_ArtVaultViewer> createState() => _ArtVaultViewerState();
}

class _ArtVaultViewerState extends State<_ArtVaultViewer> {
  late List<ArtItem> _items;
  late PageController _pageCtrl;
  late int _currentIndex;
  String? _wallpaperPath;
  bool _showChrome = true;
  bool _isZoomed = false;
  double _dragOffsetY = 0.0;
  final Map<String, TransformationController> _zoomCtrls = {};
  final Map<String, ({int width, int height, int bytes})> _metaCache = {};

  @override
  void initState() {
    super.initState();
    _items = [...widget.initialItems];
    _currentIndex = widget.initialIndex.clamp(0, _items.length - 1);
    _wallpaperPath = widget.initialWallpaperPath;
    _pageCtrl = PageController(initialPage: _currentIndex);
    _loadMetadataFor(_items[_currentIndex]);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    for (final c in _zoomCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TransformationController _ctrlFor(String id) {
    return _zoomCtrls.putIfAbsent(id, () {
      final ctrl = TransformationController();
      ctrl.addListener(() {
        final scale = ctrl.value.getMaxScaleOnAxis();
        final zoomed = scale > 1.05;
        if (zoomed != _isZoomed && mounted) {
          setState(() => _isZoomed = zoomed);
        }
      });
      return ctrl;
    });
  }

  void _toggleDoubleTapZoom(ArtItem item) {
    final ctrl = _ctrlFor(item.id);
    if (ctrl.value.getMaxScaleOnAxis() > 1.05) {
      ctrl.value = Matrix4.identity();
    } else {
      ctrl.value = Matrix4.identity()..scaleByDouble(2.5, 2.5, 1.0, 1.0);
    }
  }

  String _albumNameById(String id) {
    for (final a in widget.albums) {
      if (a.id == id) return a.name;
    }
    return 'Uncategorized';
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<({int width, int height, int bytes})> _loadMetadataFor(
    ArtItem item,
  ) async {
    final cached = _metaCache[item.id];
    if (cached != null) return cached;
    int width = 0;
    int height = 0;
    int bytes = 0;
    try {
      final file = File(item.filePath);
      if (await file.exists()) {
        bytes = await file.length();
        final buffer = await ui.ImmutableBuffer.fromFilePath(item.filePath);
        try {
          final desc = await ui.ImageDescriptor.encoded(buffer);
          try {
            width = desc.width;
            height = desc.height;
          } finally {
            desc.dispose();
          }
        } finally {
          buffer.dispose();
        }
      }
    } catch (_) {}
    final info = (width: width, height: height, bytes: bytes);
    _metaCache[item.id] = info;
    return info;
  }

  Future<void> _showMetadataSheet(ArtItem item) async {
    final meta = await _loadMetadataFor(item);
    if (!mounted) return;
    final p = widget.palette;
    final isWp = _wallpaperPath == item.filePath;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF161320).withAlpha(232),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(
                  top: BorderSide(color: Colors.white.withAlpha(26)),
                ),
              ),
              padding: EdgeInsets.fromLTRB(
                20,
                14,
                20,
                MediaQuery.of(ctx).padding.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withAlpha(50),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    item.title,
                    style: const TextStyle(
                      color: Color(0xFFF6F4FC),
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (meta.width > 0 && meta.height > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: p.accentSoft.withAlpha(220),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.accent.withAlpha(70)),
                          ),
                          child: Text(
                            '${meta.width} × ${meta.height}',
                            style: TellaType.mono(size: 11, color: p.accent),
                          ),
                        ),
                      if (meta.bytes > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withAlpha(14),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.white.withAlpha(22),
                            ),
                          ),
                          child: Text(
                            _formatBytes(meta.bytes),
                            style: TellaType.mono(
                              size: 11,
                              color: const Color(0xFFD5D0E2),
                            ),
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(14),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.white.withAlpha(22),
                          ),
                        ),
                        child: Text(
                          _albumNameById(item.albumId),
                          style: TellaType.mono(
                            size: 11,
                            color: const Color(0xFFD5D0E2),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (item.artist.trim().isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      'ARTIST',
                      style: TextStyle(
                        color: Colors.white.withAlpha(120),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.artist.trim(),
                      style: const TextStyle(
                        color: Color(0xFFF3F0FA),
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                  if (item.note.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'NOTE',
                      style: TextStyle(
                        color: Colors.white.withAlpha(120),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.note.trim(),
                      style: const TextStyle(
                        color: Color(0xFFD5D0E2),
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Divider(height: 1, color: Colors.white.withAlpha(22)),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _sheetAction(
                        icon: Icons.edit_outlined,
                        label: 'Edit',
                        onTap: () {
                          Navigator.pop(ctx);
                          _showEditSheet(item);
                        },
                      ),
                      const SizedBox(width: 8),
                      _sheetAction(
                        icon: Icons.wallpaper_rounded,
                        label: isWp ? 'Active' : 'Wallpaper',
                        highlighted: isWp,
                        onTap: () {
                          Navigator.pop(ctx);
                          _setAsWallpaper(item);
                        },
                      ),
                      const SizedBox(width: 8),
                      _sheetAction(
                        icon: Icons.download_rounded,
                        label: 'Save',
                        onTap: () {
                          Navigator.pop(ctx);
                          _exportImage(item);
                        },
                      ),
                      const SizedBox(width: 8),
                      _sheetAction(
                        icon: Icons.delete_outline_rounded,
                        label: 'Delete',
                        color: TellaTokens.danger,
                        onTap: () {
                          Navigator.pop(ctx);
                          _deleteCurrent(item);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sheetAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
    bool highlighted = false,
  }) {
    final p = widget.palette;
    final fg = color ?? (highlighted ? p.accent : const Color(0xFFF3F0FA));
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: highlighted
                ? p.accentSoft.withAlpha(235)
                : Colors.white.withAlpha(12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: highlighted
                  ? p.accent.withAlpha(140)
                  : Colors.white.withAlpha(22),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: fg),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showEditSheet(ArtItem item) async {
    final titleCtrl = TextEditingController(text: item.title);
    final artistCtrl = TextEditingController(text: item.artist);
    final noteCtrl = TextEditingController(text: item.note);
    String pickedAlbumId = item.albumId;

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
            final p = widget.palette;
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(50),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Edit Artwork',
                      style: TextStyle(
                        color: p.accent,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (widget.albums.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: widget.albums.map((a) {
                          final selected = a.id == pickedAlbumId;
                          return ChoiceChip(
                            label: Text(a.name),
                            selected: selected,
                            selectedColor: p.accentSoft.withAlpha(240),
                            backgroundColor: Colors.white.withAlpha(10),
                            labelStyle: TextStyle(
                              color: selected
                                  ? p.accent
                                  : const Color(0xFFD5D0E2),
                              fontSize: 12.5,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w500,
                            ),
                            side: BorderSide(
                              color: selected
                                  ? p.accent.withAlpha(160)
                                  : Colors.white.withAlpha(22),
                            ),
                            onSelected: (_) =>
                                setSheetState(() => pickedAlbumId = a.id),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                    ],
                    TextField(
                      controller: titleCtrl,
                      style: const TextStyle(color: Color(0xFFF3F0FA)),
                      decoration: const InputDecoration(hintText: 'Title'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: artistCtrl,
                      style: const TextStyle(color: Color(0xFFF3F0FA)),
                      decoration:
                          const InputDecoration(hintText: 'Artist credit'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 3,
                      minLines: 2,
                      style: const TextStyle(color: Color(0xFFF3F0FA)),
                      decoration: const InputDecoration(hintText: 'Note'),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: p.onAccent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: () async {
                          final nextTitle = titleCtrl.text.trim().isEmpty
                              ? item.title
                              : titleCtrl.text.trim();
                          final updated = item.copyWith(
                            albumId: pickedAlbumId,
                            title: nextTitle,
                            artist: artistCtrl.text.trim(),
                            note: noteCtrl.text.trim(),
                          );
                          await widget.onUpdateItem(updated);
                          if (!mounted) return;
                          setState(() {
                            final idx = _items.indexWhere((i) => i.id == item.id);
                            if (idx != -1) _items[idx] = updated;
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        child: const Text(
                          'Save',
                          style: TextStyle(fontWeight: FontWeight.w700),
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

  Future<void> _exportImage(ArtItem item) async {
    final file = File(item.filePath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image file not found.')),
        );
      }
      return;
    }

    final dotIdx = item.filePath.lastIndexOf('.');
    String ext = 'png';
    if (dotIdx > 0 && dotIdx < item.filePath.length - 1) {
      final candidate = item.filePath.substring(dotIdx + 1).toLowerCase();
      if (RegExp(r'^[a-z0-9]{2,5}$').hasMatch(candidate) && candidate != 'img') {
        ext = candidate;
      }
    }
    final safeTitle = item.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    final name = safeTitle.isEmpty ? 'tella_art' : safeTitle;

    MimeType mime = MimeType.other;
    if (ext == 'png') mime = MimeType.png;
    if (ext == 'jpg' || ext == 'jpeg') mime = MimeType.jpeg;

    try {
      final saved = await FileSaver.instance.saveAs(
        name: name,
        filePath: item.filePath,
        fileExtension: ext,
        mimeType: mime,
        customMimeType: mime == MimeType.other ? 'image/$ext' : null,
      );
      if (saved != null && saved.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved losslessly to device')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e')),
        );
      }
    }
  }

  Future<void> _setAsWallpaper(ArtItem item) async {
    final file = File(item.filePath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image file not found.')),
        );
      }
      return;
    }
    await widget.onSetWallpaper(item.filePath);
    HapticFeedback.selectionClick();
    if (!mounted) return;
    setState(() => _wallpaperPath = item.filePath);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Wallpaper updated')),
    );
  }

  Future<void> _deleteCurrent(ArtItem item) async {
    final removedIndex = _currentIndex;
    if (_items.length <= 1) {
      Navigator.of(context).pop();
      await widget.onDeleteItem(item);
      return;
    }
    setState(() {
      _items.removeAt(removedIndex);
      if (_currentIndex >= _items.length) {
        _currentIndex = _items.length - 1;
      }
      _isZoomed = false;
    });
    _pageCtrl.jumpToPage(_currentIndex);
    await widget.onDeleteItem(item);
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      return const Scaffold(backgroundColor: Color(0xFF000000));
    }

    final current = _items[_currentIndex];
    final topPad = MediaQuery.of(context).padding.top;
    final bgOpacity = (1.0 - (_dragOffsetY.abs() / 320.0)).clamp(0.2, 1.0);

    return Scaffold(
      backgroundColor: Colors.black.withAlpha((bgOpacity * 255).round()),
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onVerticalDragUpdate: _isZoomed
                ? null
                : (details) {
                    setState(() {
                      _dragOffsetY += details.delta.dy;
                    });
                  },
            onVerticalDragEnd: _isZoomed
                ? null
                : (details) {
                    final velocity = details.primaryVelocity ?? 0;
                    if (_dragOffsetY > 110 || velocity > 650) {
                      Navigator.of(context).pop();
                    } else if (_dragOffsetY < -75 || velocity < -600) {
                      setState(() => _dragOffsetY = 0.0);
                      _showMetadataSheet(current);
                    } else {
                      setState(() => _dragOffsetY = 0.0);
                    }
                  },
            child: Transform.translate(
              offset: Offset(0, _dragOffsetY),
              child: PageView.builder(
                controller: _pageCtrl,
                physics: _isZoomed
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                itemCount: _items.length,
                onPageChanged: (idx) {
                  final prev = _zoomCtrls[_items[_currentIndex].id];
                  prev?.value = Matrix4.identity();
                  setState(() {
                    _currentIndex = idx;
                    _isZoomed = false;
                  });
                  _loadMetadataFor(_items[idx]);
                },
                itemBuilder: (ctx, idx) {
                  final item = _items[idx];
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _showChrome = !_showChrome),
                    onDoubleTap: () => _toggleDoubleTapZoom(item),
                    child: InteractiveViewer(
                      transformationController: _ctrlFor(item.id),
                      minScale: 1.0,
                      maxScale: 4.5,
                      panEnabled: _isZoomed,
                      child: Center(
                        child: Hero(
                          tag: 'art_${item.id}',
                          child: Image.file(
                            File(item.filePath),
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.high,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.broken_image_outlined,
                              size: 40,
                              color: TellaTokens.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),

          // Quiet Top Chrome
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showChrome || _dragOffsetY.abs() > 10,
              child: AnimatedOpacity(
                opacity: (_showChrome && _dragOffsetY.abs() <= 10) ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: Container(
                  padding: EdgeInsets.fromLTRB(6, topPad + 4, 6, 12),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xB8000000), Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          size: 21,
                          color: TellaTokens.textPrimary,
                        ),
                      ),
                      Text(
                        '${_currentIndex + 1} / ${_items.length}',
                        style: TellaType.mono(
                          size: 12,
                          color: TellaTokens.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Details',
                        onPressed: () => _showMetadataSheet(current),
                        icon: const Icon(
                          Icons.info_outline_rounded,
                          size: 20,
                          color: TellaTokens.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
