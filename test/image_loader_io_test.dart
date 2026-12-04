import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_svg_image/src/image_loader_io.dart';
import 'package:file/file.dart' as fs;
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('images that share a stale SVG retry with one download', () async {
    final service = _GatedFileService();
    final errors = <Object>[];
    final loaded = <Uint8List>[];

    await runZonedGuarded(() async {
      final cacheManager = _StaleFileCacheManager(
        Config(
          'stale-svg-test',
          fileService: service,
          repo: NonStoringObjectProvider(),
          fileSystem: _MemoryCacheFileSystem(),
        ),
      );

      // Takes the only download slot, so the retries below wait in the queue.
      unawaited(cacheManager.downloadFile('https://example.com/busy'));
      await Future<void>.delayed(Duration.zero);

      for (var i = 0; i < 2; i++) {
        unawaited(
          PlatformImageLoader.load(_url, _url, cacheManager, null)
              .then(loaded.add),
        );
      }
      await Future<void>.delayed(Duration.zero);

      service.releaseBusyDownload();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }, (error, _) => errors.add(error));

    expect(errors, isEmpty);
    expect(loaded, hasLength(2));
    expect(service.requestedUrls.where((url) => url == _url), hasLength(1));
  });
}

const _url = 'https://example.com/image.svg';

/// Hands out the cached file of [_url] after the OS deleted it.
class _StaleFileCacheManager extends CacheManager {
  _StaleFileCacheManager(super.config);

  @override
  Future<FileInfo?> getFileFromMemory(String key) async => FileInfo(
        _MissingFile('/cache/$key'),
        FileSource.Cache,
        DateTime(3000),
        key,
      );
}

/// One download slot, like a full shared cache manager.
class _GatedFileService extends FileService {
  _GatedFileService() {
    concurrentFetches = 1;
  }

  final _busy = Completer<void>();
  final requestedUrls = <String>[];

  void releaseBusyDownload() => _busy.complete();

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    requestedUrls.add(url);
    if (url.endsWith('/busy')) await _busy.future;
    return _SvgResponse();
  }
}

class _SvgResponse implements FileServiceResponse {
  @override
  Stream<List<int>> get content => Stream.value('<svg/>'.codeUnits);

  @override
  int? get contentLength => 6;

  @override
  int get statusCode => 200;

  @override
  DateTime get validTill => DateTime.now().add(const Duration(days: 7));

  @override
  String? get eTag => null;

  @override
  String get fileExtension => 'svg';
}

class _MemoryCacheFileSystem implements FileSystem {
  final _fileSystem = MemoryFileSystem();

  @override
  Future<fs.File> createFile(String name) async {
    final file = _fileSystem.file('/cache/$name');
    await file.parent.create(recursive: true);
    return file;
  }
}

class _MissingFile implements fs.File {
  _MissingFile(this.path);

  @override
  final String path;

  @override
  Future<Uint8List> readAsBytes() =>
      throw fs.FileSystemException('No such file or directory', path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
