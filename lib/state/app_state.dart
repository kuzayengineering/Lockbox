// The app's central state: which vault is open, what the library grid shows,
// selection, background tasks and auto-lock.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/backup.dart';
import '../core/blob_format.dart' show BlobReader;
import '../core/compress_estimate.dart';
import '../core/crypto.dart' show randomId;
import '../core/embedded_tags.dart';
import '../core/inbox.dart' show inboxAvailable, inboxCount;
import '../core/updater.dart';
import '../core/mp4_probe.dart';
import '../core/library_query.dart';
import '../core/media_server.dart';
import '../core/models.dart';
import '../core/note_doc.dart';
import '../core/photo_rotate.dart';
import '../core/ultra_hdr.dart';
import '../core/vault.dart';
import '../platform/native.dart';
import '../platform/player.dart';
import 'importer.dart';

enum Phase { loading, setup, locked, unlocked }

enum RestoreDestination { original, defaultFolder, chooseFolder }

class TaskProgress {
  const TaskProgress(this.label, {this.done = 0, this.total = 0});
  final String label;
  final int done;
  final int total;
  double? get fraction => total <= 0 ? null : done / total;
}

class RestoreResult {
  int restored = 0;
  final failures = <String, String>{};
  final locations = <String>{};
  bool cancelled = false;
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState() {
    WidgetsBinding.instance.addObserver(this);
    Native.onPaused = _leftScreen;
    Native.onLeft = () {
      if (isUnlocked) lock();
    };
    Native.onShared = () => unawaited(addSharedFiles());
    Native.onCapture = () => unawaited(checkCaptureRequest());
    beforeLock.add(saveRotations);
  }

  Phase phase = Phase.loading;
  String? vaultDir;
  Vault? _vault;
  MediaServer? _server;
  MediaPlayer? _player;

  /// Progress of the current long task (import, restore, backup), if any.
  final task = ValueNotifier<TaskProgress?>(null);

  Vault get vault => _vault!;
  bool get isUnlocked => _vault != null && !_vault!.isLocked;
  VaultSettings get settings => vault.data.settings;

  // ----------------------------------------------------------- startup

  Future<File> get _configFile async =>
      File(p.join((await getApplicationSupportDirectory()).path, 'config.json'));

  // ------------------------------------------- sharing and the camera
  //
  // Files shared to Lockbox ("Share › Lockbox") and photos/videos from the
  // camera widget go into the Unsorted folder, without tags from their
  // names. No passcode is needed: while locked they go into the vault's
  // send-only inbox (inbox.dart), which joins the vault on the next unlock.

  /// A one-off message for the person (snack bar; on the lock screen it
  /// stays until unlocking).
  final notice = ValueNotifier<String?>(null);

  /// The camera widget needs photos/videos access first: the lock screen
  /// explains and offers "Allow".
  final cameraSetup = ValueNotifier<bool>(false);

  bool _sending = false;

  /// Files to add once unlocked (only if the vault has no inbox yet, i.e.
  /// before the first unlock after updating Lockbox).
  final _waiting = <PickedFile>[];

  /// Picks up files shared to Lockbox and sends them in.
  Future<void> addSharedFiles() async {
    if (phase == Phase.setup || phase == Phase.loading) return;
    final files = await Native.takeShared();
    if (files.isEmpty) return;
    await _sendIn(files,
        deleteOriginals: isUnlocked ? settings.deleteOriginalsOnImport : true,
        what: files.length == 1 ? 'The file' : '${files.length} files',
        keptNote: 'the originals are still in the app you shared from – delete them there '
            'if you don\'t want unprotected copies');
  }

  /// Camera widget / shortcut: asks Photo or Video (widget), or opens the
  /// camera straight away (shortcuts).
  Future<void> checkCaptureRequest() async {
    final kind = await Native.takeCaptureRequest();
    if (kind == null) return;
    if (kind == 'camera') {
      await openWidgetCamera();
    } else {
      await capture(kind);
    }
  }

  // ---- camera widget: the normal camera, then move the shots in
  //
  // The widget opens the phone's normal camera (photo/video switch, HDR).
  // Its shots are saved to the gallery; when the person comes back to
  // Lockbox, those taken since the widget was tapped are encrypted into
  // Lockbox and deleted from the gallery.

  bool _sweeping = false;

  /// Widget tapped: open the camera (after asking for photos/videos access
  /// the first time).
  Future<void> openWidgetCamera() async {
    if (phase == Phase.setup || phase == Phase.loading) {
      notice.value = 'Set up Lockbox first.';
      return;
    }
    if (!await Native.mediaAccess()) {
      notice.value = null;
      cameraSetup.value = true;
      return;
    }
    cameraSetup.value = false;
    try {
      await Native.openCamera();
    } catch (e) {
      notice.value = 'Couldn\'t open the camera: $e';
    }
  }

  /// "Allow" on the lock screen: ask Android for photos/videos access, then
  /// open the camera.
  Future<void> allowCameraAccess() async {
    if (await Native.mediaAccess(ask: true)) {
      await openWidgetCamera();
    } else {
      notice.value = 'Lockbox needs access to photos and videos (choose “Allow all”) to move '
          'camera shots out of the gallery.';
    }
  }

  /// Back from the camera: move the new shots into Lockbox and delete them
  /// from the gallery.
  Future<void> sweepCamera() async {
    if (!Native.isAndroid || _sweeping || _sending) return;
    if (phase != Phase.locked && phase != Phase.unlocked) return;
    final dir = vaultDir;
    if (!isUnlocked && (dir == null || !inboxAvailable(dir))) return; // after unlocking
    _sweeping = true;
    try {
      final shots = await Native.cameraShots();
      if (shots.isEmpty) {
        await Native.endCameraSession();
        return;
      }
      final r = await _sendIn(shots,
          deleteOriginals: false, what: shots.length == 1 ? 'The shot' : '${shots.length} shots');
      if (r == null) return; // queued; try again later
      final moved = [for (final f in shots) if (!r.failures.containsKey(f.name)) f.uri!];
      await Native.endCameraSession();
      if (moved.isEmpty) return;
      final n = moved.length;
      final what = n == 1 ? 'The photo/video' : '$n photos/videos';
      final deleted = await Native.deleteMedia(moved);
      final verb = n == 1 ? 'is' : 'are';
      final place = isUnlocked ? 'in Unsorted' : 'encrypted into Lockbox (in Unsorted when you unlock)';
      notice.value = deleted
          ? '$what $verb $place and removed from the gallery.'
          : '$what $verb $place, but $verb still in the gallery (deleting was cancelled). '
              'Delete ${n == 1 ? 'it' : 'them'} in Google Photos.';
      if (r.failures.isNotEmpty) {
        notice.value = '${notice.value} ${r.failures.length} could not be added and stayed in the gallery.';
      }
    } catch (e) {
      notice.value = 'Couldn\'t move the camera shots into Lockbox: $e';
    } finally {
      _sweeping = false;
    }
  }

