import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'engine.dart';
import 'models.dart';

final controllerProvider = ChangeNotifierProvider<DesktopController>(
  (ref) => DesktopController(),
);

class DesktopController extends ChangeNotifier {
  final engine = EngineClient();
  AppState? state;
  String? error;
  bool starting = false;
  bool _refreshing = false;
  bool _disposed = false;
  bool _stopped = false;
  Timer? _timer;
  Timer? _restart;

  Future<void> start() async {
    if (starting || engine.ready || _disposed) return;
    starting = true;
    _stopped = false;
    error = null;
    notifyListeners();
    engine.onExit = () {
      if (_disposed || _stopped) return;
      error = 'Engine stopped. Reconnecting…';
      notifyListeners();
      _restart?.cancel();
      _restart = Timer(const Duration(seconds: 3), start);
    };
    try {
      await engine.start();
      await refresh();
      _timer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(refresh()),
      );
    } catch (e) {
      error = e.toString();
    } finally {
      starting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> refresh() async {
    if (_refreshing || !engine.ready || _disposed || _stopped) return;
    _refreshing = true;
    try {
      final response = await engine
          .request('state')
          .timeout(const Duration(seconds: 15));
      state = AppState(object(response));
      error = null;
    } catch (e) {
      error = e.toString();
    } finally {
      _refreshing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<Json> post(String path, [Json? body]) async {
    final value = object(
      await engine.request(path, method: 'POST', body: body),
    );
    await refresh();
    return value;
  }

  Future<Json> get(String path) async => object(await engine.request(path));
  Future<void> shutdown() async {
    _stopped = true;
    _restart?.cancel();
    _timer?.cancel();
    _timer = null;
    await engine.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(shutdown());
    super.dispose();
  }
}
