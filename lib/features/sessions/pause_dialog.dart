import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/providers.dart';

/// Pauses [session] right away, then asks for an optional reason.
/// The timer stops before the dialog opens, so typing time isn't counted.
Future<void> pauseSession(BuildContext context, WidgetRef ref, Session session) async {
  final db = ref.read(databaseProvider);
  await db.stopSession(session.id);
  if (!context.mounted) return;
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => const PauseReasonDialog(),
  );
  if (reason != null && reason.trim().isNotEmpty) {
    await db.setPauseReason(session.id, reason);
  }
}

class PauseReasonDialog extends StatefulWidget {
  const PauseReasonDialog({super.key});

  @override
  State<PauseReasonDialog> createState() => _PauseReasonDialogState();
}

class _PauseReasonDialogState extends State<PauseReasonDialog> {
  static const _suggestions = ['Break', 'Meeting', 'Interrupted', 'Lunch', 'Done for today'];
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, _input.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // Scrolls instead of overflowing when the phone keyboard is open.
      scrollable: true,
      title: const Text('Timer paused'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _input,
              autofocus: true,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Reason (optional)',
                hintText: 'Why are you pausing?',
              ),
              onSubmitted: (_) => _save(),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final s in _suggestions)
                  ActionChip(label: Text(s), onPressed: () => Navigator.pop(context, s)),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Skip')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