  /// Takes a photo or video with the phone's camera app straight into
  /// Lockbox. Nothing is left in the gallery.
  Future<void> capture(String kind) async {
    if (phase == Phase.setup || phase == Phase.loading) {
      notice.value = 'Set up Lockbox first.';
      return;
    }
    final CapturedFile? c;
    try {
      c = await external(() => Native.capture(kind));
    } catch (e) {
      notice.value = 'Couldn\'t open the camera: $e';
      return;
    }
    if (c == null) return; // cancelled
    await _sendIn([c.file],
        deleteOriginals: true,
        what: kind == 'video' ? 'Video' : 'Photo',
        keptNote: c.elsewhere
            ? 'your camera app also kept a copy in its gallery – delete it there'
            : null);
    if (c.elsewhere && notice.value != null && !notice.value!.contains('gallery')) {
      notice.value = '${notice.value} · Your camera app also kept a copy in its gallery – delete it there.';
    }
  }

  /// Adds [files] to Unsorted (unlocked) or the inbox (locked). Returns the
  /// result, or null if they were queued for later.
  Future<ImportResult?> _sendIn(List<PickedFile> files,
      {required bool deleteOriginals, required String what, String? keptNote}) async {
    if (_sending) {
      _waiting.addAll(files);
      return null;
    }
    _sending = true;
    try {
      if (isUnlocked) {
        final unsorted = vault.topFolderNamed('Unsorted');
        final r = await importFiles(files,
            deleteOriginals: deleteOriginals, autoTag: false, intoFolder: unsorted.id);
        if (!isUnlocked) return r;
        setQuery(LibraryQuery(sort: query.sort, descending: query.descending, folderId: unsorted.id));
        notice.value = _summary('Added ${r.added} to Unsorted', r, keptNote);
        return r;
      }
      final dir = vaultDir;
      if (dir == null || !inboxAvailable(dir)) {
        _waiting.addAll(files);
        notice.value = '$what will be added when you unlock Lockbox.';
        return null;
      }
      task.value = TaskProgress('Encrypting into Lockbox…', total: files.length);
      final r = await Importer.toInbox(dir).run(files,
          deleteOriginals: deleteOriginals,
          autoTag: false,
          onProgress: (d, t, name) =>
              task.value = TaskProgress('Encrypting into Lockbox…', done: d, total: t));
      final waiting = inboxCount(dir);
      final head = r.added == 0
          ? 'Nothing was added'
          : '${r.added == 1 ? what : '${r.added} files'} encrypted into Lockbox. '
              '${waiting == 1 ? 'It' : 'They'} will be in Unsorted when you unlock';
      notice.value = _summary(head, r, keptNote);
      return r;
    } catch (e) {
      notice.value = 'Couldn\'t add to Lockbox: $e';
      return null;
    } finally {
      task.value = null;
      _sending = false;
      // Anything that arrived meanwhile.
      final dir = vaultDir;
      if (_waiting.isNotEmpty && (isUnlocked || (dir != null && inboxAvailable(dir)))) {
        final more = [..._waiting];
        _waiting.clear();
        unawaited(_sendIn(more, deleteOriginals: true, what: '${more.length} files'));
      }
    }
  }

  static String _summary(String head, ImportResult r, String? keptNote) {
    final parts = [head];
    if (r.originalsKept > 0 && keptNote != null) parts.add(keptNote);
    if (r.failures.isNotEmpty) parts.add('${r.failures.length} could not be added');
    return '${parts.join(' · ')}.';
  }

  /// On unlock: files sent while locked join the Unsorted folder.
  Future<void> _afterUnlock(Vault v) async {
    try {
      await v.ensureInbox();
      final adopted = await v.adoptInbox();
      if (adopted.isNotEmpty && _vault == v) {
        final unsorted = v.topFolderNamed('Unsorted');
        setQuery(LibraryQuery(sort: query.sort, descending: query.descending, folderId: unsorted.id));
        notice.value = '${adopted.length} item${adopted.length == 1 ? '' : 's'} added while Lockbox '
            'was locked ${adopted.length == 1 ? 'is' : 'are'} in Unsorted.';
      }
    } catch (_) {}
    if (_waiting.isNotEmpty && _vault == v) {
      final files = [..._waiting];
      _waiting.clear();
      await _sendIn(files, deleteOriginals: true, what: '${files.length} files');
    }
    await addSharedFiles();
    await sweepCamera();
  }

  /// Windows: small unencrypted settings file (vault folder, update check).
  Map<String, dynamic> _config = {};

  Future<void> _saveConfig() async {
    final cfg = await _configFile;
    await cfg.parent.create(recursive: true);
    await cfg.writeAsString(jsonEncode(_config));
  }

  Future<void> init() async {
    if (Native.isAndroid) {
      vaultDir = p.join((await getApplicationSupportDirectory()).path, 'vault');
    } else {
      try {
        final cfg = await _configFile;
        if (cfg.existsSync()) {
          _config = (jsonDecode(await cfg.readAsString()) as Map).cast<String, dynamic>();
          vaultDir = _config['vaultDir'] as String?;
        }
      } catch (_) {}
    }
    phase = vaultDir != null && Vault.existsAt(vaultDir!)
        ? Phase.locked
        : Phase.setup;
    notifyListeners();
    if (canUpdate && checkUpdatesOnStart) unawaited(checkForUpdates());
    // Opened by "Share › Lockbox" or the camera widget.
    unawaited(() async {
      // Photos/videos left behind if Lockbox was closed while the camera
      // was open: add them now rather than leave them unencrypted.
      final left = await Native.leftoverCaptures();
      if (left.isNotEmpty) {
        await _sendIn(left, deleteOriginals: true, what: '${left.length} photos/videos');
      }
      await addSharedFiles();
      await checkCaptureRequest();
    }());
  }

