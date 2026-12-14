import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:momentnest_mobile/models.dart';
import 'backup_test.dart' as fixtures;

const mebibyte = 1024 * 1024;

class BatchCheckController extends fixtures.CheckController {
  BatchCheckController(super.respond, int count) {
    photos = [
      for (var index = 0; index < count; index++) fixtures.photo('p$index', 2),
    ];
    currentLibraryAvailable = true;
    monthProgress.reset(count);
  }

  final hashes = <String, String>{}, sizes = <String, int>{};
  Future<void> Function(AssetEntity)? beforeIdentity;
  final observed = <String, Json>{};
  Map<String, Json> get saved =>
      (store as fixtures.MemoryStore).saved['computer:first'] ?? {};

  @override
  Future<Json> inspectPhoto(AssetEntity asset, {bool useCache = false}) async {
    final identity = await super.inspectPhoto(asset, useCache: useCache);
    await beforeIdentity?.call(asset);
    return {
      ...identity,
      'hash': hashes[asset.id] ?? identity['hash'],
      'size': sizes[asset.id] ?? identity['size'],
    };
  }

  Future<void> check({List<List<AssetEntity>>? pages}) => checkGallery(
    Stream.fromIterable(pages ?? [photos]),
    photos.length,
    (asset, data) => observed[asset.id] = data,
  );
}

