import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';

/// Lock screen: Photo / Video buttons after tapping the camera widget, and
/// what was just sent into Lockbox (camera, Share). No passcode needed.
class SendInPanel extends StatelessWidget {
  const SendInPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([app.notice, app.chooseCapture, app.task]),
      builder: (context, _) {
        final msg = app.notice.value;
        final choose = app.chooseCapture.value;
        if (msg == null && !choose) return const SizedBox.shrink();
        final busy = app.task.value != null;
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Card(
            color: scheme.secondaryContainer,
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (msg != null)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.lock_outline, color: scheme.onSecondaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                        child: Text(msg, style: TextStyle(color: scheme.onSecondaryContainer))),
                  ]),
                if (choose) ...[
                  Text('Take a photo or video straight into Lockbox',
                      style: TextStyle(color: scheme.onSecondaryContainer)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy ? null : () => app.capture('photo'),
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: const Text('Photo'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy ? null : () => app.capture('video'),
                        icon: const Icon(Icons.videocam_outlined),
                        label: const Text('Video'),
                      ),
                    ),
                  ]),
                ],
              ]),
            ),
          ),
        );
      },
    );
  }
}