  // ----------------------------------------------------------- updates
  //
  // Windows only (Android updates come through Obtainium; the Android app
  // has no internet access at all).

  static const appVersion = String.fromEnvironment('LOCKBOX_VERSION');

  /// This copy can update itself (Windows release builds).
  bool get canUpdate => Platform.isWindows && appVersion.isNotEmpty;

  bool get checkUpdatesOnStart => (_config['checkUpdates'] as bool?) ?? true;

  Future<void> setCheckUpdatesOnStart(bool on) async {
    _config['checkUpdates'] = on;
    await _saveConfig();
    notifyListeners();
  }

  /// Update status shown in the update banner.
  final update = ValueNotifier<UpdateState?>(null);

  /// Looks for a newer Windows version. Returns a message for "Check now".
  Future<String> checkForUpdates() async {
    if (!canUpdate) return 'Updates are only checked in Windows release builds.';
    try {
      final u = await checkForUpdate(appVersion);
      if (u == null) return 'Lockbox $appVersion is the newest version.';
      update.value = UpdateState(u);
      return 'Lockbox ${u.version} is available.';
    } catch (_) {
      return 'Couldn\'t reach GitHub to check for updates.';
    }
  }

  /// Downloads and starts the installer, then closes Lockbox (it reopens
  /// when the update is installed).
  Future<void> installUpdate() async {
    final s = update.value;
    if (s == null || s.progress != null) return;
    update.value = UpdateState(s.info, progress: 0);
    try {
      final path = await downloadUpdate(s.info,
          onProgress: (f) => update.value = UpdateState(s.info, progress: f));
      await lock();
      await runInstaller(path);
      exit(0);
    } catch (e) {
      update.value = UpdateState(s.info, error: e is UpdateCheckFailed ? e.message : 'Download failed.');
    }
  }

  /// Suggested vault location on Windows.
  Future<String> defaultVaultDir() async {
    if (Native.isAndroid) {
      return p.join((await getApplicationSupportDirectory()).path, 'vault');
    }
    final docs = await getApplicationDocumentsDirectory();
    return p.join(docs.path, 'Lockbox Vault');
  }

  Future<void> _rememberVaultDir(String dir) async {
    vaultDir = dir;
    if (Native.isAndroid) return;
    _config['vaultDir'] = dir;
    await _saveConfig();
  }

  /// Windows: switch to a different existing vault folder.
  Future<bool> useExistingVault(String dir) async {
    if (!Vault.existsAt(dir)) return false;
    await _rememberVaultDir(dir);
    phase = Phase.locked;
    notifyListeners();
    return true;
  }

  Future<void> createVault(String passphrase, {String? dir}) async {
    final d = dir ?? await defaultVaultDir();
    final v = await Vault.create(d, passphrase);
    await _rememberVaultDir(d);
    await _opened(v);
  }

  /// Throws [WrongPassphraseException] on a bad passphrase.
  Future<void> unlock(String passphrase) async {
    final v = await Vault.open(vaultDir!, passphrase);
    await _opened(v);
  }

  /// Background work started by unlocking (tests wait for it to finish).
  final _afterOpen = <Future<void>>[];

  @visibleForTesting
  Future<void> backgroundDone() async {
    while (_afterOpen.isNotEmpty) {
      final all = List.of(_afterOpen);
      _afterOpen.clear();
      await Future.wait(all.map((f) => f.catchError((_) {})));
    }
  }

  Future<void> _opened(Vault v) async {
    _vault = v;
    // One-time clean-up of tags like "PXL_2026110612030045" that the first
    // version of the file-name rule created.
    if (v.data.settings.tagRulesVersion < 1) {
      v.removeInvalidAutoTags();
      v.data.settings.tagRulesVersion = 1;
      await v.save();
    }
    // One-time check of photos added before Ultra HDR support.
    if (v.data.settings.hdrScanVersion < 1) {
      _afterOpen.add(() async {
        final found = await v.scanUltraHdrPhotos();
        if (_vault != v) return;
        v.data.settings.hdrScanVersion = 1;
        if (found > 0) _invalidate();
        await changed();
      }());
    }
    if (!Native.isAndroid) {
      _server = await MediaServer.start(v.directory, v.masterKey.bytes);
    }
    selection.clear();
    // Start screen: Library, the Folders page, or the folder chosen in
    // Settings (if it still exists).
    final start = v.data.settings.startFolderId;
    final startExists = start != null && v.data.folders.any((f) => f.id == start);
    query = LibraryQuery(sort: SortField.dateTaken, folderId: startExists ? start : null);
    query = _sortedAsSaved(query);
    showingFolders = start == kStartFoldersPage;
    openedFromFolders = false;
    _invalidate();
    phase = Phase.unlocked;
    notifyListeners();
    notice.value = null;
    cameraSetup.value = false;
    // Files sent while locked join the vault; pending shares are added.
    _afterOpen.add(_afterUnlock(v));
  }

  /// Run just before locking, while the vault is still open (an open note
  /// saves what was typed).
  final beforeLock = <Future<void> Function()>{};

  Future<void> lock() async {
    if (_vault == null) return;
    await Future.wait([
      for (final f in List.of(beforeLock))
        Future.sync(f).timeout(const Duration(seconds: 5)).then((_) {}, onError: (_) {}),
    ]);
    if (_vault == null) return;
    if (compressProgress.value != null) await Native.cancelCompress();
    final v = _vault!;
    _vault = null;
    _rotateTimer?.cancel();
    pendingTurns.value = const {};
    await _player?.dispose();
    _player = null;
    await _server?.stop();
    _server = null;
    _thumbs.clear();
    _thumbLoads.clear();
    selection.clear();
    _results = null;
    // Keep anything added so far (e.g. an import that was interrupted).
    try {
      await v.save();
    } catch (_) {}
    await v.lock();
    phase = Phase.locked;
    notifyListeners();
  }

