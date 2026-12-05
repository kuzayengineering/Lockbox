import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'common.dart';

/// Rename / new folder inside / delete, for a folder.
Future<void> folderAction(BuildContext context, AppState app, Folder f, String action) async {
  switch (action) {
    case 'rename':
      final name = await promptText(context, title: 'Rename folder', initial: f.name, ok: 'Rename');
      if (name != null && name.isNotEmpty) {
        f.name = name;
        await app.changed();
      }
    case 'sub':
      final name = await promptText(context, title: 'New folder inside ${f.name}', ok: 'Create');
      if (name != null && name.isNotEmpty) {
        app.vault.createFolder(name, parentId: f.id);
        await app.changed();
      }
    case 'delete':
      if (!context.mounted) return;
      final ok = await confirm(context,
          title: 'Delete folder “${f.name}”?',
          message: 'Its files and sub-folders are kept and move up one level.',
          ok: 'Delete folder');
      if (ok) {
        if (!app.showingFolders && app.query.folderId == f.id) {
          app.setQuery(app.query.copyWith(folderId: f.parentId));
        }
        app.vault.deleteFolder(f.id);
        await app.changed();
      }
  }
}

/// Asks for a name and creates a top-level folder.
Future<void> newFolder(BuildContext context, AppState app, {String? parentId}) async {
  final name = await promptText(context, title: 'New folder', ok: 'Create');
  if (name == null || name.isEmpty) return;
  app.vault.createFolder(name, parentId: parentId);
  await app.changed();
}

/// Grid of square folder covers (newest photo or video in each folder).
/// Pinch to show 2–4 per row; the order is chosen in the top bar.
class FoldersPage extends StatefulWidget {
  const FoldersPage({super.key});

  @override
  State<FoldersPage> createState() => _FoldersPageState();
}

class _FoldersPageState extends State<FoldersPage> {
  final _pointers = <int, Offset>{};
  double? _pinchStart;
  int _pinchCols = 2;

  double _spread() {
    final pts = _pointers.values.toList();
    return (pts[0] - pts[1]).distance;
  }

  void _move(PointerMoveEvent e, AppState app) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length != 2) return;
    if (_pinchStart == null) {
      _pinchStart = _spread();
      _pinchCols = app.settings.foldersColumns;
      return;
    }
    final ratio = _spread() / _pinchStart!;
    var cols = _pinchCols;
    if (ratio > 1.3) cols = _pinchCols - 1;
    if (ratio > 1.8) cols = _pinchCols - 2;
    if (ratio < 0.75) cols = _pinchCols + 1;
    if (ratio < 0.5) cols = _pinchCols + 2;
    cols = cols.clamp(2, 4);
    if (cols != app.settings.foldersColumns) {
      app.settings.foldersColumns = cols;
      app.changed(save: false);
    }
  }

  void _end(int id, AppState app) {
    _pointers.remove(id);
    if (_pinchStart != null && _pointers.length < 2) {
      _pinchStart = null;
      app.changed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (!app.isUnlocked) return const SizedBox.shrink();
    final data = app.vault.data;
    if (data.folders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.folder_outlined, size: 64, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text('No folders yet', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text('Tap “New folder” to make one.', textAlign: TextAlign.center),
          ]),
        ),
      );
    }

    // Per folder (sub-folders included): item count, cover (newest item)
    // and when something was last added.
    final byId = app.foldersById;
    final counts = <String, int>{};
    final covers = <String, MediaItem>{};
    final lastAdded = <String, DateTime>{};
    for (final i in data.items) {
      var id = i.folderId;
      var guard = 0;
      while (id != null && guard++ < 50) {
        counts[id] = (counts[id] ?? 0) + 1;
        final c = covers[id];
        if (c == null || _coverRank(i, c)) covers[id] = i;
        final l = lastAdded[id];
        if (l == null || i.addedAt.isAfter(l)) lastAdded[id] = i.addedAt;
        id = byId[id]?.parentId;
      }
    }
    final folders = sortFolders(data.folders, app.settings.foldersSort,
        counts: counts, lastAdded: lastAdded);

    final cols = app.settings.foldersColumns;
    final gap = cols >= 4 ? 8.0 : 12.0;
    return Listener(
      onPointerDown: (e) => _pointers[e.pointer] = e.position,
      onPointerMove: (e) => _move(e, app),
      onPointerUp: (e) => _end(e.pointer, app),
      onPointerCancel: (e) => _end(e.pointer, app),
      child: LayoutBuilder(builder: (context, box) {
        final tile = (box.maxWidth - 24 - gap * (cols - 1)) / cols;
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: gap,
            mainAxisSpacing: gap + 2,
            // square picture + name + count
            mainAxisExtent: tile + 6 + 40 * textScale,
          ),
          itemCount: folders.length,
          itemBuilder: (context, n) {
            final f = folders[n];
            final parent = f.parentId == null ? null : byId[f.parentId];
            return _FolderTile(
              folder: f,
              parentName: parent?.name,
              count: counts[f.id] ?? 0,
              cover: covers[f.id],
              small: cols >= 4,
            );
          },
        );
      }),
    );
  }
}

