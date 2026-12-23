// Video player: back/forward 10 seconds beside Play/Pause while playing;
// previous/next frame in the same spots when paused.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lockbox/core/crypto.dart';
import 'package:lockbox/core/models.dart';
import 'package:lockbox/core/vault.dart';
import 'package:lockbox/platform/player.dart';
import 'package:lockbox/state/app_state.dart';
import 'package:lockbox/ui/viewer_screen.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'player_step_test.dart' show FakePlayer;

void main() {
  testWidgets('10-second skip buttons while playing, frame buttons when paused', (tester) async {
    late AppState app;
    final player = FakePlayer();
    final tmp = Directory.systemTemp.createTempSync('lockbox_skip_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await tester.runAsync(() async {
      final dir = p.join(tmp.path, 'v');
      final v = await Vault.create(dir, 'pw', params: KdfParams.testing);
      v.data.items.add(MediaItem(
          id: 'v1', blobId: 'x', name: 'clip.mp4', kind: MediaKind.video, mimeType: 'video/mp4',
          sizeBytes: 1, addedAt: DateTime(2026), durationMs: 60000, fps: 30));
      await v.save();
      await v.lock();
      app = AppState()..vaultDir = dir;
      await app.unlock('pw');
      await app.backgroundDone();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    app.debugPlayer = player;
    player.setState(const PlaybackState(
        position: Duration(seconds: 30), duration: Duration(seconds: 60), playing: true));
    final items = [...app.vault.data.items];
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app, child: MaterialApp(home: ViewerScreen(items: items, initialIndex: 0))));
    await tester.pump(const Duration(milliseconds: 500));
    player.setState(player.state.value.copyWith(
        position: const Duration(seconds: 30), playing: true));
    await tester.pump();

    expect(find.byTooltip('Back 10 seconds'), findsOneWidget);
    expect(find.byTooltip('Forward 10 seconds'), findsOneWidget);
    expect(find.byTooltip('Previous frame'), findsNothing);
    final centre = tester.getCenter(find.byTooltip('Pause'));
    expect(tester.getCenter(find.byTooltip('Back 10 seconds')).dx, lessThan(centre.dx));
    expect(tester.getCenter(find.byTooltip('Forward 10 seconds')).dx, greaterThan(centre.dx));

    await tester.tap(find.byTooltip('Forward 10 seconds'));
    await tester.pump();
    expect(player.seeks.last, 40000);
    await tester.tap(find.byTooltip('Back 10 seconds'));
    await tester.pump();
    expect(player.seeks.last, 30000);

    // Near the ends it stops at the start / end of the video.
    player.setState(player.state.value.copyWith(position: const Duration(seconds: 4)));
    await tester.pump();
    await tester.tap(find.byTooltip('Back 10 seconds'));
    await tester.pump();
    expect(player.seeks.last, 0);
    player.setState(player.state.value.copyWith(position: const Duration(seconds: 55)));
    await tester.pump();
    await tester.tap(find.byTooltip('Forward 10 seconds'));
    await tester.pump();
    expect(player.seeks.last, 60000);

    // Paused: the frame buttons take those spots.
    player.setState(player.state.value.copyWith(playing: false));
    await tester.pump();
    expect(find.byTooltip('Back 10 seconds'), findsNothing);
    expect(find.byTooltip('Previous frame'), findsOneWidget);
    expect(find.byTooltip('Next frame'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(() => app.lock());
  });
}
