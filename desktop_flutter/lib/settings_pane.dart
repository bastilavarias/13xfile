import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'core/controller.dart';
import 'core/desktop.dart';
import 'core/models.dart';

class SettingsPane extends StatefulWidget {
  const SettingsPane({
    super.key,
    required this.controller,
    required this.trayReady,
    required this.dark,
    required this.onTheme,
    required this.notify,
  });
  final DesktopController controller;
  final bool trayReady, dark;
  final VoidCallback onTheme;
  final void Function(String) notify;
  @override
  State<SettingsPane> createState() => _SettingsPaneState();
}

class _SettingsPaneState extends State<SettingsPane> {
  late Settings original;
  late TextEditingController storage, directory;
  late int target;
  late bool background, autostart;
  bool busy = false;
  String? error;
  String category = 'Storage';
  @override
  void initState() {
    super.initState();
    load();
  }

  void load() {
    original = widget.controller.state!.settings;
    storage = TextEditingController(text: original.storage);
    directory = TextEditingController(text: original.downloadDir);
    target = original.target;
    background = original.background;
    autostart = original.autostart;
    storage.addListener(changed);
    directory.addListener(changed);
  }

  void changed() {
    if (mounted) setState(() {});
  }

  bool get dirty =>
      storage.text.trim() != original.storage ||
      directory.text.trim() != original.downloadDir ||
      target != original.target ||
      background != original.background ||
      autostart != original.autostart;
  void reset() {
    setState(() {
      target = original.target;
      background = original.background;
      autostart = original.autostart;
      error = null;
    });
    storage.text = original.storage;
    directory.text = original.downloadDir;
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    bool startupChanged = false;
    try {
      if (autostart != original.autostart) {
        final ok = autostart
            ? await launchAtStartup.enable()
            : await launchAtStartup.disable();
        if (!ok) throw StateError('Could not update start on login');
        startupChanged = true;
      }
      final result = await widget.controller.post('settings', {
        ...original.toJson(),
        'replicationTarget': target,
        'storageMax': storage.text.trim(),
        'downloadDir': directory.text.trim(),
        'keepRunningOnClose': background,
        'startOnLogin': autostart,
      });
      original = Settings(result);
      if (mounted) reset();
      widget.notify('Settings saved');
    } catch (e) {
      if (startupChanged) {
        try {
          if (original.autostart) {
            await launchAtStartup.enable();
          } else {
            await launchAtStartup.disable();
          }
        } catch (_) {}
      }
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    storage.dispose();
    directory.dispose();
    super.dispose();
  }

  Widget row(
    String title,
    String subtitle,
    Widget control, {
    double width = 230,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(7),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final label = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ],
          );
          if (constraints.maxWidth < 480)
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [label, const SizedBox(height: 12), control],
            );
          return Row(
            children: [
              Expanded(child: label),
              const SizedBox(width: 20),
              SizedBox(width: width, child: control),
            ],
          );
        },
      ),
    );
  }

  Widget toggle(bool value, ValueChanged<bool>? onChanged) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      Switch(value: value, onChanged: busy ? null : onChanged),
      const SizedBox(width: 8),
      SizedBox(width: 26, child: Text(value ? 'On' : 'Off')),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sections = ['Storage', 'Desktop', 'Appearance'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text(
            'Manage storage, node behavior and your interface.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          const Divider(height: 1),
          const SizedBox(height: 18),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 132,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final section in sections)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: TextButton(
                            style: TextButton.styleFrom(
                              alignment: Alignment.centerLeft,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              backgroundColor: category == section
                                  ? scheme.primaryContainer
                                  : Colors.transparent,
                              foregroundColor: category == section
                                  ? scheme.onPrimaryContainer
                                  : scheme.onSurfaceVariant,
                            ),
                            onPressed: () => setState(() => category = section),
                            child: Text(section),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          category,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 14),
                        if (category == 'Storage') ...[
                          row(
                            'Storage allocation',
                            'Maximum space the local IPFS node may use.',
                            TextField(
                              controller: storage,
                              enabled: !busy,
                              decoration: const InputDecoration(
                                hintText: '20GB',
                              ),
                            ),
                          ),
                          row(
                            'Replication target',
                            'Number of distinct active devices required for a file to be marked safe.',
                            Row(
                              children: [
                                Expanded(
                                  child: Slider(
                                    value: target.clamp(1, 10).toDouble(),
                                    min: 1,
                                    max: 10,
                                    divisions: 9,
                                    onChanged: busy
                                        ? null
                                        : (v) => setState(
                                            () => target = v.round(),
                                          ),
                                  ),
                                ),
                                Text('$target'),
                              ],
                            ),
                          ),
                          row(
                            'Download location',
                            'Files are saved directly to this folder.',
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: directory,
                                    enabled: !busy,
                                    decoration: const InputDecoration(
                                      hintText: 'Downloads',
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Choose directory',
                                  onPressed: busy
                                      ? null
                                      : () async {
                                          final path = await FilePicker.platform
                                              .getDirectoryPath();
                                          if (path != null && mounted)
                                            directory.text = path;
                                        },
                                  icon: const Icon(Icons.folder_open_outlined),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (category == 'Desktop') ...[
                          row(
                            'Keep running on close',
                            widget.trayReady
                                ? 'Keep the node and transfers running in the system tray.'
                                : 'The system tray is unavailable in this session.',
                            toggle(
                              background,
                              widget.trayReady
                                  ? (v) => setState(() => background = v)
                                  : null,
                            ),
                            width: 100,
                          ),
                          row(
                            'Start on login',
                            'Launch your storage node when you sign into this computer.',
                            toggle(
                              autostart,
                              (v) => setState(() => autostart = v),
                            ),
                            width: 100,
                          ),
                          row(
                            'App links',
                            'Open x13file:// share links with this application.',
                            OutlinedButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      try {
                                        await registerLinks();
                                        widget.notify(
                                          'Share link registration requested',
                                        );
                                      } catch (e) {
                                        widget.notify(e.toString());
                                      }
                                    },
                              child: const Text('Register links'),
                            ),
                          ),
                        ],
                        if (category == 'Appearance') ...[
                          row(
                            'Color theme',
                            'Choose how the desktop client looks.',
                            SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment(
                                  value: true,
                                  icon: Icon(Icons.dark_mode_outlined),
                                  label: Text('Dark'),
                                ),
                                ButtonSegment(
                                  value: false,
                                  icon: Icon(Icons.light_mode_outlined),
                                  label: Text('Light'),
                                ),
                              ],
                              selected: {widget.dark},
                              showSelectedIcon: false,
                              onSelectionChanged: (value) {
                                if (value.first != widget.dark)
                                  widget.onTheme();
                              },
                            ),
                          ),
                          Text(
                            'Interface preview',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Your vault',
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Files stay on your network.',
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                LinearProgressIndicator(
                                  value: .65,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 9,
                                      ),
                                      decoration: BoxDecoration(
                                        color: scheme.primary,
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      child: Text(
                                        'Primary',
                                        style: TextStyle(
                                          color: widget.dark
                                              ? scheme.surface
                                              : scheme.onPrimary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 9,
                                      ),
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: scheme.outlineVariant,
                                        ),
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      child: const Text('Secondary'),
                                    ),
                                  ],
                                ),
                              ],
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
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(error!, style: TextStyle(color: scheme.error)),
            ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    dirty ? 'Unsaved changes' : 'All settings saved',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: dirty && !busy ? reset : null,
                  child: const Text('Reset'),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: dirty && !busy ? save : null,
                  child: Text(busy ? 'Saving…' : 'Save settings'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
