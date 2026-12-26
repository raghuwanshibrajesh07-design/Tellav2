import 'dart:io';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../services/storage_service.dart';
import '../theme/tella_theme.dart';
import '../widgets/scene_widgets.dart';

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
  String? _selectedAlbumId; // null = All
  String _searchQuery = '';
  bool _showSearch = false;
  bool _importing = false;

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
    return spaced.isEmpty ? 'Untitled Art' : spaced;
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
    }

    if (!mounted) return;
    setState(() => _importing = false);
    if (added.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${added.length} ${added.length == 1 ? "artwork" : "artworks"} to "${_albumNameById(targetAlbumId)}"',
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
        title: const Text(
          'New Album',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Color(0xFFF3F0FA)),
          decoration: InputDecoration(
            hintText: 'e.g. Wallpapers, Fanart, Manga Panels',
            hintStyle: TextStyle(color: Colors.white.withAlpha(90)),
          ),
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
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              album.name,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.edit_outlined, color: widget.palette.accent),
              title: const Text('Rename Album'),
              onTap: () async {
                Navigator.pop(ctx);
                final ctrl = TextEditingController(text: album.name);
                final newName = await showDialog<String>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('Rename Album'),
                    content: TextField(controller: ctrl, autofocus: true),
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
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: Color(0xFFEF8A97),
              ),
              title: const Text(
                'Delete Album',
                style: TextStyle(color: Color(0xFFEF8A97)),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final count = _countForAlbum(album.id);
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: Text('Delete "${album.name}"?'),
                    content: Text(
                      count == 0
                          ? 'This empty album will be removed.'
                          : 'This will remove the album and $count saved ${count == 1 ? "artwork" : "artworks"} inside it.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFB94A5A),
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
        content: Text('Removed "${item.title}"'),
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
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, anim, __) => FadeTransition(
          opacity: anim,
          child: _ArtViewerPage(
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
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? p.accentSoft.withAlpha(235) : p.cardBase.withAlpha(185),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? p.accent.withAlpha(155) : Colors.white.withAlpha(22),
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

  Widget _buildArtCard(List<ArtItem> list, int index, TellaAccent p) {
    final item = list[index];
    final file = File(item.filePath);
    final isWallpaper = widget.currentWallpaperPath == item.filePath;

    return GestureDetector(
      onTap: () => _openViewer(list, index),
      child: Container(
        decoration: BoxDecoration(
          color: p.cardBase.withAlpha(205),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isWallpaper
                ? p.accent.withAlpha(140)
                : Colors.white.withAlpha(22),
            width: isWallpaper ? 1.4 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              file,
              fit: BoxFit.cover,
              cacheWidth: 540,
              gaplessPlayback: true,
              frameBuilder: (ctx, child, frame, wasSync) {
                if (wasSync) return child;
                return AnimatedOpacity(
                  opacity: frame == null ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  child: child,
                );
              },
              errorBuilder: (_, __, ___) => Container(
                color: p.cardBase,
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.broken_image_outlined,
                      size: 32,
                      color: Colors.white.withAlpha(90),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'File missing',
                      style: TextStyle(
                        color: Colors.white.withAlpha(100),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (isWallpaper)
              Positioned(
                top: 8,
                right: 8,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF14111C).withAlpha(190),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.accent.withAlpha(120)),
                      ),
                      child: Icon(
                        Icons.wallpaper_rounded,
                        size: 14,
                        color: p.accent,
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(11, 28, 11, 10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      const Color(0xFF0C0912).withAlpha(220),
                    ],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFF6F4FC),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (item.artist.trim().isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        item.artist.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withAlpha(165),
                          fontSize: 11.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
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
              // Header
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
                      tooltip: 'Search artwork',
                      onPressed: () {
                        setState(() {
                          _showSearch = !_showSearch;
                          if (!_showSearch) _searchQuery = '';
                        });
                      },
                      icon: Icon(
                        _showSearch ? Icons.close_rounded : Icons.search_rounded,
                        color: const Color(0xFFD5D0E2),
                      ),
                    ),
                    if (activeAlbum != null)
                      IconButton(
                        tooltip: 'Album options',
                        onPressed: () => _showAlbumOptions(activeAlbum),
                        icon: const Icon(
                          Icons.more_vert_rounded,
                          color: Color(0xFFD5D0E2),
                        ),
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
                    ),
                  ),
                ),

              // Horizontal Album Pills (same glass pill bar as Saved tab)
              SizedBox(
                height: 42,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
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
                          onTap: () => setState(() => _selectedAlbumId = album.id),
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

              const SizedBox(height: 8),

              // 2-Column Artwork Grid or Empty State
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
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Import Tella illustrations and wallpapers into persistent app storage so they stay safe even if removed from your gallery.',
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
                                label: const Text(
                                  'Import Images',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 130),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.78,
                        ),
                        itemCount: list.length,
                        itemBuilder: (ctx, idx) => _buildArtCard(list, idx, p),
                      ),
              ),
            ],
          ),

          // Import FAB positioned cleanly above the floating nav bar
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
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: p.onAccent,
                        ),
                      )
                    : const Icon(Icons.add_photo_alternate_outlined, size: 20),
                label: Text(
                  _importing ? 'Saving...' : 'Import Art',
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

class _ArtViewerPage extends StatefulWidget {
  final TellaAccent palette;
  final List<ArtItem> initialItems;
  final int initialIndex;
  final List<ArtAlbum> albums;
  final String? initialWallpaperPath;
  final Future<void> Function(ArtItem updated) onUpdateItem;
  final Future<void> Function(String path) onSetWallpaper;
  final Future<void> Function(ArtItem item) onDeleteItem;

  const _ArtViewerPage({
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
  State<_ArtViewerPage> createState() => _ArtViewerPageState();
}

class _ArtViewerPageState extends State<_ArtViewerPage> {
  late List<ArtItem> _items;
  late PageController _pageCtrl;
  late int _currentIndex;
  String? _wallpaperPath;
  bool _showChrome = true;
  bool _isZoomed = false;
  final Map<String, TransformationController> _zoomCtrls = {};

  @override
  void initState() {
    super.initState();
    _items = [...widget.initialItems];
    _currentIndex = widget.initialIndex.clamp(0, _items.length - 1);
    _wallpaperPath = widget.initialWallpaperPath;
    _pageCtrl = PageController(initialPage: _currentIndex);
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
      ctrl.value = Matrix4.identity()..scaleByDouble(2.4, 2.4, 1.0, 1.0);
    }
  }

  String _albumNameById(String id) {
    for (final a in widget.albums) {
      if (a.id == id) return a.name;
    }
    return 'Uncategorized';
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
                          color: Colors.white.withAlpha(45),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Edit Artwork',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 14),
                    if (widget.albums.isNotEmpty) ...[
                      Text(
                        'ALBUM',
                        style: TextStyle(
                          color: Colors.white.withAlpha(130),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: widget.albums.map((a) {
                          final selected = a.id == pickedAlbumId;
                          return ChoiceChip(
                            label: Text(a.name),
                            selected: selected,
                            selectedColor: widget.palette.accentSoft,
                            backgroundColor: Colors.white.withAlpha(12),
                            labelStyle: TextStyle(
                              color: selected
                                  ? widget.palette.accent
                                  : const Color(0xFFD5D0E2),
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w500,
                            ),
                            side: BorderSide(
                              color: selected
                                  ? widget.palette.accent.withAlpha(140)
                                  : Colors.white.withAlpha(22),
                            ),
                            onSelected: (_) =>
                                setSheetState(() => pickedAlbumId = a.id),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                    ],
                    _editField(titleCtrl, 'Title'),
                    const SizedBox(height: 10),
                    _editField(artistCtrl, 'Artist credit (optional)'),
                    const SizedBox(height: 10),
                    _editField(noteCtrl, 'Note (optional)', maxLines: 3, minLines: 2),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: widget.palette.accent,
                          foregroundColor: widget.palette.onAccent,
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
                          'Save Changes',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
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

  Widget _editField(
    TextEditingController ctrl,
    String hint, {
    int maxLines = 1,
    int? minLines,
  }) {
    return TextField(
      controller: ctrl,
      maxLines: maxLines,
      minLines: minLines,
      style: const TextStyle(color: Color(0xFFF3F0FA), fontSize: 14),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.white.withAlpha(88), fontSize: 13.5),
        filled: true,
        fillColor: Colors.white.withAlpha(12),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withAlpha(20)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withAlpha(20)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: widget.palette.accent),
        ),
      ),
    );
  }

  Future<void> _exportImage(ArtItem item) async {
    final file = File(item.filePath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image file not found on device.')),
        );
      }
      return;
    }

    final bytes = await file.readAsBytes();
    final dotIdx = item.filePath.lastIndexOf('.');
    String ext = 'png';
    if (dotIdx > 0 && dotIdx < item.filePath.length - 1) {
      final candidate = item.filePath.substring(dotIdx + 1).toLowerCase();
      if (RegExp(r'^[a-z0-9]{2,5}$').hasMatch(candidate) && candidate != 'img') {
        ext = candidate;
      }
    }
    final safeTitle = item.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    final fileName = '${safeTitle.isEmpty ? "tella_art" : safeTitle}.$ext';

    final savedPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save Artwork',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: [ext],
      bytes: bytes,
    );

    if (savedPath != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Artwork saved to phone storage')),
      );
    }
  }

  Future<void> _setAsWallpaper(ArtItem item) async {
    final file = File(item.filePath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image file not found on device.')),
        );
      }
      return;
    }
    await widget.onSetWallpaper(item.filePath);
    if (!mounted) return;
    setState(() => _wallpaperPath = item.filePath);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Set as app wallpaper')),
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

  Widget _viewerActionBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
    bool highlighted = false,
  }) {
    final p = widget.palette;
    final fg = color ?? (highlighted ? p.accent : const Color(0xFFE6E1F2));
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: highlighted
                ? p.accentSoft.withAlpha(210)
                : Colors.white.withAlpha(12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: highlighted
                  ? p.accent.withAlpha(120)
                  : Colors.white.withAlpha(18),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: fg),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      return const Scaffold(backgroundColor: Color(0xFF09070D));
    }

    final p = widget.palette;
    final current = _items[_currentIndex];
    final isWp = _wallpaperPath == current.filePath;
    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: const Color(0xFF09070D),
      body: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _pageCtrl,
            physics: _isZoomed
                ? const NeverScrollableScrollPhysics()
                : const BouncingScrollPhysics(),
            itemCount: _items.length,
            onPageChanged: (idx) {
              // Reset zoom on previous image when swiping
              final prev = _zoomCtrls[_items[_currentIndex].id];
              prev?.value = Matrix4.identity();
              setState(() {
                _currentIndex = idx;
                _isZoomed = false;
              });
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
                    child: Image.file(
                      File(item.filePath),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            size: 48,
                            color: Colors.white.withAlpha(110),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Image file is missing from storage',
                            style: TextStyle(color: Colors.white.withAlpha(140)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),

          // Top Chrome Bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showChrome,
              child: AnimatedOpacity(
                opacity: _showChrome ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: Container(
                  padding: EdgeInsets.fromLTRB(12, topPad + 8, 12, 16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        const Color(0xFF09070D).withAlpha(220),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Color(0xFFF6F4FC),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${_currentIndex + 1} / ${_items.length}',
                        style: TextStyle(
                          color: Colors.white.withAlpha(200),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (isWp) TagPill(text: 'Wallpaper', palette: p),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Bottom Glass Info & Actions Bar
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: !_showChrome,
              child: AnimatedOpacity(
                opacity: _showChrome ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(14, 0, 14, bottomPad + 14),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF14111C).withAlpha(220),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: Colors.white.withAlpha(24)),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    current.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFF6F4FC),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                TagPill(
                                  text: _albumNameById(current.albumId),
                                  palette: p,
                                  subtle: true,
                                ),
                              ],
                            ),
                            if (current.artist.trim().isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                'Art by ${current.artist.trim()}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p.accent.withAlpha(225),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                            if (current.note.trim().isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                current.note.trim(),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(180),
                                  fontSize: 12.5,
                                  height: 1.4,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                _viewerActionBtn(
                                  icon: Icons.edit_outlined,
                                  label: 'Edit',
                                  onTap: () => _showEditSheet(current),
                                ),
                                const SizedBox(width: 8),
                                _viewerActionBtn(
                                  icon: Icons.wallpaper_rounded,
                                  label: isWp ? 'Active' : 'Wallpaper',
                                  highlighted: isWp,
                                  onTap: () => _setAsWallpaper(current),
                                ),
                                const SizedBox(width: 8),
                                _viewerActionBtn(
                                  icon: Icons.download_rounded,
                                  label: 'Export',
                                  onTap: () => _exportImage(current),
                                ),
                                const SizedBox(width: 8),
                                _viewerActionBtn(
                                  icon: Icons.delete_outline_rounded,
                                  label: 'Delete',
                                  color: const Color(0xFFEF8A97),
                                  onTap: () => _deleteCurrent(current),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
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
