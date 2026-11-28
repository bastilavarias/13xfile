import 'package:flutter_test/flutter_test.dart';
import 'package:thirteenxfile/core/models.dart';
import 'package:thirteenxfile/core/desktop.dart';

void main() {
  test('legacy file and signed replication state remains compatible', () {
    final state = AppState({
      'nodeOnline': true,
      'connectedPeers': 2,
      'vault': {
        'files': [
          {
            'id': 'a',
            'name': 'test',
            'visibility': 'private',
            'replicaCount': 2,
            'size': 1024,
          },
          {'id': 'b', 'name': 'legacy'},
        ],
      },
      'settings': {'replicationTarget': 3},
      'transfers': [
        {'id': 't', 'status': 'running', 'progress': 50},
      ],
    });
    expect(state.hasVault, isTrue);
    expect(state.files.first.encrypted, isTrue);
    expect(state.files.first.replicas, 2);
    expect(state.files.last.encrypted, isFalse);
    expect(state.settings.target, 3);
    expect(state.transfers.single.progress, .5);
    expect(state.transfers.single.active, isTrue);
  });
  test('recognizes canonical and legacy share links only', () {
    expect(isShareLink('x13file://share/a'), isTrue);
    expect(isShareLink('13xfile://share/a'), isTrue);
    expect(isShareLink('https://example.org'), isFalse);
  });
}
