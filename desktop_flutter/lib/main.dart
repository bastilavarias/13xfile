import 'dart:async';
import 'dart:io';
import 'package:app_links/app_links.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'core/controller.dart';
import 'core/desktop.dart';
import 'core/models.dart';
import 'core/theme.dart';
import 'settings_pane.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  final links = AppLinks();
  final initial = args.where(isShareLink).firstOrNull ?? '';
  final gate = await InstanceGate.acquire(initial);
  if (gate == null) {
    exit(0);
  }
  final preferences = await SharedPreferences.getInstance();
  launchAtStartup.setup(
    appName: '13xfile',
    appPath: Platform.resolvedExecutable,
    args: ['--background'],
  );
  await windowManager.setPreventClose(true);
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      size: Size(1280, 820),
      minimumSize: Size(920, 680),
      title: '13xfile',
      center: true,
    ),
    () async {
      if (!args.contains('--background') || initial.isNotEmpty)
        await showDesktop();
    },
  );
  runApp(
    ProviderScope(
      child: DesktopApp(
        gate: gate,
        preferences: preferences,
        links: links,
        background: args.contains('--background'),
      ),
    ),
  );
}

class DesktopApp extends ConsumerStatefulWidget {
  const DesktopApp({
    super.key,
    required this.gate,
    required this.preferences,
    required this.links,
    required this.background,
  });
  final InstanceGate gate;
  final SharedPreferences preferences;
  final AppLinks links;
  final bool background;
  @override
  ConsumerState<DesktopApp> createState() => _DesktopAppState();
}

class _DesktopAppState extends ConsumerState<DesktopApp>
    with WindowListener, TrayListener {
  final navigator = GlobalKey<NavigatorState>();
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final incoming = <String>[];
  StreamSubscription<Uri>? _links;
  bool dark = true, trayReady = false, quitting = false, showingLink = false;
  late DesktopController controller;
  Uint8List? logo;

  @override
  void initState() {
    super.initState();
    controller = ref.read(controllerProvider);
    dark = widget.preferences.getBool('dark') ?? true;
    windowManager.addListener(this);
    trayManager.addListener(this);
    widget.gate.onMessage = (link) {
      unawaited(showDesktop());
      if (isShareLink(link)) enqueueLink(link);
    };
    incoming.addAll(widget.gate.pending.where(isShareLink));
    widget.gate.pending.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(initialize());
    });
  }

  Future<void> initialize() async {
    try {
      final bytes = await brandBytes('wordmark');
      if (mounted) setState(() => logo = bytes);
    } catch (_) {}
    try {
      await setupTray();
      if (mounted) setState(() => trayReady = true);
      if (widget.background && incoming.isEmpty) await windowManager.hide();
    } catch (_) {
      if (widget.background) await showDesktop();
      notify('System tray unavailable on this desktop.');
    }
    try {
      _links = widget.links.uriLinkStream.listen(
        (uri) => enqueueLink(uri.toString()),
        onError: (_) {},
      );
      final link = await widget.links.getInitialLink();
      if (link != null) enqueueLink(link.toString());
    } catch (_) {}
    await controller.start();
    unawaited(showNextLink());
  }

  void enqueueLink(String value) {
    if (!isShareLink(value) || incoming.contains(value)) return;
    incoming.add(value);
    unawaited(showDesktop());
    unawaited(showNextLink());
  }

  Future<void> showNextLink() async {
    if (showingLink ||
        incoming.isEmpty ||
        !controller.engine.ready ||
        navigator.currentContext == null)
      return;
    showingLink = true;
    final link = incoming.removeAt(0);
    try {
      await openIncoming(
        navigator.currentContext!,
        controller,
        notify,
        initial: link,
      );
    } finally {
      showingLink = false;
      if (incoming.isNotEmpty) unawaited(showNextLink());
    }
  }

  void notify(String value) =>
      messenger.currentState?.showSnackBar(SnackBar(content: Text(value)));
  void toggleTheme() {
    setState(() => dark = !dark);
    unawaited(widget.preferences.setBool('dark', dark));
  }

  @override
  void onWindowClose() {
    if (trayReady && (controller.state?.settings.background ?? false)) {
      unawaited(windowManager.hide());
    } else {
      unawaited(quit());
    }
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(showDesktop());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem item) {
    if (item.key == 'open') unawaited(showDesktop());
    if (item.key == 'quit') unawaited(quit());
    if (item.key == 'pause')
      unawaited(() async {
        try {
          await controller.post('pause', {
            'paused': !(controller.state?.paused ?? false),
          });
        } catch (_) {
          await showDesktop();
          notify('Could not change transfer pause state.');
        }
      }());
  }

  Future<void> quit() async {
    if (quitting) return;
    quitting = true;
    await controller.shutdown();
    await widget.gate.close();
    if (trayReady) {
      try {
        await destroyTray();
      } catch (_) {}
    }
    await windowManager.destroy();
    exit(0);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    unawaited(_links?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(controllerProvider);
    if (incoming.isNotEmpty && state.engine.ready && !showingLink) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(showNextLink()),
      );
    }
    return MaterialApp(
      title: '13xfile',
      navigatorKey: navigator,
      scaffoldMessengerKey: messenger,
      debugShowCheckedModeBanner: false,
      theme: desktopTheme(dark),
      home: VaultScreen(
        controller: state,
        logo: logo,
        dark: dark,
        onTheme: toggleTheme,
        notify: notify,
        trayReady: trayReady,
      ),
    );
  }
}

