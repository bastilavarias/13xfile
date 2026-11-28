import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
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

const blue = Color(0xff1689ef);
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
    final scheme = ColorScheme.fromSeed(
      seedColor: blue,
      brightness: dark ? Brightness.dark : Brightness.light,
      surface: dark ? const Color(0xff101e2d) : const Color(0xfff8fafc),
    );
    return MaterialApp(
      title: '13xfile',
      navigatorKey: navigator,
      scaffoldMessengerKey: messenger,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        scaffoldBackgroundColor: dark
            ? const Color(0xff081320)
            : const Color(0xfff3f6fa),
        dividerColor: scheme.outlineVariant,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          isDense: true,
        ),
        cardTheme: CardThemeData(
          color: scheme.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: scheme.outlineVariant),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: blue,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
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
  bool drawer = false, dragging = false, vaultBusy = false;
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
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () {
          if (s?.hasVault == true) unawaited(chooseFiles());
        },
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true): () {
          if (s?.hasVault == true) unawaited(chooseFiles());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Column(
            children: [
              Container(
                height: 76,
                padding: const EdgeInsets.symmetric(horizontal: 28),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: scheme.outlineVariant),
                  ),
                ),
                child: Row(
                  children: [
                    if (widget.logo != null)
                      Image.memory(
                        widget.logo!,
                        width: 142,
                        height: 44,
                        fit: BoxFit.contain,
                      )
                    else
                      const Text(
                        '13xfile',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: blue,
                        ),
                      ),
                    const SizedBox(width: 32),
                    Text(
                      'Vault',
                      style: TextStyle(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      s?.online == true ? Icons.circle : Icons.circle_outlined,
                      size: 11,
                      color: s?.online == true
                          ? const Color(0xff39bb8d)
                          : scheme.outline,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      s?.online == true
                          ? '${s!.peers} peers connected'
                          : 'Node offline',
                    ),
                    const SizedBox(width: 18),
                    IconButton(
                      tooltip: 'Open a share link',
                      onPressed: c.engine.ready
                          ? () => openIncoming(context, c, toast)
                          : null,
                      icon: const Icon(Icons.link),
                    ),
                    IconButton(
                      tooltip: 'Toggle theme',
                      onPressed: widget.onTheme,
                      icon: Icon(
                        widget.dark
                            ? Icons.light_mode_outlined
                            : Icons.dark_mode_outlined,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Settings',
                      onPressed: s == null
                          ? null
                          : () => settingsDialog(
                              context,
                              c,
                              toast,
                              widget.trayReady,
                            ),
                      icon: const Icon(Icons.settings_outlined),
                    ),
                  ],
                ),
              ),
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
                child: !c.engine.ready || s == null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (c.starting) const CircularProgressIndicator(),
                            const SizedBox(height: 16),
                            Text(
                              c.starting
                                  ? 'Starting your storage node…'
                                  : 'Engine is not connected',
                            ),
                            if (!c.starting)
                              FilledButton(
                                onPressed: c.start,
                                child: const Text('Start engine'),
                              ),
                          ],
                        ),
                      )
                    : !s.hasVault
                    ? Center(
                        child: SizedBox(
                          width: 440,
                          child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Icon(
                                    Icons.shield_outlined,
                                    size: 44,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    s.needsVault
                                        ? 'Your own decentralized vault'
                                        : 'Opening your vault…',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.headlineSmall,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    s.needsVault
                                        ? 'Create a vault or join another device using your recovery code.'
                                        : 'Your saved vault is being restored.',
                                  ),
                                  const SizedBox(height: 20),
                                  if (s.needsVault) ...[
                                    FilledButton(
                                      onPressed: vaultBusy
                                          ? null
                                          : () => join(''),
                                      child: const Text('Create vault'),
                                    ),
                                    const SizedBox(height: 20),
                                    TextField(
                                      controller: code,
                                      obscureText: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Recovery code',
                                      ),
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
                                      padding: EdgeInsets.only(top: 12),
                                      child: LinearProgressIndicator(),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )
                    : buildVault(s),
              ),
              if (s != null && drawer)
                SizedBox(height: 250, child: buildTransfers(s)),
              if (s != null)
                Container(
                  height: 47,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.swap_vert, size: 18, color: scheme.primary),
                      const SizedBox(width: 8),
                      Text('$active active transfers'),
                      const SizedBox(width: 8),
                      if (s.paused) const Text('• Paused'),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () => act(() async {
                          await c.post('pause', {'paused': !s.paused});
                        }),
                        icon: Icon(s.paused ? Icons.play_arrow : Icons.pause),
                        label: Text(s.paused ? 'Resume' : 'Pause'),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(() => drawer = !drawer),
                        icon: Icon(
                          drawer
                              ? Icons.keyboard_arrow_down
                              : Icons.keyboard_arrow_up,
                        ),
                        label: const Text('Transfers'),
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
    return DropTarget(
      onDragEntered: (_) => setState(() => dragging = true),
      onDragExited: (_) => setState(() => dragging = false),
      onDragDone: (detail) {
        setState(() => dragging = false);
        unawaited(upload(detail.files.map((f) => f.path).toList()));
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 12),
        decoration: BoxDecoration(
          border: Border.all(
            color: dragging ? blue : Colors.transparent,
            width: 2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'My vault',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const Text('Your files, on your network.'),
                  ],
                ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: () => showValue(
                    context,
                    'Vault recovery code',
                    str(s.vault, 'joinCode'),
                    'Keep this code private.',
                    toast,
                  ),
                  icon: const Icon(Icons.key),
                  label: const Text('Recovery code'),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: chooseFiles,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Upload files'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                stat('Files', '${all.length}', Icons.folder_outlined),
                const SizedBox(width: 12),
                stat(
                  'Vault size',
                  bytes(all.fold<int>(0, (sum, f) => sum + f.size)),
                  Icons.storage_outlined,
                ),
                const SizedBox(width: 12),
                stat(
                  'Replicated',
                  '$safe / ${all.length}',
                  Icons.verified_user_outlined,
                ),
                const SizedBox(width: 12),
                stat('Allocation', s.settings.storage, Icons.dns_outlined),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (value) => setState(() => query = value),
                    decoration: const InputDecoration(
                      hintText: 'Search files or CID',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: scope,
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All files')),
                    DropdownMenuItem(value: 'public', child: Text('Public')),
                    DropdownMenuItem(
                      value: 'encrypted',
                      child: Text('Encrypted'),
                    ),
                  ],
                  onChanged: (v) => setState(() => scope = v!),
                ),
                const SizedBox(width: 16),
                DropdownButton<String>(
                  value: sort,
                  items: const [
                    DropdownMenuItem(value: 'newest', child: Text('Newest')),
                    DropdownMenuItem(value: 'name', child: Text('Name')),
                    DropdownMenuItem(value: 'size', child: Text('Size')),
                  ],
                  onChanged: (v) => setState(() => sort = v!),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Upload as'),
                const SizedBox(width: 10),
                ChoiceChip(
                  label: const Text('Public'),
                  selected: visibility == 'public',
                  onSelected: (_) => setState(() => visibility = 'public'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Encrypted'),
                  selected: visibility == 'private',
                  onSelected: (_) => setState(() => visibility = 'private'),
                ),
                const Spacer(),
                Text(
                  dragging
                      ? 'Release to upload'
                      : 'Drop files anywhere in the vault',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: files.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_open,
                            size: 48,
                            color: scheme.outline,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            all.isEmpty
                                ? 'Your vault is empty'
                                : 'No matching files',
                          ),
                          if (all.isEmpty)
                            TextButton(
                              onPressed: chooseFiles,
                              child: const Text('Choose files to upload'),
                            ),
                        ],
                      ),
                    )
                  : Card(
                      child: Column(
                        children: [
                          const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Expanded(flex: 5, child: Text('Name')),
                                Expanded(flex: 2, child: Text('Size')),
                                Expanded(flex: 2, child: Text('Added')),
                                Expanded(flex: 3, child: Text('Replication')),
                                SizedBox(width: 52),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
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
            ),
          ],
        ),
      ),
    );
  }

  Widget stat(String label, String value, IconData icon) => Expanded(
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: blue, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                  Text(
                    value,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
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

  Widget fileRow(VaultFile f, int target) {
    final safe = f.replicas >= target;
    return InkWell(
      onTap: () => details(context, f, target, toast),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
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
                      ? const Color(0xff36a87d)
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            SizedBox(
              width: 52,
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
      margin: const EdgeInsets.fromLTRB(28, 0, 28, 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Transfers', style: Theme.of(context).textTheme.titleMedium),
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

Future<void> settingsDialog(
  BuildContext context,
  DesktopController c,
  void Function(String) notify,
  bool trayReady,
) async {
  final settings = c.state!.settings;
  final storage = TextEditingController(text: settings.storage),
      dir = TextEditingController(text: settings.downloadDir);
  var target = settings.target,
      background = settings.background,
      autostart = settings.autostart,
      busy = false;
  String? error;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Settings'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Storage allocation',
                    style: Theme.of(ctx).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: storage,
                    decoration: const InputDecoration(
                      labelText: 'Maximum storage (e.g. 20GB)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('Replication target: $target devices'),
                  Slider(
                    value: target.clamp(1, 10).toDouble(),
                    min: 1,
                    max: 10,
                    divisions: 9,
                    onChanged: (v) => setState(() => target = v.round()),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: dir,
                          decoration: const InputDecoration(
                            labelText: 'Download directory',
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Choose directory',
                        onPressed: () async {
                          final value = await FilePicker.platform
                              .getDirectoryPath();
                          if (value != null) dir.text = value;
                        },
                        icon: const Icon(Icons.folder_open),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Keep running when window closes'),
                    subtitle: trayReady
                        ? null
                        : const Text('Tray is unavailable in this session'),
                    value: background,
                    onChanged: trayReady
                        ? (v) => setState(() => background = v)
                        : null,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Start on login'),
                    value: autostart,
                    onChanged: (v) => setState(() => autostart = v),
                  ),
                  const Divider(),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () async {
                            try {
                              await registerLinks();
                              notify('Share link registration requested');
                            } catch (e) {
                              notify(e.toString());
                            }
                          },
                    child: const Text('Register x13file:// share links'),
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                ],
              ),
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
                      setState(() {
                        busy = true;
                        error = null;
                      });
                      bool changed = false;
                      try {
                        if (autostart != settings.autostart) {
                          final ok = autostart
                              ? await launchAtStartup.enable()
                              : await launchAtStartup.disable();
                          if (!ok)
                            throw StateError('Could not update start on login');
                          changed = true;
                        }
                        await c.post('settings', {
                          ...settings.toJson(),
                          'replicationTarget': target,
                          'storageMax': storage.text.trim(),
                          'downloadDir': dir.text.trim(),
                          'keepRunningOnClose': background,
                          'startOnLogin': autostart,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        notify('Settings saved');
                      } catch (e) {
                        if (changed) {
                          try {
                            if (settings.autostart) {
                              await launchAtStartup.enable();
                            } else {
                              await launchAtStartup.disable();
                            }
                          } catch (_) {}
                        }
                        if (ctx.mounted)
                          setState(() {
                            busy = false;
                            error = e.toString();
                          });
                      }
                    },
              child: const Text('Save settings'),
            ),
          ],
        ),
      ),
    );
  } finally {
    storage.dispose();
    dir.dispose();
  }
}
