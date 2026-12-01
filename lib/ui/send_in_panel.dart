import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../platform/native.dart';
import '../state/app_state.dart';

/// Lock screen: what was just sent into Lockbox (camera, Share), and the
/// first-time camera widget explanation. No passcode needed.
class SendInPanel extends StatelessWidget {
  const SendInPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([app.notice, app.cameraSetup, app.task]),
      builder: (context, _) {
        final msg = app.notice.value;
        final setup = app.cameraSetup.value;
        if (msg == null && !setup) return const SizedBox.shrink();
        final text = TextStyle(color: scheme.onSecondaryContainer);
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Card(
            color: scheme.secondaryContainer,
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (setup) ...[
                  Text('Lockbox camera', style: text.copyWith(fontWeight: FontWeight.w600, fontSize: 16)),
                  const SizedBox(height: 6),
                  Text(
                      'The widget opens your normal camera. When you come back to Lockbox '
                      '(Back button), the photos and videos you took are encrypted into Lockbox '
                      'and deleted from the gallery – no passcode needed.\n\n'
                      'To find them, Lockbox needs access to your photos and videos: choose '
                      '“Allow all”.\n\n'
                      'Until you come back, the shots are in the gallery. If Google Photos backup '
                      'is on, it may upload them first, and that cloud copy stays. Turn backup off '
                      'to keep them private.',
                      style: text),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: app.allowCameraAccess,
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('Allow and open camera'),
                  ),
                  TextButton(
                    onPressed: Native.openManageMediaSettings,
                    child: const Text('Optional: skip the “delete?” question each time'),
                  ),
                ],
                if (msg != null)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.lock_outline, color: scheme.onSecondaryContainer),
                    const SizedBox(width: 12),
                    Expanded(child: Text(msg, style: text)),
                  ]),
              ]),
            ),
          ),
        );
      },
    );
  }
}
