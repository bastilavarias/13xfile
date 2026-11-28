typedef Json = Map<String, dynamic>;
Json object(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<Json> objects(Object? value) =>
    value is List ? value.map(object).toList() : [];
String str(Json json, String key, [String fallback = '']) =>
    json[key]?.toString() ?? fallback;
int integer(Json json, String key, [int fallback = 0]) =>
    (json[key] as num?)?.toInt() ?? fallback;
bool flag(Json json, String key, [bool fallback = false]) =>
    json[key] as bool? ?? fallback;

class VaultFile {
  VaultFile(this.json);
  final Json json;
  String get id => str(json, 'id');
  String get name => str(json, 'name');
  String get cid => str(json, 'cid');
  String get addedAt => str(json, 'addedAt');
  int get size => integer(json, 'size');
  int get replicas => integer(json, 'replicaCount');
  bool get encrypted => str(json, 'visibility') == 'private';
  bool get local => flag(json, 'local');
  List<Json> get receipts => objects(json['replicas']);
}

class Transfer {
  Transfer(this.json);
  final Json json;
  String get id => str(json, 'id');
  String get name => str(json, 'name');
  String get status => str(json, 'status');
  String get stage => str(json, 'stage');
  String get error => str(json, 'error');
  double get progress => (integer(json, 'progress').clamp(0, 100)) / 100;
  bool get active => status == 'queued' || status == 'running';
}

class Settings {
  Settings(this.json);
  final Json json;
  int get target => integer(json, 'replicationTarget', 3);
  String get storage => str(json, 'storageMax', '20GB');
  String get downloadDir => str(json, 'downloadDir');
  bool get background => flag(json, 'keepRunningOnClose', true);
  bool get autostart => flag(json, 'startOnLogin');
  Json toJson() => Map.of(json);
}

class AppState {
  AppState(this.json);
  final Json json;
  bool get online => flag(json, 'nodeOnline');
  bool get needsVault => flag(json, 'needsVault');
  bool get paused => flag(json, 'paused');
  int get peers => integer(json, 'connectedPeers');
  String get peerId => str(json, 'peerId');
  String get fatal => str(json, 'fatal');
  Json get vault => object(json['vault']);
  bool get hasVault => json['vault'] is Map;
  List<VaultFile> get files =>
      objects(vault['files']).map(VaultFile.new).toList();
  List<Transfer> get transfers =>
      objects(json['transfers']).map(Transfer.new).toList();
  Settings get settings => Settings(object(json['settings']));
}
