// Note editor: a simple word-processor page (size, colour, highlight, bold,
// italic, underline, bullet / numbered / checkbox lists) with a page colour
// chosen per note. Without a page colour the note follows the system theme
// (dark mode: white text on black). Saves on its own as you type.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/note_doc.dart';
import '../state/app_state.dart';
import 'common.dart';

/// Opens [item] (a note) for editing.
Future<void> openNote(BuildContext context, MediaItem item) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteEditorScreen(item: item)));

/// Page colours offered for a note (null = follow the system theme).
const kNotePageColors = <int?>[
  null,
  0xFFFFFFFF, // white
  0xFFFFF8E1, // cream
  0xFFFFF59D, // yellow
  0xFFC8E6C9, // green
  0xFFBBDEFB, // blue
  0xFFF8BBD0, // pink
  0xFFE1BEE7, // lavender
  0xFF424242, // dark grey
  0xFF0D1B2A, // navy
  0xFF000000, // black
];

/// Light or dark text for a page colour.
Brightness pageBrightness(Color c) =>
    ThemeData.estimateBrightnessForColor(c);

class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({super.key, required this.item});
  final MediaItem item;

  @override
  State<NoteEditorScreen> createState() => NoteEditorScreenState();
}

class NoteEditorScreenState extends State<NoteEditorScreen> {
  QuillController? _c;

