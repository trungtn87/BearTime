import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'lesson_zip_validator.dart';

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => 'Đã hủy tải xuống.';
}

class DownloadCancelToken {
  bool _cancelled = false;
  final _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List<void Function()>.from(_listeners)) {
      listener();
    }
    _listeners.clear();
  }

  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }
}

abstract interface class LessonHttpResponse {
  int get statusCode;
  String? header(String name);
  Stream<List<int>> get bodyStream;
}

abstract interface class LessonHttpClient {
  Future<LessonHttpResponse> get(Uri uri);
  void close();
}

class _DartIoHttpResponse implements LessonHttpResponse {
  _DartIoHttpResponse(this._response);

  final HttpClientResponse _response;

  @override
  int get statusCode => _response.statusCode;

  @override
  String? header(String name) => _response.headers.value(name);

  @override
  Stream<List<int>> get bodyStream => _response;
}

class DartIoLessonHttpClient implements LessonHttpClient {
  DartIoLessonHttpClient({
    Duration connectionTimeout = const Duration(seconds: 30),
  }) : _client = HttpClient()..connectionTimeout = connectionTimeout;

  final HttpClient _client;

  @override
  Future<LessonHttpResponse> get(Uri uri) async {
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close();
    return _DartIoHttpResponse(response);
  }

  @override
  void close() {
    _client.close(force: true);
  }
}

/// Tải file `.zip` từ liên kết HTTPS ra file tạm có giới hạn dung lượng, hủy và hết giờ chờ.
class LessonZipDownloader {
  LessonZipDownloader({
    this.client,
    this.maxBytes = LessonZipValidator.maxZipBytes,
    this.idleTimeout = const Duration(seconds: 30),
    this.maxRedirects = 5,
  });

  final LessonHttpClient? client;
  final int maxBytes;
  final Duration idleTimeout;
  final int maxRedirects;

  static Uri parseAndValidateHttpsUri(String rawUrl) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const LessonImportException('Liên kết không hợp lệ.');
    }
    if (uri.scheme.toLowerCase() != 'https') {
      throw const LessonImportException('Chỉ hỗ trợ liên kết https://.');
    }
    return uri;
  }

  Future<File> downloadToTempFile({
    required String url,
    required Directory tempDir,
    DownloadCancelToken? cancelToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    var currentUri = parseAndValidateHttpsUri(url);
    final ownsClient = client == null;
    final activeClient =
        client ?? DartIoLessonHttpClient(connectionTimeout: idleTimeout);

    if (cancelToken != null) {
      cancelToken.addListener(() {
        if (ownsClient) {
          activeClient.close();
        }
      });
    }

    await tempDir.create(recursive: true);
    final tempFile = File(
      p.join(
        tempDir.path,
        'beartime_url_${DateTime.now().microsecondsSinceEpoch}.zip',
      ),
    );

    try {
      late LessonHttpResponse response;
      var redirects = 0;

      while (true) {
        if (cancelToken?.isCancelled == true) {
          throw const DownloadCancelledException();
        }
        try {
          response = await activeClient.get(currentUri).timeout(idleTimeout);
        } on TimeoutException {
          throw const LessonImportException(
            'Hết giờ chờ (30 giây không nhận được dữ liệu).',
          );
        } on DownloadCancelledException {
          rethrow;
        } catch (_) {
          if (cancelToken?.isCancelled == true) {
            throw const DownloadCancelledException();
          }
          throw const LessonImportException(
            'Không thể kết nối để tải gói bài học.',
          );
        }

        if (response.statusCode == 301 ||
            response.statusCode == 302 ||
            response.statusCode == 303 ||
            response.statusCode == 307 ||
            response.statusCode == 308) {
          redirects += 1;
          if (redirects > maxRedirects) {
            throw const LessonImportException(
              'Liên kết chuyển hướng quá nhiều lần.',
            );
          }
          final location = response.header('location');
          if (location == null || location.trim().isEmpty) {
            throw const LessonImportException(
              'Liên kết chuyển hướng không hợp lệ.',
            );
          }
          final nextUri = currentUri.resolve(location.trim());
          if (nextUri.scheme.toLowerCase() != 'https' || nextUri.host.isEmpty) {
            throw const LessonImportException(
              'Liên kết chuyển hướng sang giao thức không an toàn (chỉ cho phép https://).',
            );
          }
          currentUri = nextUri;
          continue;
        }
        break;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw LessonImportException(
          'Máy chủ trả về lỗi HTTP ${response.statusCode}.',
        );
      }

      final contentLength = int.tryParse(
        response.header('content-length') ?? '',
      );
      if (contentLength != null && contentLength > maxBytes) {
        throw const LessonImportException(
          'File tải về vượt quá giới hạn 100 MB.',
        );
      }

      final sink = tempFile.openWrite();
      var receivedBytes = 0;
      final headerBytes = <int>[];
      var checkedMagic = false;

      final iterator = StreamIterator<List<int>>(response.bodyStream);
      try {
        while (true) {
          if (cancelToken?.isCancelled == true) {
            throw const DownloadCancelledException();
          }

          final hasNext = await _moveNextWithTimeoutAndCancel(
            iterator,
            idleTimeout,
            cancelToken,
          );
          if (!hasNext) break;

          final chunk = iterator.current;
          if (chunk.isEmpty) continue;

          receivedBytes += chunk.length;
          if (receivedBytes > maxBytes) {
            throw const LessonImportException(
              'File tải về vượt quá giới hạn 100 MB.',
            );
          }

          if (!checkedMagic) {
            headerBytes.addAll(chunk);
            if (headerBytes.length >= 4) {
              checkedMagic = true;
              if (!LessonZipValidator.isZipMagicHeader(headerBytes)) {
                throw const LessonImportException(
                  'Liên kết này không tải thẳng ra file zip',
                );
              }
            }
          }

          sink.add(chunk);
          onProgress?.call(receivedBytes, contentLength);
        }

        await sink.flush();
      } finally {
        await sink.close();
        await iterator.cancel();
      }

      if (!checkedMagic || !LessonZipValidator.isZipMagicHeader(headerBytes)) {
        throw const LessonImportException(
          'Liên kết này không tải thẳng ra file zip',
        );
      }

      return tempFile;
    } catch (_) {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (ownsClient) {
        activeClient.close();
      }
    }
  }

  Future<bool> _moveNextWithTimeoutAndCancel(
    StreamIterator<List<int>> iterator,
    Duration timeout,
    DownloadCancelToken? cancelToken,
  ) async {
    final completer = Completer<bool>();
    Timer? timer;

    timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          const LessonImportException(
            'Hết giờ chờ (30 giây không nhận được dữ liệu).',
          ),
        );
      }
    });

    cancelToken?.addListener(() {
      if (!completer.isCompleted) {
        completer.completeError(const DownloadCancelledException());
      }
    });

    iterator.moveNext().then(
      (value) {
        if (!completer.isCompleted) {
          completer.complete(value);
        }
      },
      onError: (Object err, StackTrace st) {
        if (!completer.isCompleted) {
          if (cancelToken?.isCancelled == true) {
            completer.completeError(const DownloadCancelledException());
          } else {
            completer.completeError(
              const LessonImportException(
                'Lỗi mạng trong lúc tải gói bài học.',
              ),
            );
          }
        }
      },
    );

    try {
      return await completer.future;
    } finally {
      timer.cancel();
    }
  }
}
