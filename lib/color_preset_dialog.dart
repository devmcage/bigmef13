import 'package:material_ui/material_ui.dart';

Future<String?> showColorPresetDialog(
  BuildContext context, {
  required Iterable<String> existingNames,
}) => showDialog<String>(
  context: context,
  builder: (_) => _PresetNameDialog(existingNames: existingNames.toSet()),
);

class _PresetNameDialog extends StatefulWidget {
  final Set<String> existingNames;
  const _PresetNameDialog({required this.existingNames});

  @override
  State<_PresetNameDialog> createState() => _PresetNameDialogState();
}

class _PresetNameDialogState extends State<_PresetNameDialog> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _save() {
    if (form.currentState!.validate()) Navigator.pop(context, name.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save color preset'),
    content: SizedBox(
      width: 360,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Reuse these color and detail settings on other photos. Crop and rotation stay with each photo.',
            ),
            const SizedBox(height: 20),
            TextFormField(
              key: const ValueKey('preset-name'),
              controller: name,
              autofocus: true,
              maxLength: 60,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Preset name'),
              onFieldSubmitted: (_) => _save(),
              validator: (value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return 'Enter a name for your preset.';
                if (widget.existingNames.any(
                  (existing) => existing.toLowerCase() == text.toLowerCase(),
                )) {
                  return 'That name is already in use. Choose another.';
                }
                return null;
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('confirm-save-preset'),
        onPressed: _save,
        child: const Text('Save preset'),
      ),
    ],
  );
}