String bytes(int n) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = n.toDouble(), index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return '${value.toStringAsFixed(index == 0 ? 0 : 1)} ${units[index]}';
}

String date(String value) {
  final parsed = DateTime.tryParse(value)?.toLocal();
  return parsed == null
      ? '—'
      : '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
}

Future<void> copyValue(String value, void Function(String) notify) async {
  await Clipboard.setData(ClipboardData(text: value));
  notify('Copied to clipboard');
}

Future<bool> confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    ) ??
    false;

class VaultScreen extends StatefulWidget {
  const VaultScreen({
    super.key,
    required this.controller,
    required this.logo,
    required this.dark,
    required this.onTheme,
    required this.notify,
    required this.trayReady,
  });
  final DesktopController controller;
  final Uint8List? logo;
  final bool dark, trayReady;
  final VoidCallback onTheme;
  final void Function(String) notify;
  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  String query = '', visibility = 'public', scope = 'all', sort = 'newest';
  bool drawer = false,
      dragging = false,
      vaultBusy = false,
      settingsOpen = false;
  final code = TextEditingController();
  DesktopController get c => widget.controller;
  AppState? get state => c.state;
  void toast(String value) => widget.notify(value);
  Future<void> act(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      toast(e.toString());
    }
  }

  Future<void> upload(List<String> paths) => act(() async {
    if (paths.isEmpty || state?.hasVault != true) return;
    await c.post('uploads/paths', {
      'paths': paths,
      'visibility': visibility,
      'shareToFeed': false,
    });
    if (mounted) setState(() => drawer = true);
  });
  Future<void> chooseFiles() => act(() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result != null) await upload(result.paths.whereType<String>().toList());
  });
  Future<void> join(String value) async {
    if (vaultBusy) return;
    setState(() => vaultBusy = true);
    try {
      final result = await c.post('vault', {'code': value.trim()});
      if (value.trim().isEmpty && mounted)
        await showValue(
          context,
          'Your vault recovery code',
          str(result, 'joinCode'),
          'Save this code securely. Anyone with it can join your vault.',
          toast,
        );
    } catch (e) {
      toast(e.toString());
    } finally {
      if (mounted) setState(() => vaultBusy = false);
    }
  }

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = state;
    final scheme = Theme.of(context).colorScheme;
    final active = s?.transfers.where((t) => t.active).length ?? 0;
    final ready = c.engine.ready && s != null;
    final canBrowse = ready && s.hasVault;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () {
          if (canBrowse) unawaited(chooseFiles());
        },
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true): () {
          if (canBrowse) unawaited(chooseFiles());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              buildSidebar(s, ready),
              Expanded(
                child: Column(
                  children: [
                    if (c.error != null || (s?.fatal.isNotEmpty ?? false))
                      MaterialBanner(
                        content: Text(c.error ?? s!.fatal),
                        actions: [
                          TextButton(
                            onPressed: c.starting
                                ? null
                                : () {
                                    if (c.engine.ready) {
                                      unawaited(c.refresh());
                                    } else {
                                      unawaited(c.start());
                                    }
                                  },
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: !ready
                                ? buildDisconnected()
                                : IndexedStack(
                                    index: settingsOpen ? 1 : 0,
                                    children: [
                                      canBrowse
                                          ? buildVault(s)
                                          : buildWelcome(s),
                                      SettingsPane(
                                        controller: c,
                                        trayReady: widget.trayReady,
                                        dark: widget.dark,
                                        onTheme: widget.onTheme,
                                        notify: toast,
                                      ),
                                    ],
                                  ),
                          ),
                          if (ready && drawer)
                            Positioned(
                              right: 18,
                              bottom: 10,
                              top: 12,
                              width: 340,
                              child: Material(
                                color: scheme.surface,
                                elevation: 10,
                                shadowColor: Colors.black26,
                                borderRadius: BorderRadius.circular(10),
                                clipBehavior: Clip.antiAlias,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: scheme.outlineVariant,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: buildTransfers(s),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (ready)
                      Container(
                        height: 45,
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: scheme.outlineVariant),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              s.online
                                  ? Icons.cloud_done_outlined
                                  : Icons.cloud_off_outlined,
                              size: 17,
                              color: s.online
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              s.online
                                  ? '${s.peers} peers connected'
                                  : 'Node offline',
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                            const Spacer(),
                            if (s.paused)
                              Text(
                                'Paused',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            TextButton.icon(
                              onPressed: () => act(() async {
                                await c.post('pause', {'paused': !s.paused});
                              }),
                              icon: Icon(
                                s.paused ? Icons.play_arrow : Icons.pause,
                                size: 16,
                              ),
                              label: Text(s.paused ? 'Resume' : 'Pause'),
                            ),
                            TextButton.icon(
                              onPressed: () => setState(() => drawer = !drawer),
                              icon: Icon(
                                drawer
                                    ? Icons.keyboard_arrow_down
                                    : Icons.swap_vert,
                                size: 17,
                              ),
                              label: Text('$active active transfers'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget navItem(
    String label,
    IconData icon,
    VoidCallback? action, {
    bool selected = false,
    String? trailing,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: TextButton(
        key: ValueKey('nav-$label'),
        onPressed: action,
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          backgroundColor: selected
              ? scheme.primaryContainer
              : Colors.transparent,
          foregroundColor: selected
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant,
        ),
        child: Row(
          children: [
            Icon(icon, size: 19),
            const SizedBox(width: 10),
            Expanded(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (trailing != null)
              Text(trailing, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    );
  }

  void selectScope(String value) => setState(() {
    scope = value;
    settingsOpen = false;
    drawer = false;
  });

  Widget buildSidebar(AppState? s, bool ready) {
    final scheme = Theme.of(context).colorScheme;
    final files = s?.files ?? <VaultFile>[];
    return Container(
      width: 182,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(right: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 24, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: widget.logo != null
                    ? Image.memory(
                        widget.logo!,
                        width: 128,
                        height: 40,
                        fit: BoxFit.contain,
                      )
                    : Text(
                        '13xfile',
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          color: scheme.primary,
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 36),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 0, 12),
              child: Text(
                'Vault',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            navItem(
              'All files',
              Icons.folder_outlined,
              () => selectScope('all'),
              selected: !settingsOpen && scope == 'all',
              trailing: ready && s!.hasVault ? '${files.length}' : null,
            ),
            navItem(
              'Public',
              Icons.public_outlined,
              ready && s!.hasVault ? () => selectScope('public') : null,
              selected: !settingsOpen && scope == 'public',
            ),
            navItem(
              'Encrypted',
              Icons.lock_outline,
              ready && s!.hasVault ? () => selectScope('encrypted') : null,
              selected: !settingsOpen && scope == 'encrypted',
            ),
            const SizedBox(height: 18),
            navItem(
              'Open link',
              Icons.link,
              ready ? () => openIncoming(context, c, toast) : null,
            ),
            navItem(
              'Recovery code',
              Icons.key_outlined,
              ready && s!.hasVault
                  ? () => showValue(
                      context,
                      'Vault recovery code',
                      str(s.vault, 'joinCode'),
                      'Keep this code private.',
                      toast,
                    )
                  : null,
            ),
            const Spacer(),
            if (ready) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Storage allocation',
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      s!.settings.storage,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              const SizedBox(height: 9),
            ],
            navItem(
              'Settings',
              Icons.settings_outlined,
              ready
                  ? () => setState(() {
                      settingsOpen = true;
                      drawer = false;
                    })
                  : null,
              selected: settingsOpen,
            ),
            navItem(
              widget.dark ? 'Light mode' : 'Dark mode',
              widget.dark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              widget.onTheme,
            ),
          ],
        ),
      ),
    );
  }

  Widget buildDisconnected() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.logo != null)
          Image.memory(widget.logo!, width: 180, height: 58),
        const SizedBox(height: 24),
        if (c.starting) const CircularProgressIndicator(),
        const SizedBox(height: 18),
        Text(
          c.starting
              ? 'Starting your storage node…'
              : 'Engine is not connected',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 10),
        if (!c.starting)
          FilledButton(onPressed: c.start, child: const Text('Start engine')),
      ],
    ),
  );

  Widget buildWelcome(AppState s) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(30),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.logo != null)
                Center(
                  child: Image.memory(widget.logo!, width: 190, height: 64),
                )
              else
                Icon(Icons.shield_outlined, size: 52, color: scheme.primary),
              const SizedBox(height: 30),
              Text(
                s.needsVault
                    ? 'Your own decentralized vault'
                    : 'Opening your vault…',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              Text(
                s.needsVault
                    ? 'Create a vault or join another device using your recovery code.'
                    : 'Your saved vault is being restored.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 28),
              if (s.needsVault) ...[
                FilledButton.icon(
                  onPressed: vaultBusy ? null : () => join(''),
                  icon: const Icon(Icons.add),
                  label: const Text('Create vault'),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    const Expanded(child: Divider()),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'Already have a vault?',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    const Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: code,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Recovery code'),
                  enabled: !vaultBusy,
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: vaultBusy
                      ? null
                      : () {
                          if (code.text.trim().isNotEmpty)
                            unawaited(join(code.text));
                        },
                  child: const Text('Join vault'),
                ),
              ] else
                const LinearProgressIndicator(),
              if (vaultBusy)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: LinearProgressIndicator(),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget buildVault(AppState s) {
    final scheme = Theme.of(context).colorScheme;
    final all = s.files;
    final files = all
        .where(
          (f) =>
              (scope == 'all' || (scope == 'encrypted') == f.encrypted) &&
              (f.name.toLowerCase().contains(query.toLowerCase()) ||
                  f.cid.contains(query)),
        )
        .toList();
    files.sort(
      (a, b) => sort == 'name'
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : sort == 'size'
          ? b.size.compareTo(a.size)
          : b.addedAt.compareTo(a.addedAt),
    );
    final safe = all.where((f) => f.replicas >= s.settings.target).length;
    final title = scope == 'all'
        ? 'My vault'
        : scope == 'public'
        ? 'Public files'
        : 'Encrypted files';
    return DropTarget(
      onDragEntered: (_) => setState(() => dragging = true),
      onDragExited: (_) => setState(() => dragging = false),
      onDragDone: (detail) {
        setState(() => dragging = false);
        unawaited(upload(detail.files.map((f) => f.path).toList()));
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 14),
        decoration: BoxDecoration(
          border: Border.all(
            color: dragging ? scheme.primary : Colors.transparent,
            width: 2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        scope == 'all'
                            ? 'Manage your files across your decentralized network.'
                            : scope == 'public'
                            ? 'Files that can be shared through public links.'
                            : 'Files encrypted locally before entering IPFS.',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                        maxLines: 2,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                FilledButton.icon(
                  onPressed: chooseFiles,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Upload files'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Divider(height: 1),
            const SizedBox(height: 18),
            Row(
              children: [
                metric('Total files', '${all.length}', Icons.folder_outlined),
                metric(
                  'Vault size',
                  bytes(all.fold<int>(0, (sum, f) => sum + f.size)),
                  Icons.storage_outlined,
                ),
                metric(
                  'Safe files',
                  '$safe / ${all.length}',
                  Icons.verified_user_outlined,
                ),
              ],
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (value) => setState(() => query = value),
                    decoration: const InputDecoration(
                      hintText: 'Search files or CID',
                      prefixIcon: Icon(Icons.search, size: 19),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: sort,
                      icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                      items: const [
                        DropdownMenuItem(
                          value: 'newest',
                          child: Text('Newest'),
                        ),
                        DropdownMenuItem(value: 'name', child: Text('Name')),
                        DropdownMenuItem(value: 'size', child: Text('Size')),
                      ],
                      onChanged: (v) => setState(() => sort = v!),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${files.length} ${files.length == 1 ? 'file' : 'files'}',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                Text(
                  'Upload as',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'public',
                      icon: Icon(Icons.public, size: 15),
                      label: Text('Public'),
                    ),
                    ButtonSegment(
                      value: 'private',
                      icon: Icon(Icons.lock_outline, size: 15),
                      label: Text('Encrypted'),
                    ),
                  ],
                  selected: {visibility},
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  ),
                  onSelectionChanged: (value) =>
                      setState(() => visibility = value.first),
                ),
              ],
            ),
            const SizedBox(height: 13),
            Expanded(
              child: files.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_open_outlined,
                            size: 46,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            all.isEmpty
                                ? 'Your vault is empty'
                                : 'No matching files',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            all.isEmpty
                                ? 'Drop files here or choose files to get started.'
                                : 'Try another search or file category.',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                          if (all.isEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: OutlinedButton(
                                onPressed: chooseFiles,
                                child: const Text('Choose files'),
                              ),
                            ),
                        ],
                      ),
                    )
                  : Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: DefaultTextStyle(
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                            child: const Row(
                              children: [
                                Expanded(flex: 5, child: Text('Name')),
                                Expanded(flex: 2, child: Text('Size')),
                                Expanded(flex: 2, child: Text('Added')),
                                Expanded(flex: 3, child: Text('Replication')),
                                SizedBox(width: 40),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: ListView.separated(
                            itemCount: files.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) =>
                                fileRow(files[index], s.settings.target),
                          ),
                        ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                dragging
                    ? 'Release to upload'
                    : 'Drop files anywhere in the vault',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget metric(String label, String value, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: scheme.primary, size: 17),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              value,
              style: Theme.of(context).textTheme.headlineSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget fileRow(VaultFile f, int target) {
    final safe = f.replicas >= target;
    return InkWell(
      onTap: () => details(context, f, target, toast),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Row(
                children: [
                  Icon(
                    f.encrypted
                        ? Icons.lock_outline
                        : Icons.insert_drive_file_outlined,
                    color: blue,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          f.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${f.encrypted ? 'Encrypted' : 'Public'} · ${f.local ? 'Local' : 'Remote'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(flex: 2, child: Text(bytes(f.size))),
            Expanded(flex: 2, child: Text(date(f.addedAt))),
            Expanded(
              flex: 3,
              child: Text(
                '${f.replicas} / $target  ${safe ? 'Safe' : 'Replicating'}',
                style: TextStyle(
                  color: safe
                      ? safeGreen
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            SizedBox(
              width: 40,
              child: PopupMenuButton<String>(
                tooltip: 'File actions',
                onSelected: (action) =>
                    unawaited(fileAction(action, f, target)),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'details', child: Text('Details')),
                  PopupMenuItem(value: 'download', child: Text('Download')),
                  PopupMenuItem(value: 'share', child: Text('Share')),
                  PopupMenuItem(
                    value: 'remove',
                    child: Text('Remove from vault'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> fileAction(
    String action,
    VaultFile f,
    int target,
  ) => act(() async {
    final id = Uri.encodeComponent(f.id);
    switch (action) {
      case 'details':
        await details(context, f, target, toast);
        break;
      case 'download':
        final result = await c.post('files/$id/save');
        toast('Saved to ${str(result, 'path')}');
        break;
      case 'share':
        final result = await c.get('files/$id/share');
        if (mounted) await shareDialog(context, f, result, toast);
        break;
      case 'remove':
        if (await confirm(
          context,
          'Remove from vault?',
          'This publishes a signed removal. Copies already shared outside the vault are not erased.',
        )) {
          await c.post('files/$id/remove');
          toast('File removed');
        }
        break;
    }
  });

  Widget buildTransfers(AppState s) {
    final transfers = [...s.transfers]
      ..sort(
        (a, b) => str(b.json, 'updatedAt').compareTo(str(a.json, 'updatedAt')),
      );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Transfers',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Close transfers',
                  onPressed: () => setState(() => drawer = false),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Expanded(
              child: transfers.isEmpty
                  ? const Center(child: Text('No transfers'))
                  : ListView.builder(
                      itemCount: transfers.length,
                      itemBuilder: (context, i) {
                        final t = transfers[i];
                        return ListTile(
                          dense: true,
                          title: Text(t.name, overflow: TextOverflow.ellipsis),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.error.isEmpty ? t.stage : t.error,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (t.active)
                                LinearProgressIndicator(value: t.progress),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (t.active)
                                Text('${(t.progress * 100).round()}%'),
                              if (t.active)
                                IconButton(
                                  tooltip: 'Cancel',
                                  onPressed: () => act(() async {
                                    await c.post(
                                      'transfers/${Uri.encodeComponent(t.id)}/cancel',
                                    );
                                  }),
                                  icon: const Icon(Icons.close),
                                ),
                              if (t.status == 'failed' ||
                                  t.status == 'cancelled')
                                IconButton(
                                  tooltip: 'Retry',
                                  onPressed: () => act(() async {
                                    await c.post(
                                      'transfers/${Uri.encodeComponent(t.id)}/retry',
                                    );
                                  }),
                                  icon: const Icon(Icons.refresh),
                                ),
                              if (!t.active)
                                IconButton(
                                  tooltip: 'Remove history',
                                  onPressed: () => act(() async {
                                    await c.post(
                                      'transfers/${Uri.encodeComponent(t.id)}/remove',
                                    );
                                  }),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showValue(
  BuildContext context,
  String title,
  String value,
  String description,
  void Function(String) notify,
) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text(title),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(description),
          const SizedBox(height: 12),
          SelectableText(value),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => copyValue(value, notify),
        child: const Text('Copy'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Done'),
      ),
    ],
  ),
);

Future<void> details(
  BuildContext context,
  VaultFile f,
  int target,
  void Function(String) notify,
) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text(f.name),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${bytes(f.size)} · ${f.encrypted ? 'Encrypted' : 'Public'} · ${date(f.addedAt)}',
            ),
            const SizedBox(height: 12),
            const Text('Content identifier (CID)'),
            SelectableText(f.cid),
            const SizedBox(height: 16),
            Text('Active signed replicas: ${f.replicas} / $target'),
            for (final receipt in f.receipts)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.verified_user_outlined),
                title: SelectableText(str(receipt, 'deviceId')),
                subtitle: Text(
                  '${str(receipt, 'peerId')} · ${date(str(receipt, 'at'))}',
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => copyValue(f.cid, notify),
        child: const Text('Copy CID'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Close'),
      ),
    ],
  ),
);

Future<void> shareDialog(
  BuildContext context,
  VaultFile file,
  Json links,
  void Function(String) notify,
) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text('Share ${file.name}'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              file.encrypted
                  ? 'Anyone with this app link can decrypt this individual file. Share it only with trusted recipients.'
                  : 'Share the browser link or open the file in another 13xfile desktop client.',
            ),
            for (final entry in [
              ('Web link', str(links, 'webLink')),
              ('App link', str(links, 'link')),
              ('CID', file.cid),
            ])
              if (entry.$2.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  entry.$1,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Row(
                  children: [
                    Expanded(child: SelectableText(entry.$2, maxLines: 3)),
                    IconButton(
                      tooltip: 'Copy',
                      onPressed: () => copyValue(entry.$2, notify),
                      icon: const Icon(Icons.copy),
                    ),
                  ],
                ),
                if (entry.$1 == 'Web link')
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse(entry.$2),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('Open in browser'),
                  ),
              ],
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Done'),
      ),
    ],
  ),
);

Future<void> openIncoming(
  BuildContext context,
  DesktopController c,
  void Function(String) notify, {
  String initial = '',
}) async {
  final input = TextEditingController(text: initial);
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        bool busy = false;
        String? error;
        return StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            title: const Text('Open a 13xfile link'),
            content: SizedBox(
              width: 500,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: input,
                    minLines: 2,
                    maxLines: 5,
                    decoration: InputDecoration(
                      labelText: 'App share link',
                      errorText: error,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'The file will be saved directly to your configured downloads folder.',
                  ),
                  if (busy) const LinearProgressIndicator(),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        final link = input.text.trim();
                        if (!isShareLink(link)) {
                          setState(() => error = 'Enter a 13xfile app link');
                          return;
                        }
                        setState(() {
                          busy = true;
                          error = null;
                        });
                        try {
                          final result = await c.post('share/save', {
                            'link': link,
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          notify('Saved to ${str(result, 'path')}');
                        } catch (e) {
                          if (ctx.mounted)
                            setState(() {
                              busy = false;
                              error =
                                  'Download failed. Check the link and node connection.';
                            });
                        }
                      },
                child: const Text('Download'),
              ),
            ],
          ),
        );
      },
    );
  } finally {
    input.dispose();
  }
}