  bool get hasPlayer => _player != null;

  /// Tests: use [p] as the video/audio player.
  @visibleForTesting
  set debugPlayer(MediaPlayer p) => _player = p;

  /// The shared video/audio player (created on first use).
  MediaPlayer get player =>
      _player ??= MediaPlayer.create(vault, server: _server);

  // ----------------------------------------------------------- auto-lock
  //
  // Lockbox locks the moment it leaves the screen: home button, recent-apps
  // button, switching apps, or the screen turning off. On Android the signal
  // comes straight from the system (Native.onPaused); on Windows, when the
  // window is minimised. Pulling down the notification shade does not lock.

  int _externalActivity = 0;

  /// Runs [action] (e.g. a system file picker, or an import) without
  /// locking just because another screen opened on top of Lockbox. Leaving
  /// for real while it runs (Home, Recents, another app, screen off) still
  /// locks at once: Android watches for that (Native.onLeft). Callers must
  /// check [isUnlocked] afterwards.
  Future<T> external<T>(Future<T> Function() action) async {
    if (_externalActivity++ == 0) await Native.watchLeaving(true);
    try {
      return await action();
    } finally {
      if (--_externalActivity == 0) await Native.watchLeaving(false);
    }
  }

  void _leftScreen() {
    if (isUnlocked && _externalActivity == 0) lock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _leftScreen();
    }
    // Back from the camera opened by the widget.
    if (state == AppLifecycleState.resumed) unawaited(sweepCamera());
  }

  // ----------------------------------------------------------- library

  LibraryQuery query = const LibraryQuery();
  List<MediaItem>? _results;
  final selection = <String>{};

  List<MediaItem> get results {
    if (_results != null) return _results!;
    final v = vault;
    final scope = query.folderId == null
        ? null
        : (query.includeSubfolders
            ? v.folderAndDescendants(query.folderId!)
            : {query.folderId!});
    return _results = query.apply(v.data.items,
        folderScope: scope, tagsById: tagsById);
  }

  Map<String, Tag> get tagsById => {for (final t in vault.data.tags) t.id: t};
  Map<String, Folder> get foldersById =>
      {for (final f in vault.data.folders) f.id: f};

  void _invalidate() => _results = null;

  /// The Folders page (a grid of all folders) is showing instead of files.
  bool showingFolders = false;

  /// The open folder was opened from the Folders page (back returns there).
  bool openedFromFolders = false;

  void showFolders() {
    showingFolders = true;
    openedFromFolders = false;
    selection.clear();
    notifyListeners();
  }

  /// Opens [folderId] from the Folders page.
  void openFolderFromFolders(String folderId) {
    setQuery(LibraryQuery(sort: query.sort, descending: query.descending, folderId: folderId));
    openedFromFolders = true;
  }

  /// The view (layout, zoom, sort) of [folderId]: its own, else the default.
  ViewPrefs viewFor(String? folderId) =>
      (folderId == null ? null : settings.folderViews[folderId]) ?? settings.defaultView;

  /// [q] sorted the way its folder (or the Library) was last sorted.
  LibraryQuery _sortedAsSaved(LibraryQuery q) {
    final v = viewFor(q.folderId);
    final field = SortField.values.where((f) => f.name == v.sort).firstOrNull ?? SortField.dateTaken;
    return q.copyWith(sort: field, descending: v.descending);
  }

  void setQuery(LibraryQuery q) {
    if (q.folderId != query.folderId || showingFolders) {
      // Entering a folder (or the Library): sort it the way it was left.
      if (isUnlocked) q = _sortedAsSaved(q);
    } else if (isUnlocked && (q.sort != query.sort || q.descending != query.descending)) {
      // Sort changed here: remember it for this folder (or the Library).
      final id = q.folderId;
      final v = id == null
          ? settings.defaultView
          : (settings.folderViews[id] ??= settings.defaultView.copy());
      v
        ..sort = q.sort.name
        ..descending = q.descending;
      unawaited(vault.save());
    }
    if (q.folderId != query.folderId) openedFromFolders = false;
    showingFolders = false;
    query = q;
    _invalidate();
    notifyListeners();
  }

  /// Call after changing items/folders/tags directly.
  Future<void> changed({bool save = true}) async {
    _invalidate();
    notifyListeners();
    if (save) await vault.save();
  }

  void toggleSelect(String id) {
    selection.contains(id) ? selection.remove(id) : selection.add(id);
    notifyListeners();
  }

  /// Long-press on a date heading: select everything under it.
  void selectMany(Iterable<String> ids) {
    selection.addAll(ids);
    notifyListeners();
  }

  void unselectMany(Iterable<String> ids) {
    selection.removeAll(ids);
    notifyListeners();
  }

  void selectAll() {
    selection.addAll(results.map((i) => i.id));
    notifyListeners();
  }

  void clearSelection() {
    selection.clear();
    notifyListeners();
  }

  List<MediaItem> get selectedItems =>
      vault.data.items.where((i) => selection.contains(i.id)).toList();

  Future<void> setFavorite(Iterable<MediaItem> items, bool fav) async {
    for (final i in items) {
      i.favorite = fav;
    }
    await changed();
  }

  Future<void> addTag(Iterable<MediaItem> items, String tagId) async {
    for (final i in items) {
      i.tagIds.add(tagId);
    }
    await changed();
  }

  Future<void> removeTag(Iterable<MediaItem> items, String tagId) async {
    for (final i in items) {
      i.tagIds.remove(tagId);
    }
    await changed();
  }

  Future<void> moveTo(Iterable<MediaItem> items, String? folderId) async {
    for (final i in items) {
      i.folderId = folderId;
    }
    await changed();
  }

  Future<void> rename(MediaItem item, String name) async {
    item.name = name;
    await changed();
  }

  Future<void> deleteItems(Iterable<String> ids) async {
    final set = ids.toSet();
    for (final id in set) {
      _thumbs.remove(id);
    }
    selection.removeAll(set);
    await vault.deleteItems(set);
    await changed(save: false);
  }

  /// Fills in a missing duration once the player knows it.
  Future<void> learnDuration(MediaItem item, Duration d) async {
    if (item.durationMs == null && d > Duration.zero) {
      item.durationMs = d.inMilliseconds;
      await changed();
    }
  }

  // ----------------------------------------------------------- thumbnails

  final _thumbs = <String, Uint8List?>{}; // insertion-ordered = LRU
  final _thumbLoads = <String, Future<Uint8List?>>{};
  static const _thumbCacheSize = 600;

  Uint8List? cachedThumb(MediaItem i) {
    final t = _thumbs.remove(i.id);
    if (t != null) _thumbs[i.id] = t; // mark recently used
    return t;
  }

  Future<Uint8List?> thumbnail(MediaItem item) {
    if (_thumbs.containsKey(item.id)) return Future.value(cachedThumb(item));
    return _thumbLoads[item.id] ??= () async {
      final v = _vault;
      final bytes = v == null ? null : await v.readThumbnail(item);
      _thumbLoads.remove(item.id);
      if (_vault != v) return null; // locked meanwhile
      _thumbs[item.id] = bytes;
      while (_thumbs.length > _thumbCacheSize) {
        _thumbs.remove(_thumbs.keys.first);
      }
      return bytes;
    }();
  }

  // ----------------------------------------------------------- import

  Future<ImportResult> importFiles(List<PickedFile> files,
      {required bool deleteOriginals, bool? autoTag, String? intoFolder}) async {
    task.value = TaskProgress('Adding ${files.length} file(s)…', total: files.length);
    try {
      return await external(() => Importer(vault).run(
            files,
            deleteOriginals: deleteOriginals,
            autoTag: autoTag ?? settings.autoTagFromNames,
            folderId: intoFolder ?? (showingFolders ? null : query.folderId),
            onProgress: (d, t, name) {
              task.value = TaskProgress('Encrypting $name', done: d, total: t);
              changed(save: false); // show items as they arrive
            },
          ));
    } finally {
      task.value = null;
      await changed(save: false);
    }
  }

  // ----------------------------------------------------------- smaller copy

  /// Progress of "Make smaller copy" (0..1), or null if none is running.
  final compressProgress = ValueNotifier<double?>(null);

  /// Re-encodes [video] per [plan] and stores the result as a new item with
  /// the same date, tags, folder, favourite, note and original location.
  /// Optionally deletes the original. Returns the new item.
  Future<MediaItem> makeSmallerCopy(
    MediaItem video,
    CompressPlan plan, {
    required int? shortSide,
    required double? fps,
    required bool keepHdr,
    required bool deleteOriginal,
  }) async {
    if (hasPlayer) await player.stop(); // frees the video decoder
    final v = vault;
    final key = await v.fileKeyFor(video);
    compressProgress.value = 0;
    final poll = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      final p = await Native.compressProgress();
      if (p >= 0 && compressProgress.value != null) compressProgress.value = p / 100;
    });
    String? tempPath;
    try {
      final r = await Native.compressVideo(
        blobPath: v.blobPath(video.blobId),
        key: key,
        shortSide: shortSide,
        fps: fps,
        bitrate: plan.videoBitrate,
        keepHdr: keepHdr,
      );
      tempPath = r['path'] as String;
      final info = await probeMp4(tempPath);
      final blobId = await v.storeFile(tempPath);
      final thumbBytes = await v.readThumbnail(video);
      final base = video.name.contains('.')
          ? video.name.substring(0, video.name.lastIndexOf('.'))
          : video.name;
      final copy = MediaItem(
        id: randomId(8),
        blobId: blobId,
        thumbId: thumbBytes == null ? null : await v.storeThumbnail(thumbBytes),
        name: '$base (s).mp4',
        kind: MediaKind.video,
        mimeType: 'video/mp4',
        sizeBytes: await File(tempPath).length(),
        addedAt: DateTime.now(),
        createdAt: video.createdAt,
        durationMs: info?.durationMs ?? video.durationMs,
        width: info?.width ?? plan.width,
        height: info?.height ?? plan.height,
        fps: info?.fps ?? plan.fps,
        hdr: info?.hdr ?? (keepHdr ? video.hdr : HdrFormat.none),
        codec: info?.videoCodec ?? 'hvc1',
        folderId: video.folderId,
        tagIds: {...video.tagIds},
        favorite: video.favorite,
        note: video.note,
        originalLocation: video.originalLocation,
      );
      v.data.items.add(copy);
      await changed();
      if (deleteOriginal) await deleteItems([video.id]);
      return copy;
    } finally {
      poll.cancel();
      compressProgress.value = null;
      key.fillRange(0, key.length, 0);
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (_) {}
      }
    }
  }

  Future<void> cancelSmallerCopy() => Native.cancelCompress();

  // ----------------------------------------------------------- notes

  /// A new, empty note in the folder being viewed.
  Future<MediaItem> createNote() async {
    final v = vault;
    final doc = NoteDoc();
    final bytes = doc.encode();
    final now = DateTime.now();
    final item = MediaItem(
      id: randomId(8),
      blobId: await v.storeBytes(bytes),
      name: 'Untitled note.docx',
      kind: MediaKind.file,
      mimeType: kDocxMime,
      isNote: true,
      sizeBytes: bytes.length,
      addedAt: now,
      createdAt: now,
      folderId: showingFolders ? null : query.folderId,
      notePreview: '',
    );
    v.data.items.add(item);
    await changed();
    return item;
  }

  Future<NoteDoc> readNote(MediaItem item) async => NoteDoc.decode(await vault.readContents(item));

  /// Saves an edited note: its name follows the first line.
  Future<void> saveNote(MediaItem item, NoteDoc doc) async {
    final v = _vault;
    if (v == null || !v.data.items.contains(item)) return;
    final title = doc.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim();
    // Name, preview and colour change together with the contents (saved
    // in the same index update), never before the new contents exist.
    await v.replaceContents(item, doc.encode(), before: () {
      item
        ..name = '${title.isEmpty ? 'Untitled note' : title}.docx'
        ..notePreview = doc.preview
        ..noteBg = doc.bg;
    });
    await changed(save: false);
  }

  // ----------------------------------------------------------- rotate

  /// Quarter turns (clockwise) waiting to be saved, by item id. The viewer
  /// shows them straight away; the file is saved once the taps stop.
  final pendingTurns = ValueNotifier<Map<String, int>>(const {});
  Timer? _rotateTimer;
  Future<void> _rotating = Future.value();

  /// Turns a photo 90° clockwise (saved a moment later).
  void rotateClockwise(MediaItem item) {
    final m = Map.of(pendingTurns.value);
    m[item.id] = ((m[item.id] ?? 0) + 1) % 4;
    pendingTurns.value = m;
    _rotateTimer?.cancel();
    _rotateTimer = Timer(const Duration(milliseconds: 900), () => unawaited(saveRotations()));
  }

  /// Saves the turned photos now. Returns the names of any that couldn't be.
  Future<List<String>> saveRotations() {
    _rotateTimer?.cancel();
    if (pendingTurns.value.isEmpty) return _rotating.then((_) => const <String>[]);
    final failed = <String>[];
    final next = _rotating.then((_) async {
      for (final MapEntry(key: id, value: turns) in pendingTurns.value.entries.toList()) {
        final v = _vault;
        final item = v?.itemById(id);
        if (v == null || item == null) break;
        try {
          if (turns % 4 != 0) {
            final bytes = await v.readOriginal(item);
            final out = await compute(_rotateJob, (bytes, turns));
            if (out == null) throw const FormatException('this kind of photo can\'t be rotated');
            final thumb = await photoThumbnail(out);
            final dims = await imageSize(out);
            final oldThumb = item.thumbId;
            final newThumb = thumb == null ? null : await v.storeThumbnail(thumb);
            await v.replaceContents(item, out, before: () {
              if (newThumb != null) item.thumbId = newThumb;
              if (dims != null) {
                item
                  ..width = dims.$1
                  ..height = dims.$2;
              }
            });
            if (newThumb != null && oldThumb != null) await v.deleteThumbnailFiles([oldThumb]);
            _thumbs.remove(item.id);
          }
        } catch (_) {
          failed.add(item.name);
        }
        final m = Map.of(pendingTurns.value)..remove(id);
        // Taps made while saving stay waiting for the next save.
        final later = (pendingTurns.value[id] ?? 0) - turns;
        if (later % 4 != 0) m[id] = later % 4;
        pendingTurns.value = m;
        if (_vault == v) await changed(save: false);
      }
      if (pendingTurns.value.isNotEmpty && isUnlocked) {
        _rotateTimer = Timer(const Duration(milliseconds: 300), () => unawaited(saveRotations()));
      }
      return failed;
    });
    _rotating = next.then((_) {}, onError: (_) {});
    return next;
  }

  // ----------------------------------------------------------- save frame

  /// Saves the paused frame of [video] as a photo in the "Screenshots"
  /// folder inside Lockbox. It is dated like the source video (plus the
  /// moment in the video) and gets the same tags.
  Future<MediaItem?> saveFrame(MediaItem video, Duration position) async {
    // Setting: HDR videos can be saved as a 10-bit HDR HEIF instead.
    if (settings.saveFramesAsHeif && video.hdr.isHdr && Native.isAndroid) {
      try {
        final r = await _captureHeif(video, position);
        if (r != null) return await _storeHeifFrame(video, position, r);
      } catch (e) {
        player.lastCaptureNote =
            'HDR HEIF failed (${e is PlatformException ? e.message : e}), saved as JPEG';
      }
    }
    final jpeg = await _capture(video, position);
    if (jpeg == null || jpeg.isEmpty) return null;
    final v = vault;
    final folder = v.topFolderNamed('Screenshots');
    final blobId = await v.storeBytes(jpeg);
    final thumb = await photoThumbnail(jpeg);
    final dims = await imageSize(jpeg);
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${two(position.inMinutes)}m${two(position.inSeconds % 60)}s';
    final base = video.name.contains('.')
        ? video.name.substring(0, video.name.lastIndexOf('.'))
        : video.name;
    final item = MediaItem(
      id: randomId(8),
      blobId: blobId,
      thumbId: thumb == null ? null : await v.storeThumbnail(thumb),
      name: '$base frame $stamp.jpg',
      kind: MediaKind.photo,
      mimeType: 'image/jpeg',
      sizeBytes: jpeg.length,
      addedAt: DateTime.now(),
      createdAt: video.mediaDate.add(position),
      width: dims?.$1,
      height: dims?.$2,
      folderId: folder.id,
      tagIds: {...video.tagIds},
      note: 'Frame at ${formatClock(position)} of “${video.name}”',
      hdr: looksUltraHdr(jpeg) ? HdrFormat.ultraHdr : HdrFormat.none,
    );
    v.data.items.add(item);
    await changed();
    return item;
  }

  Future<Map<String, dynamic>?> _captureHeif(MediaItem video, Duration position) {
    final next = _captureQueue.then((_) => player.captureHeif(video, position));
    _captureQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<MediaItem> _storeHeifFrame(
      MediaItem video, Duration position, Map<String, dynamic> r) async {
    final v = vault;
    final heif = r['heif'] as Uint8List;
    final thumb = r['thumbnail'] as Uint8List?;
    final note = (r['note'] as String?) ?? '';
    player.lastCaptureNote = note;
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${two(position.inMinutes)}m${two(position.inSeconds % 60)}s';
    final base = video.name.contains('.')
        ? video.name.substring(0, video.name.lastIndexOf('.'))
        : video.name;
    final item = MediaItem(
      id: randomId(8),
      blobId: await v.storeBytes(heif),
      thumbId: thumb == null ? null : await v.storeThumbnail(thumb),
      name: '$base frame $stamp.heic',
      kind: MediaKind.photo,
      mimeType: 'image/heic',
      sizeBytes: heif.length,
      addedAt: DateTime.now(),
      createdAt: video.mediaDate.add(position),
      width: (r['width'] as num?)?.toInt(),
      height: (r['height'] as num?)?.toInt(),
      folderId: v.topFolderNamed('Screenshots').id,
      tagIds: {...video.tagIds},
      note: 'Frame at ${formatClock(position)} of “${video.name}”',
      hdr: note.contains('HDR10')
          ? HdrFormat.hdr10
          : note.contains('HLG')
              ? HdrFormat.hlg
              : video.hdr,
    );
    v.data.items.add(item);
    await changed();
    return item;
  }

  /// Settings › "Remake video thumbnails": every video gets a new thumbnail
  /// from its first frame (two seconds in if that frame is pure black).
  /// Returns how many were remade and how many couldn't be.
  Future<({int done, int failed})> remakeVideoThumbnails() async {
    final v = vault;
    final videos = v.data.items.where((i) => i.kind == MediaKind.video).toList();
    var done = 0, failed = 0;
    final oldThumbs = <String>[];
    Future<void> flush() async {
      if (!isUnlocked || _vault != v) return;
      await changed();
      await v.deleteThumbnailFiles(oldThumbs);
      oldThumbs.clear();
    }

    task.value = TaskProgress('Remaking video thumbnails…', total: videos.length);
    try {
      for (var n = 0; n < videos.length; n++) {
        if (!isUnlocked || _vault != v) break; // left Lockbox: stop
        final item = videos[n];
        task.value = TaskProgress('Remaking video thumbnails…', done: n, total: videos.length);
        try {
          final thumb = await _remadeThumb(v, item);
          if (thumb == null || thumb.isEmpty || _vault != v) {
            failed++;
            continue;
          }
          final old = item.thumbId;
          item.thumbId = await v.storeThumbnail(thumb);
          _thumbs.remove(item.id);
          if (old != null) oldThumbs.add(old);
          done++;
        } catch (_) {
          failed++;
        }
        if (n % 20 == 19) await flush();
      }
      await flush();
    } finally {
      task.value = null;
    }
    return (done: done, failed: failed);
  }

  Future<Uint8List?> _remadeThumb(Vault v, MediaItem item) async {
    if (Native.isAndroid) {
      final key = await v.fileKeyFor(item);
      try {
        return await Native.storedVideoThumb(v.blobPath(item.blobId), key,
            thumbSize: kThumbSize);
      } finally {
        key.fillRange(0, key.length, 0);
      }
    }
    final server = _server;
    if (server == null) return null;
    final m = await mpvProbe(server.urlFor(item.blobId, mimeType: item.mimeType))
        .timeout(const Duration(seconds: 20));
    return m.jpeg == null ? null : await shrinkJpeg(m.jpeg!);
  }

  final _thumbFixing = <String>{};

  /// Frame grabs run one at a time: two at once compete for the video
  /// decoder, which made the first "Save frame" fail.
  Future<void> _captureQueue = Future.value();

  Future<Uint8List?> _capture(MediaItem video, Duration position,
      {bool allowInterrupt = true}) {
    final next = _captureQueue.then((_) =>
        player.captureFrame(video, position, allowInterrupt: allowInterrupt));
    _captureQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// Gives a video without a thumbnail one, taken from the playing video.
  Future<void> thumbnailFromPlayback(MediaItem video, Duration position) async {
    if (video.thumbId != null || !_thumbFixing.add(video.id)) return;
    try {
      final jpeg = await _capture(video, position, allowInterrupt: false);
      if (jpeg == null || jpeg.isEmpty) return;
      final thumb = await photoThumbnail(jpeg);
      if (thumb == null || !isUnlocked) return;
      video.thumbId = await vault.storeThumbnail(thumb);
      _thumbs.remove(video.id);
      await changed();
    } catch (_) {
      // try again next time it's played
    } finally {
      _thumbFixing.remove(video.id);
    }
  }

  static String formatClock(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    return h > 0
        ? '$h:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
        : '${d.inMinutes}:${two(d.inSeconds % 60)}';
  }

  // ----------------------------------------------------------- restore

  /// Where restored files go when no default is set in Settings.
  String get builtInRestoreLabel => Native.isAndroid
      ? 'Pictures, Movies or Music › Lockbox'
      : _windowsDefaultRestoreDir;

  String get _windowsDefaultRestoreDir => p.join(
      Platform.environment['USERPROFILE'] ?? '.', 'Pictures', 'Lockbox Restored');

  String get defaultRestoreLabel =>
      settings.restoreFolderLabel ?? builtInRestoreLabel;

  /// Takes files out of Lockbox back into normal storage.
  Future<RestoreResult> restore(
    List<MediaItem> items,
    RestoreDestination dest, {
    required bool keepCopy,
  }) async {
    final r = RestoreResult();
    String? chosen;
    if (dest == RestoreDestination.chooseFolder) {
      chosen = await external(() => Native.pickFolder(title: 'Restore to…'));
      if (chosen == null || !isUnlocked) return r..cancelled = true;
    }
    final done = <String>[];
    task.value = TaskProgress('Restoring…', total: items.length);
    try {
      for (var n = 0; n < items.length; n++) {
        if (!isUnlocked) break; // left Lockbox: stop
        final item = items[n];
        task.value = TaskProgress('Restoring ${item.name}', done: n, total: items.length);
        try {
          final where = await _restoreOne(item, dest, chosen);
          r.locations.add(where);
          r.restored++;
          done.add(item.id);
        } catch (e) {
          r.failures[item.name] = e.toString();
        }
      }
      if (!keepCopy && done.isNotEmpty && isUnlocked) await deleteItems(done);
    } finally {
      task.value = null;
    }
    return r;
  }

  Future<String> _restoreOne(
      MediaItem item, RestoreDestination dest, String? chosen) async {
    final s = settings;
    if (Native.isAndroid) {
      String? folder;
      String? rel;
      switch (dest) {
        case RestoreDestination.original:
          rel = item.originalLocation;
          if (rel == null) folder = s.restoreFolder;
        case RestoreDestination.defaultFolder:
          folder = s.restoreFolder;
        case RestoreDestination.chooseFolder:
          folder = chosen;
      }
      final patches = await _tagPatches(item);
      final key = await vault.fileKeyFor(item);
      try {
        return await external(() => Native.restoreFromVaultAndroid(
              patches: patches,
              blobPath: vault.blobPath(item.blobId),
              key: key,
              name: item.name,
              mime: item.mimeType,
              kind: item.kind.name,
              relativePath: rel,
              folder: folder,
            ));
      } finally {
        key.fillRange(0, key.length, 0);
      }
    }
    final defaultDir = s.restoreFolder ?? _windowsDefaultRestoreDir;
    final dir = switch (dest) {
      RestoreDestination.original => (item.originalLocation != null &&
              Directory(item.originalLocation!).existsSync())
          ? item.originalLocation!
          : defaultDir,
      RestoreDestination.defaultFolder => defaultDir,
      RestoreDestination.chooseFolder => chosen!,
    };
    await Directory(dir).create(recursive: true);
    await vault.exportItem(item, Native.uniquePath(dir, item.name),
        patches: await _tagPatches(item));
    return dir;
  }

  /// Edits that write the item's tags into the restored file's metadata
  /// (JPEG, MP4, MOV, HEIC…). None for other files, when turned off in
  /// Settings, or if the file can't be read.
  Future<List<FilePatch>> _tagPatches(MediaItem item) async {
    if (!settings.tagsInFiles) return const [];
    final tags = tagsById;
    final names = [for (final id in item.tagIds) if (tags[id] != null) tags[id]!.name];
    BlobReader? r;
    try {
      r = await vault.openOriginal(item);
      return await planTagPatches(r.length, r.read, names) ?? const [];
    } catch (_) {
      return const [];
    } finally {
      await r?.close();
    }
  }

  Future<bool> chooseDefaultRestoreFolder() async {
    final f = await external(
        () => Native.pickFolder(title: 'Default restore folder', persist: true));
    if (f == null || !isUnlocked) return false;
    settings
      ..restoreFolder = f
      ..restoreFolderLabel = Native.folderLabel(f);
    await changed();
    return true;
  }

  Future<void> clearDefaultRestoreFolder() async {
    settings
      ..restoreFolder = null
      ..restoreFolderLabel = null;
    await changed();
  }

  // ----------------------------------------------------------- backups

  /// Writes the whole vault into one .lockbox file chosen by the user.
  /// Returns false if cancelled.
  Future<bool> backUp() async {
    final name =
        'Lockbox backup ${DateFormat('yyyy-MM-dd HHmm').format(DateTime.now())}.$kBackupExtension';
    final dest = await external(
        () => Native.createForWrite(name, 'application/octet-stream'));
    if (dest == null) return false;
    if (!isUnlocked) {
      await Native.close(dest);
      return false;
    }
    await vault.save();
    task.value = const TaskProgress('Backing up…');
    try {
      await external(() => writeBackup(
            vaultDir: vault.directory,
            relativePaths: vault.allFilesRelative(),
            destPath: dest.path,
            atomic: dest.handle == null,
            onProgress: (d, t) =>
                task.value = TaskProgress('Backing up…', done: d, total: t),
          ));
    } finally {
      await Native.close(dest);
      task.value = null;
    }
    return true;
  }

  /// Restores a backup into a new, empty vault (first-run screen).
  /// Returns false if cancelled.
  Future<bool> restoreFromBackup({String? intoDir}) async {
    final picked = await external(Native.pickFile);
    if (picked == null) return false;
    final dir = intoDir ?? await defaultVaultDir();
    final opened = await Native.open(picked);
    task.value = const TaskProgress('Restoring backup…');
    try {
      if (Directory(dir).existsSync() && !Vault.existsAt(dir)) {
        // Leftovers from an earlier failed attempt.
        final d = Directory(dir);
        if (d.listSync().isNotEmpty) await d.delete(recursive: true);
      }
      await restoreBackup(
        backupPath: opened.path,
        destDir: dir,
        onProgress: (d, t) =>
            task.value = TaskProgress('Restoring backup…', done: d, total: t),
      );
    } catch (_) {
      try {
        if (!Vault.existsAt(dir)) await Directory(dir).delete(recursive: true);
      } catch (_) {}
      rethrow;
    } finally {
      await Native.close(opened);
      task.value = null;
    }
    await _rememberVaultDir(dir);
    phase = Phase.locked;
    notifyListeners();
    return true;
  }

  // ----------------------------------------------------------- settings

  /// The gallery view in use: the open folder's own view, else the default.
  ViewPrefs get currentView {
    final id = query.folderId;
    return (id == null ? null : settings.folderViews[id]) ?? settings.defaultView;
  }

  /// True when the open folder has a view of its own.
  bool get folderHasOwnView =>
      query.folderId != null && settings.folderViews.containsKey(query.folderId);

  /// Changes the view. Inside a folder this becomes that folder's own view
  /// (only that folder changes); in the Library it changes the default.
  Future<void> updateView(void Function(ViewPrefs v) change, {bool save = true}) async {
    final id = query.folderId;
    if (id == null) {
      change(settings.defaultView);
    } else {
      final v = settings.folderViews[id] ??= settings.defaultView.copy();
      change(v);
    }
    await changed(save: save);
  }

  /// Makes the open folder use the default view again.
  Future<void> resetFolderView() async {
    final id = query.folderId;
    if (id == null) return;
    settings.folderViews.remove(id);
    query = _sortedAsSaved(query);
    await changed();
  }

  Future<void> updateSettings(void Function(VaultSettings s) change) async {
    change(settings);
    await changed();
  }

  Future<bool> changePassphrase(String current, String next) async {
    if (!await vault.verifyPassphrase(current)) return false;
    await vault.changePassphrase(next);
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class UpdateState {
  UpdateState(this.info, {this.progress, this.error});
  final UpdateInfo info;

  /// 0..1 while downloading.
  final double? progress;
  final String? error;
}

/// Runs in a background isolate (big PNGs take a moment to turn).
Uint8List? _rotateJob((Uint8List, int) a) => rotatePhoto(a.$1, a.$2);