/// Folders in the Folders page order. Empty folders come last when sorting
/// by "recently added to"; ties go by name.
List<Folder> sortFolders(List<Folder> folders, FolderSort sort,
    {required Map<String, int> counts, required Map<String, DateTime> lastAdded}) {
  int byName(Folder a, Folder b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
  final out = [...folders];
  out.sort((a, b) {
    switch (sort) {
      case FolderSort.recent:
        final la = lastAdded[a.id], lb = lastAdded[b.id];
        if (la != null && lb != null && la != lb) return lb.compareTo(la);
        if ((la == null) != (lb == null)) return la == null ? 1 : -1;
      case FolderSort.items:
        final c = (counts[b.id] ?? 0).compareTo(counts[a.id] ?? 0);
        if (c != 0) return c;
      case FolderSort.name:
        break;
    }
    return byName(a, b);
  });
  return out;
}

/// Photos and videos make better covers than audio or documents; among
/// equals, the newest wins.
bool _coverRank(MediaItem a, MediaItem current) {
  int score(MediaItem i) => (i.kind == MediaKind.photo || i.kind == MediaKind.video) ? 1 : 0;
  if (score(a) != score(current)) return score(a) > score(current);
  return a.mediaDate.isAfter(current.mediaDate);
}

class _FolderTile extends StatelessWidget {
  const _FolderTile(
      {required this.folder, required this.count, this.cover, this.parentName, this.small = false});
  final bool small;
  final Folder folder;
  final int count;
  final MediaItem? cover;
  final String? parentName;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Future<void> actions() async {
      final v = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text(folder.name, style: Theme.of(ctx).textTheme.titleLarge)),
            ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Rename'),
                onTap: () => Navigator.pop(ctx, 'rename')),
            ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('New folder inside'),
                onTap: () => Navigator.pop(ctx, 'sub')),
            ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Delete folder'),
                onTap: () => Navigator.pop(ctx, 'delete')),
          ]),
        ),
      );
      if (v != null && context.mounted) await folderAction(context, app, folder, v);
    }

    final hasPicture = cover != null && cover!.thumbId != null;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => app.openFolderFromFolders(folder.id),
      onLongPress: actions,
      onSecondaryTap: actions,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 1,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(small ? 10 : 14),
            child: hasPicture
                ? MediaThumb(cover!)
                : Container(
                    color: scheme.surfaceContainerHighest,
                    alignment: Alignment.center,
                    child: Icon(
                        cover == null ? Icons.folder_outlined : itemIcon(cover!),
                        size: small ? 32 : 48,
                        color: scheme.primary),
                  ),
          ),
        ),
        const SizedBox(height: 6),
        Text(folder.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small ? theme.textTheme.labelMedium : theme.textTheme.titleSmall),
        Text(
          [if (parentName != null) 'in $parentName', '$count item${count == 1 ? '' : 's'}']
              .join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant, fontSize: small ? 11 : null),
        ),
      ]),
    );
  }
}
