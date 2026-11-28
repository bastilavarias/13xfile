import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

bool isShareLink(String value) =>
    value.startsWith('x13file://share/') ||
    value.startsWith('13xfile://share/');
String desktopHome() {
  final override = Platform.environment['THIRTEENXFILE_DESKTOP_HOME'];
  if (override != null && override.isNotEmpty) return override;
  final home =
      Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  if (home == null) throw StateError('Home directory unavailable');
  return p.join(home, '.13xfile-desktop');
}

class InstanceGate {
  InstanceGate(this.lock, this.server, this.info, this.secret);
  final RandomAccessFile lock;
  final ServerSocket server;
  final File info;
  final String secret;
  final pending = <String>[];
  void Function(String)? onMessage;
  bool closed = false;

  static Future<InstanceGate?> acquire(String link) async {
    final dir = Directory(desktopHome());
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      if (!Platform.isWindows) {
        final result = await Process.run('chmod', ['700', dir.path]);
        if (result.exitCode != 0)
          throw StateError('Could not secure desktop directory');
      }
    }
    final lock = await File(
      p.join(dir.path, 'flutter-ui.lock'),
    ).open(mode: FileMode.append);
    final info = File(p.join(dir.path, 'flutter-ui-session.json'));
    try {
      await lock.lock(FileLock.exclusive, 0, 1);
    } on FileSystemException {
      await lock.close();
      for (var attempt = 0; attempt < 30; attempt++) {
        try {
          final data = jsonDecode(await info.readAsString()) as Map;
          final socket = await Socket.connect(
            InternetAddress.loopbackIPv4,
            data['port'] as int,
            timeout: const Duration(milliseconds: 500),
          );
          try {
            socket.writeln(
              jsonEncode({'secret': data['secret'], 'link': link}),
            );
            await socket.flush();
            final ack = await socket
                .cast<List<int>>()
                .transform(utf8.decoder)
                .transform(const LineSplitter())
                .first
                .timeout(const Duration(seconds: 2));
            if (ack == 'ok') return null;
          } finally {
            socket.destroy();
          }
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      throw StateError('Another 13xfile window is starting or not responding.');
    }
    ServerSocket? server;
    try {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final random = Random.secure();
      final secret = base64UrlEncode(
        List<int>.generate(32, (_) => random.nextInt(256)),
      );
      await info.writeAsString(
        jsonEncode({'port': server.port, 'secret': secret}),
        flush: true,
      );
      if (!Platform.isWindows) {
        final result = await Process.run('chmod', ['600', info.path]);
        if (result.exitCode != 0)
          throw StateError('Could not secure local instance session');
      }
      final gate = InstanceGate(lock, server, info, secret);
      if (isShareLink(link)) gate.pending.add(link);
      server.listen((socket) async {
        try {
          final input = await socket
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 3));
          if (input.length > 1048576) return;
          final data = jsonDecode(input) as Map;
          if (data['secret'] != secret) return;
          final value = data['link']?.toString() ?? '';
          if (value.isNotEmpty && !isShareLink(value)) return;
          if (gate.onMessage == null) {
            gate.pending.add(value);
          } else {
            gate.onMessage!(value);
          }
          socket.writeln('ok');
          await socket.flush();
        } catch (_) {
        } finally {
          socket.destroy();
        }
      });
      return gate;
    } catch (_) {
      await server?.close();
      await lock.close();
      rethrow;
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    await server.close();
    try {
      await info.delete();
    } catch (_) {}
    await lock.close();
  }
}

Future<Uint8List> brandBytes(String name) async =>
    base64Decode((await rootBundle.loadString('assets/$name.b64')).trim());
Future<void> setupTray() async {
  await trayManager.setIcon(
    Platform.isWindows ? 'assets/tray.ico' : 'assets/tray.png',
  );
  await trayManager.setContextMenu(
    Menu(
      items: [
        MenuItem(key: 'open', label: 'Open 13xfile'),
        MenuItem(key: 'pause', label: 'Pause / resume transfers'),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: 'Quit 13xfile'),
      ],
    ),
  );
}

Future<void> destroyTray() async {
  await trayManager.destroy();
}

Future<void> showDesktop() async {
  await windowManager.show();
  await windowManager.restore();
  await windowManager.focus();
}

Future<void> registerLinks() async {
  final exe = Platform.resolvedExecutable;
  Future<void> run(String program, List<String> args) async {
    final result = await Process.run(program, args);
    if (result.exitCode != 0)
      throw StateError('Could not register share links ($program)');
  }

  if (Platform.isWindows) {
    const root = r'HKCU\Software\Classes\x13file';
    await run('reg', ['add', root, '/ve', '/d', 'URL:13xfile', '/f']);
    await run('reg', ['add', root, '/v', 'URL Protocol', '/d', '', '/f']);
    await run('reg', [
      'add',
      '$root\\shell\\open\\command',
      '/ve',
      '/d',
      '"$exe" "%1"',
      '/f',
    ]);
  } else if (Platform.isLinux) {
    final home = Platform.environment['HOME']!;
    final data =
        Platform.environment['XDG_DATA_HOME'] ??
        p.join(home, '.local', 'share');
    final dir = Directory(p.join(data, 'applications'));
    await dir.create(recursive: true);
    final escaped = exe
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll(r'$', r'\$')
        .replaceAll('`', r'\`')
        .replaceAll('%', '%%');
    await File(p.join(dir.path, 'thirteenxfile.desktop')).writeAsString(
      '[Desktop Entry]\nType=Application\nName=13xfile\nExec="$escaped" %u\nTerminal=false\nMimeType=x-scheme-handler/x13file;\nCategories=Network;\n',
    );
    await run('xdg-mime', [
      'default',
      'thirteenxfile.desktop',
      'x-scheme-handler/x13file',
    ]);
  } else if (Platform.isMacOS) {
    // The macOS runner declares the scheme in its Info.plist.
    final bundle = p.dirname(p.dirname(p.dirname(exe)));
    await run(
      '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister',
      ['-f', bundle],
    );
  }
}