void main() {
  test('首张立即求证并展示，后续按不超过20张的小批次核对', () async {
    final entered = Completer<Json>(), first = Completer<Json>();
    final requests = <Json>[];
    final model = BatchCheckController((request) async {
      requests.add(request);
      if (requests.length == 1) {
        entered.complete(request);
        return first.future;
      }
      return fixtures.result(request);
    }, 45);
    addTearDown(model.dispose);
    model.beforeIdentity = (asset) async {
      if (asset.id == 'p1') expect(model.observed.keys, ['p0']);
    };
    final job = model.check();
    final firstRequest = await entered.future;
    expect(model.inspected, ['p0']);
    expect(firstRequest['assets'], hasLength(1));
    first.complete(fixtures.result(firstRequest));
    await job;
    expect(requests.map((item) => (item['assets'] as List).length), [
      1,
      20,
      20,
      4,
    ]);
    expect(model.observed, hasLength(45));
    expect(model.monthProgress.pending, 45);
    expect(model.tasks, isEmpty);
  });

  test('累计声明大小不超过32MiB，超大文件独立求证', () async {
    final requests = <Json>[];
    final model = BatchCheckController((request) async {
      requests.add(request);
      return fixtures.result(request);
    }, 7);
    addTearDown(model.dispose);
    model.sizes.addAll({
      'p0': 1,
      'p1': 20 * mebibyte,
      'p2': 20 * mebibyte,
      'p3': 60 * mebibyte,
      'p4': 10 * mebibyte,
      'p5': 22 * mebibyte,
      'p6': 1,
    });
    await model.check();
    expect(requests.map((item) => (item['assets'] as List).length), [
      1,
      1,
      1,
      1,
      2,
      1,
    ]);
    for (final request in requests) {
      final assets = request['assets'] as List;
      final bytes = assets.fold<int>(
        0,
        (sum, item) => sum + (item['size'] as int),
      );
      expect(bytes <= 32 * mebibyte || assets.length == 1, isTrue);
    }
    expect(model.saved, hasLength(7));
  });

  test('页尾提交剩余项目，不跨分页积攒身份', () async {
    final requests = <int>[];
    final model = BatchCheckController((request) async {
      requests.add((request['assets'] as List).length);
      return fixtures.result(request);
    }, 6);
    addTearDown(model.dispose);
    await model.check(
      pages: [model.photos.take(3).toList(), model.photos.skip(3).toList()],
    );
    expect(requests, [1, 2, 3]);
    expect(model.saved, hasLength(6));
  });

  test('同批重复内容只核验一次，回执分别记录到每个媒体ID', () async {
    final requests = <Json>[];
    final model = BatchCheckController((request) async {
      requests.add(request);
      return {
        'roots': [],
        'results': [
          for (final identity in request['assets'] as List)
            {
              ...identity as Json,
              'complete': true,
              'matches': [],
              'receipt': {
                'id': 'saved',
                'receiverId': 'computer',
                'libraryId': 'first',
                ...identity,
              },
            },
        ],
      };
    }, 4);
    addTearDown(model.dispose);
    model.hashes.addAll({
      'p1': 'same-content',
      'p2': 'same-content',
      'p3': 'same-content',
    });
    await model.check();
    expect(requests.map((item) => (item['assets'] as List).length), [1, 1]);
    expect(model.saved.keys, ['p0', 'p1', 'p2', 'p3']);
    expect(
      model.saved.values.map((item) => item['status']),
      everyElement('uploaded'),
    );
    expect(model.observed.keys, ['p0', 'p1', 'p2', 'p3']);
  });

  test('相同hash但不同大小作为不同内容身份求证', () async {
    final requests = <Json>[];
    final model = BatchCheckController((request) async {
      requests.add(request);
      return fixtures.result(request);
    }, 3);
    addTearDown(model.dispose);
    model.hashes.addAll({'p1': 'same-hash', 'p2': 'same-hash'});
    model.sizes['p2'] = 13;
    await model.check();
    expect((requests.last['assets'] as List).map((item) => item['size']), [
      12,
      13,
    ]);
    expect(model.saved['p1']!['size'], 12);
    expect(model.saved['p2']!['size'], 13);
  });

  test('乱序响应按完整内容身份归回，不按返回位置误配状态', () async {
    final model = BatchCheckController((request) async {
      final results = [
        for (final identity in request['assets'] as List)
          {
            ...identity as Json,
            'complete': true,
            'matches': identity['hash'] == 'p3'
                ? [
                    {'path': 'history.jpg'},
                  ]
                : [],
            if (identity['hash'] == 'p1') 'receipt': {'id': 'saved'},
          },
      ];
      return {'roots': [], 'results': results.reversed.toList()};
    }, 4);
    addTearDown(model.dispose);
    await model.check();
    expect(model.saved['p1']!['status'], 'uploaded');
    expect(model.saved['p2']!['status'], 'pending');
    expect(model.saved['p3']!['status'], 'exists');
  });

  for (final invalid in [
    'missing',
    'duplicate',
    'identity',
    'matches',
    'roots',
  ]) {
    test('批量$invalid响应整批不落盘，保留此前已经确认的首项', () async {
      var requests = 0;
      final model = BatchCheckController((request) async {
        final response = fixtures.result(request);
        if (++requests == 1) return response;
        final results = response['results'] as List;
        switch (invalid) {
          case 'missing':
            results.removeLast();
          case 'duplicate':
            results[1] = results[0];
          case 'identity':
            (results[1] as Map)['hash'] = 'other-file';
          case 'matches':
            (results[1] as Map)['matches'] = 'invalid';
          case 'roots':
            response['roots'] = [null];
        }
        return response;
      }, 3);
      addTearDown(model.dispose);
      await model.check();
      expect(model.saved.keys, ['p0']);
      expect(model.observed.keys, ['p0']);
      expect(model.monthProgress.pending, 1);
      expect(model.online, isFalse);
      expect(model.checkNotice, contains('核对已停止'));
    });
  }

  for (final field in ['receiverId', 'libraryId', 'hash', 'size']) {
    test('后项回执$field错误时整批不落盘，不污染其他项目', () async {
      var requests = 0;
      final model = BatchCheckController((request) async {
        final response = fixtures.result(request);
        if (++requests == 1) return response;
        final results = response['results'] as List;
        final identity = results[1] as Json;
        identity['receipt'] = {
          'receiverId': 'computer',
          'libraryId': 'first',
          'hash': identity['hash'],
          'size': identity['size'],
          field: field == 'size' ? 999 : 'wrong',
        };
        return response;
      }, 3);
      addTearDown(model.dispose);
      await model.check();
      expect(model.saved.keys, ['p0']);
      expect(model.observed.keys, ['p0']);
      expect(model.monthProgress.pending, 1);
      expect(model.checkNotice, contains('回执'));
    });
  }

  test('切库后丢弃旧批次迟到响应，旧库只保留此前有效记录', () async {
    final entered = Completer<Json>(), response = Completer<Json>();
    var requests = 0;
    final model = BatchCheckController((request) async {
      if (++requests == 1) return fixtures.result(request);
      entered.complete(request);
      return response.future;
    }, 6);
    addTearDown(model.dispose);
    final job = model.check();
    final request = await entered.future;
    model.applyReceiverSnapshot({
      'currentLibraryId': 'second',
      'currentLibraryAvailable': true,
      'libraries': [
        {'id': 'first'},
        {'id': 'second'},
      ],
    });
    response.complete(fixtures.result(request));
    await job;
    expect(model.saved.keys, ['p0']);
    expect(
      (model.store as fixtures.MemoryStore).saved['computer:second'],
      isNull,
    );
    expect(model.observed.keys, ['p0']);
  });

  test('等待批量响应时暂停，丢弃该批并且不读取下一页', () async {
    final entered = Completer<Json>(), response = Completer<Json>();
    var requests = 0, pagesRead = 0;
    final model = BatchCheckController((request) async {
      if (++requests == 1) return fixtures.result(request);
      entered.complete(request);
      return response.future;
    }, 30);
    addTearDown(model.dispose);
    Stream<List<AssetEntity>> pages() async* {
      pagesRead++;
      yield model.photos.take(21).toList();
      pagesRead++;
      yield model.photos.skip(21).toList();
    }

    final job = model.checkGallery(
      pages(),
      model.photos.length,
      (asset, data) => model.observed[asset.id] = data,
    );
    final request = await entered.future;
    model.stopChecking(pause: true);
    response.complete(fixtures.result(request));
    await job;
    expect(pagesRead, 1);
    expect(requests, 2);
    expect(model.saved.keys, ['p0']);
    expect(model.observed.keys, ['p0']);
    expect(model.checkPaused, isTrue);
  });

  test('采集指纹期间暂停，尚未提交的小批次不发送到电脑', () async {
    final entered = Completer<void>(), release = Completer<void>();
    var requests = 0;
    final model = BatchCheckController((request) async {
      requests++;
      return fixtures.result(request);
    }, 5);
    addTearDown(model.dispose);
    model.beforeIdentity = (asset) async {
      if (asset.id == 'p2') {
        entered.complete();
        await release.future;
      }
    };
    final job = model.check();
    await entered.future;
    model.stopChecking(pause: true);
    release.complete();
    await job;
    expect(requests, 1);
    expect(model.saved.keys, ['p0']);
    expect(model.inspected, ['p0', 'p1', 'p2']);
  });

  test('不可读取项目保留同版本旧回执为历史证据，其余可读项目继续', () async {
    final requests = <Json>[];
    final model = BatchCheckController((request) async {
      requests.add(request);
      return fixtures.result(request);
    }, 4);
    addTearDown(model.dispose);
    final unreadable = model.photos[1];
    await model.store.observe(
      unreadable.id,
      'computer',
      'first',
      model.version(unreadable),
      {
        'status': 'uploaded',
        'receipt': {'id': 'old'},
      },
    );
    model.unreadable.add(unreadable.id);
    await model.check();
    expect(requests.map((item) => (item['assets'] as List).length), [1, 2]);
    expect(model.saved['p1']!['status'], 'unknown');
    expect(model.saved['p1']!['receipt'], isNull);
    expect(model.saved['p1']!['previousReceipt'], {'id': 'old'});
    expect(model.saved['p2']!['status'], 'pending');
    expect(model.saved['p3']!['status'], 'pending');
    expect(model.checkErrors.keys, ['p1']);
    expect(model.online, isTrue);
  });

  test('核对范围不完整的批次仍为待核对，不自动排队上传', () async {
    final model = BatchCheckController(
      (request) async => fixtures.result(request, complete: false),
      25,
    );
    addTearDown(model.dispose);
    await model.check();
    expect(
      model.saved.values.map((item) => item['status']),
      everyElement('unknown'),
    );
    expect(model.monthProgress.pending, 0);
    expect(model.tasks, isEmpty);
    expect(model.checkNotice, contains('尚未完整'));
  });

  test('断网批次不保存未确认结果，再次显式核对仍向电脑重新求证', () async {
    var requests = 0;
    var fail = true;
    final model = BatchCheckController((request) async {
      if (++requests > 1 && fail) throw const SocketException('disconnected');
      return fixtures.result(request);
    }, 5);
    addTearDown(model.dispose);
    await model.check();
    expect(model.saved.keys, ['p0']);
    expect(model.online, isFalse);
    model.online = true;
    fail = false;
    await model.check();
    expect(requests, 4);
    expect(model.saved, hasLength(5));
    await model.check();
    expect(requests, 6);
    expect(model.inspected.where((id) => id == 'p0'), hasLength(3));
  });
}
