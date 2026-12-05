import 'package:material_ui/material_ui.dart';

import 'frame_bridge.dart';

class FrameFoldersDialog extends StatefulWidget {
  final FrameBridge bridge;
  final Map<String, dynamic> initial;
  const FrameFoldersDialog({
    super.key,
    required this.bridge,
    required this.initial,
  });
  @override
  State<FrameFoldersDialog> createState() => _FrameFoldersDialogState();
}

class _FrameFoldersDialogState extends State<FrameFoldersDialog> {
  late Map<String, dynamic> inventory = widget.initial;
  bool busy = false;
  String? error, changedFolder;

  Future<String?> _name(String title, {String initial = ''}) =>
      showDialog<String>(
        context: context,
        builder: (_) => _FolderTextDialog(
          title: title,
          initial: initial,
          label: 'Folder name',
          validator: (value) {
            final name = value.trim();
            if (name.isEmpty ||
                name.length > 64 ||
                RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(name) ||
                [
                  '.',
                  '..',
                  'photos',
                  'uncategorized',
                  'bin',
                  'original',
                  'thumb',
                ].contains(name.toLowerCase())) {
              return 'Choose a name without reserved characters.';
            }
            if ((inventory['folders'] as List).any(
              (v) => v.toString().toLowerCase() == name.toLowerCase(),
            )) {
              return 'A folder with that name already exists.';
            }
            return null;
          },
        ),
      );

  List<String> _paths(String folder) => (inventory['files'] as List)
      .where((entry) => entry['folder'] == folder)
      .map((entry) => entry['path'] as String)
      .toList();

  Future<void> _change(String action, String name, {String? newName}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.bridge.call('folder', {
        'action': action,
        'name': name,
        'newName': newName,
        'expectedPaths': _paths(name),
        'confirm': true,
      }) as Map;
      changedFolder = result['folder'] as String;
      inventory = Map<String, dynamic>.from(
        await widget.bridge.call('inventory') as Map,
      );
    } catch (e) {
      error = '$e'.replaceFirst(RegExp(r'^Bad state: '), '');
      try {
        inventory = Map<String, dynamic>.from(
          await widget.bridge.call('inventory') as Map,
        );
      } catch (_) {}
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _remove(String name) async {
    final paths = _paths(name);
    final confirmed = await showDialog<String>(
      context: context,
      builder: (_) => _FolderTextDialog(
        title: 'Remove folder “$name”?',
        label: 'Type $name to confirm',
        confirmLabel: 'Remove permanently',
        description:
            'This permanently deletes the folder and ALL its contents, including originals and thumbnails. ${paths.length} photos are currently listed. This cannot be undone. Back up important photos first. References are removed from the slideshow; affected playback is paused.',
        validator: (value) =>
            value == name ? null : 'Type the exact folder name.',
      ),
    );
    if (confirmed != null && mounted) await _change('remove', name);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('Folders on frame'),
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Manage photo folders on the SD card. Photos and Uncategorized are protected.',
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      final name = await _name('Create folder');
                      if (name != null && mounted) {
                        await _change('create', name);
                      }
                    },
              icon: const Icon(Icons.create_new_folder_outlined),
              label: const Text('Create folder'),
            ),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (changedFolder != null && error == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Folder change verified.'),
              ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    const ListTile(
                      leading: Icon(Icons.sd_storage_outlined),
                      title: Text('SD card / Photos'),
                      subtitle: Text('Protected root'),
                    ),
                    const ListTile(
                      leading: Icon(Icons.folder_outlined),
                      title: Text('Uncategorized'),
                      subtitle: Text('Protected folder'),
                    ),
                    for (final name
                        in (inventory['folders'] as List).cast<String>().where(
                          (name) => name.isNotEmpty,
                        ))
                      ListTile(
                        title: Text(name),
                        subtitle: Text('${_paths(name).length} photos'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Rename $name',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: busy
                                  ? null
                                  : () async {
                                      final next = await _name(
                                        'Rename folder',
                                        initial: name,
                                      );
                                      if (next != null && mounted) {
                                        await _change(
                                          'rename',
                                          name,
                                          newName: next,
                                        );
                                      }
                                    },
                            ),
                            IconButton(
                              tooltip: 'Remove $name',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: busy ? null : () => _remove(name),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy
              ? null
              : () => Navigator.pop(context, changedFolder ?? ''),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

class _FolderTextDialog extends StatefulWidget {
  final String title, label, initial, confirmLabel;
  final String? description;
  final String? Function(String) validator;
  const _FolderTextDialog({
    required this.title,
    required this.label,
    required this.validator,
    this.initial = '',
    this.confirmLabel = 'Save',
    this.description,
  });
  @override
  State<_FolderTextDialog> createState() => _FolderTextDialogState();
}

class _FolderTextDialogState extends State<_FolderTextDialog> {
  late final controller = TextEditingController(text: widget.initial);
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.description != null) ...[
                Text(widget.description!),
                const SizedBox(height: 16),
              ],
              TextFormField(
                controller: controller,
                autofocus: true,
                maxLength: 64,
                decoration: InputDecoration(labelText: widget.label),
                validator: (value) => widget.validator(value ?? ''),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, controller.text.trim());
          }
        },
        child: Text(widget.confirmLabel),
      ),
    ],
  );
}