  /// Tests: the editor's text controller.
  @visibleForTesting
  QuillController? get debugController => _c;
  int? _bg;
  String? _error;
  Timer? _saveTimer;
  bool _dirty = false;
  Future<void> _saving = Future.value();
  late final AppState _app;
  final _focus = FocusNode();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _app.beforeLock.add(_flush);
    _load();
  }

  Future<void> _load() async {
    try {
      final doc = await _app.readNote(widget.item);
      if (!mounted) return;
      final c = QuillController(
        document: Document.fromJson(doc.ops),
        selection: const TextSelection.collapsed(offset: 0),
      );
      c.document.changes.listen((_) => _changed());
      setState(() {
        _c = c;
        _bg = doc.bg;
      });
      // A brand-new note: start typing straight away.
      if (doc.plainText.trim().isEmpty) _focus.requestFocus();
    } catch (e) {
      if (mounted) setState(() => _error = 'This note could not be opened ($e)');
    }
  }

  void _changed() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _flush);
    setState(() {}); // title in the top bar
  }

  /// Saves now if anything changed.
  Future<void> _flush() {
    _saveTimer?.cancel();
    final c = _c;
    if (!_dirty || c == null || !_app.isUnlocked) return _saving;
    _dirty = false;
    final doc = NoteDoc(ops: c.document.toDelta().toJson(), bg: _bg);
    return _saving = _saving.then((_) => _app.saveNote(widget.item, doc)).catchError((Object e) {
      _dirty = true;
      if (mounted) snack(context, 'Note not saved: $e');
    });
  }

  @override
  void dispose() {
    _app.beforeLock.remove(_flush);
    final c = _c;
    if (c != null && _app.isUnlocked && c.document.toPlainText().trim().isEmpty && _bg == null) {
      // Nothing written: don't keep an empty note.
      _saveTimer?.cancel();
      final id = widget.item.id;
      unawaited(_saving.then((_) => _app.deleteItems([id])));
    } else {
      unawaited(_flush());
    }
    _saveTimer?.cancel();
    _c?.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _pickPageColor() async {
    const unset = -1;
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        Widget swatch(int? argb) {
          final theme = argb == null;
          final color = theme ? scheme.surface : Color(argb);
          final chosen = _bg == argb;
          return Tooltip(
            message: theme ? 'Default (follows light / dark mode)' : 'Page colour',
            child: InkResponse(
              onTap: () => Navigator.pop(context, argb ?? unset),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: chosen ? scheme.primary : scheme.outline, width: chosen ? 3 : 1),
                ),
                child: theme
                    ? Icon(Icons.brightness_6_outlined, size: 20, color: scheme.onSurface)
                    : chosen
                        ? Icon(Icons.check,
                            color: pageBrightness(color) == Brightness.dark
                                ? Colors.white
                                : Colors.black)
                        : null,
              ),
            ),
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Page colour', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 12, children: [for (final c in kNotePageColors) swatch(c)]),
              const SizedBox(height: 8),
              TextButton.icon(
                icon: const Icon(Icons.colorize),
                label: const Text('Custom colour…'),
                onPressed: () async {
                  var color = Color(_bg ?? 0xFFFFF8E1);
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Custom page colour'),
                      content: SingleChildScrollView(
                        child: ColorPicker(
                          pickerColor: color,
                          enableAlpha: false,
                          labelTypes: const [],
                          onColorChanged: (c) => color = c,
                        ),
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Use')),
                      ],
                    ),
                  );
                  if (ok == true && context.mounted) Navigator.pop(context, color.toARGB32());
                },
              ),
            ]),
          ),
        );
      },
    );
    if (picked == null) return;
    setState(() => _bg = picked == unset ? null : picked);
    _dirty = true;
    await _flush();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    // The page follows the system theme unless the note has its own colour;
    // then the text is black or white, whichever is readable on it.
    final page = _bg == null ? null : Color(_bg!);
    final pageTheme = page == null
        ? base
        : ThemeData(
            brightness: pageBrightness(page),
            colorSchemeSeed: base.colorScheme.primary,
          ).copyWith(scaffoldBackgroundColor: page);
    final c = _c;
    final title = c == null ? widget.item.displayName : _titleOf(c);

    return PopScope(
      onPopInvokedWithResult: (_, _) => _flush(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(title.isEmpty ? 'Note' : title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (c != null)
              IconButton(
                tooltip: 'Page colour',
                icon: const Icon(Icons.format_color_fill),
                onPressed: _pickPageColor,
              ),
          ],
        ),
        body: _error != null
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
            : c == null
                ? const Center(child: CircularProgressIndicator())
                : Column(children: [
                    Material(
                      color: base.colorScheme.surfaceContainer,
                      child: SafeArea(
                        top: false,
                        bottom: false,
                        child: QuillSimpleToolbar(
                          controller: c,
                          config: const QuillSimpleToolbarConfig(
                            multiRowsDisplay: false,
                            showFontFamily: false,
                            showSmallButton: false,
                            showStrikeThrough: false,
                            showInlineCode: false,
                            showHeaderStyle: false,
                            showCodeBlock: false,
                            showQuote: false,
                            showIndent: false,
                            showLink: false,
                            showSearchButton: false,
                            showSubscript: false,
                            showSuperscript: false,
                            showDividers: true,
                            buttonOptions: QuillSimpleToolbarButtonOptions(
                              fontSize: QuillToolbarFontSizeButtonOptions(
                                tooltip: 'Text size',
                                items: {
                                  'Normal': '0',
                                  '10': '10',
                                  '12': '12',
                                  '14': '14',
                                  '18': '18',
                                  '22': '22',
                                  '28': '28',
                                  '36': '36',
                                  '48': '48',
                                },
                                defaultDisplayText: 'Size',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Theme(
                        data: pageTheme,
                        // Material sets the default text colour for the page.
                        child: Material(
                          color: page ?? pageTheme.colorScheme.surface,
                          child: QuillEditor(
                            controller: c,
                            focusNode: _focus,
                            scrollController: _scroll,
                            config: QuillEditorConfig(
                              placeholder: 'Start typing…',
                              padding: EdgeInsets.fromLTRB(
                                  20, 16, 20, 16 + MediaQuery.paddingOf(context).bottom),
                              expands: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ]),
      ),
    );
  }

  static String _titleOf(QuillController c) =>
      NoteDoc(ops: c.document.toDelta().toJson()).title;
}
