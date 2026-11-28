import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'models.dart';

class EngineClient {
  Process? _process;
  HttpClient? _http;
  Uri? _base;
  String? _token;
  bool _stopping = false;
  Future<void>? _starting;
  void Function()? onExit;
  bool get ready => _base != null;

  static String executable() {
    final override = Platform.environment['THIRTEENXFILE_ENGINE'];
    if (override != null && override.isNotEmpty) return override;
    final dir = p.dirname(Platform.resolvedExecutable);
    final name = Platform.isWindows ? '13xfile-engine.exe' : '13xfile-engine';
    return p.join(dir, name);
  }

  Future<void> start() =>
      _starting ??= _launch().whenComplete(() => _starting = null);

  Future<void> _launch() async {
    if (ready) return;
    _stopping = false;
    final binary = executable();
    if (!File(binary).existsSync())
      throw StateError(
        'Bundled Go engine not found. Use the development launcher or packaged app.',
      );
    final proc = await Process.start(binary, [], mode: ProcessStartMode.normal);
    _process = proc;
    final handshake = Completer<Json>();
    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (line.startsWith('13XFILE_READY ') && !handshake.isCompleted) {
              try {
                handshake.complete(object(jsonDecode(line.substring(14))));
              } catch (_) {
                handshake.completeError(StateError('Invalid engine handshake'));
              }
            }
          },
          onError: (_) {
            if (!handshake.isCompleted)
              handshake.completeError(StateError('Engine handshake failed'));
          },
        );
    proc.stderr.drain<void>();
    unawaited(
      proc.exitCode.then((code) {
        if (!handshake.isCompleted)
          handshake.completeError(
            StateError(
              'Engine exited ($code). Close any old 13xfile client and retry.',
            ),
          );
        if (_process == proc) {
          _process = null;
          _base = null;
          _token = null;
          _http?.close(force: true);
          _http = null;
          if (!_stopping) onExit?.call();
        }
      }),
    );
    try {
      final info = await handshake.future.timeout(const Duration(minutes: 5));
      final port = integer(info, 'port');
      final token = str(info, 'token');
      if (port < 1 ||
          port > 65535 ||
          token.length != 64 ||
          integer(info, 'version') != 1) {
        throw StateError('Unsupported engine handshake');
      }
      if (_process != proc || _stopping)
        throw StateError('Engine exited during startup');
      _base = Uri.parse('http://127.0.0.1:$port/api/');
      _token = token;
      _http = HttpClient()..findProxy = (_) => 'DIRECT';
      await request('health');
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  Future<Object?> request(
    String endpoint, {
    String method = 'GET',
    Json? body,
  }) async {
    final base = _base;
    final http = _http;
    final token = _token;
    if (base == null || http == null || token == null)
      throw StateError('Engine not ready');
    final req = await http
        .openUrl(method, base.resolve(endpoint))
        .timeout(const Duration(seconds: 10));
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final response = await req.close();
    final raw = await utf8.decoder.bind(response).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        raw.trim().isEmpty ? 'Engine HTTP ${response.statusCode}' : raw.trim(),
      );
    }
    return raw.isEmpty ? null : jsonDecode(raw);
  }

  Future<void> stop() async {
    _stopping = true;
    _base = null;
    _token = null;
    _http?.close(force: true);
    _http = null;
    final proc = _process;
    if (proc == null) return;
    try {
      await proc.stdin.close();
    } catch (_) {}
    try {
      await proc.exitCode.timeout(const Duration(seconds: 30));
    } on TimeoutException {
      proc.kill();
      await proc.exitCode;
    }
    if (_process == proc) _process = null;
  }
}
