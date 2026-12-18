import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flupix/core/update_service.dart';
import 'package:http/http.dart' as http;

/// 返回可控数据流的假客户端，用于测试下载取消。
class _StreamingClient extends http.BaseClient {
  _StreamingClient(this.stream);

  final Stream<List<int>> stream;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(stream, 200);
  }
}

void main() {
  group('normalizeVersion', () {
    test('去掉 v / V 前缀与空白', () {
      expect(normalizeVersion(' v1.2.3 '), '1.2.3');
      expect(normalizeVersion('V2.0.0'), '2.0.0');
      expect(normalizeVersion('1.0.0'), '1.0.0');
    });
  });

  group('compareVersions', () {
    test('按数字逐段比较', () {
      expect(compareVersions('1.2.3', '1.2.2'), 1);
      expect(compareVersions('1.2.0', '1.10.0'), -1);
      expect(compareVersions('1.0.0', '1.0.0'), 0);
      expect(compareVersions('v2.0.0', '1.99.99'), 1);
    });

    test('段数不同时缺失部分按 0 处理', () {
      expect(compareVersions('1.2', '1.2.0'), 0);
      expect(compareVersions('1.2.1', '1.2'), 1);
    });

    test('忽略预发布后缀与构建号', () {
      expect(compareVersions('1.2.3-beta.1', '1.2.3'), 0);
      expect(compareVersions('1.2.3+5', '1.2.3+1'), 0);
      expect(compareVersions('1.2.4-beta', '1.2.3'), 1);
    });
  });

  group('GitHub 资产选择', () {
    Map<String, dynamic> asset(String name) => <String, dynamic>{
      'name': name,
      'browser_download_url': 'https://example.com/$name',
    };

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('Windows 安装包缺少校验文件时不下发下载地址', () {
      final service = UpdateService(
        client: _StreamingClient(const Stream.empty()),
      );
      addTearDown(service.close);

      final picked = service.pickAssets(<Map<String, dynamic>>[
        asset('Flupix-1.2.3-windows-x64-setup.exe'),
      ]);

      expect(picked.downloadUrl, isNull);
      expect(picked.sha256Url, isNull);
    });

    test('Windows 安装包与校验文件都存在时一并返回', () {
      final service = UpdateService(
        client: _StreamingClient(const Stream.empty()),
      );
      addTearDown(service.close);

      final picked = service.pickAssets(<Map<String, dynamic>>[
        asset('Flupix-1.2.3-windows-x64-setup.exe'),
        asset('Flupix-1.2.3-windows-x64-setup.exe.sha256'),
      ]);

      expect(picked.downloadUrl?.path, '/Flupix-1.2.3-windows-x64-setup.exe');
      expect(
        picked.sha256Url?.path,
        '/Flupix-1.2.3-windows-x64-setup.exe.sha256',
      );
    });
  });

  group('downloadFile 取消', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('flupix_update_test');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('已取消的令牌直接抛出 DownloadCancelledException', () async {
      final service = UpdateService(
        client: _StreamingClient(const Stream.empty()),
      );
      addTearDown(service.close);
      final token = DownloadCancelToken()..cancel();

      await expectLater(
        service.downloadFile(
          Uri.parse('https://example.com/app.apk'),
          File('${tempDir.path}/app.apk'),
          cancelToken: token,
        ),
        throwsA(isA<DownloadCancelledException>()),
      );
    });

    test('下载过程中取消会中断并抛出异常', () async {
      final controller = StreamController<List<int>>();
      final service = UpdateService(
        client: _StreamingClient(controller.stream),
      );
      addTearDown(() async {
        service.close();
        await controller.close();
      });
      final token = DownloadCancelToken();
      final target = File('${tempDir.path}/app.apk');
      final progress = <int>[];

      final future = service.downloadFile(
        Uri.parse('https://example.com/app.apk'),
        target,
        cancelToken: token,
        onProgress: (received, _) => progress.add(received),
      );
      controller.add(List<int>.filled(1024, 1));
      // 等待下载真正开始接收数据后再取消，确保覆盖「下载中取消」的场景。
      for (var i = 0; i < 200 && progress.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      token.cancel();

      await expectLater(future, throwsA(isA<DownloadCancelledException>()));
      expect(progress, contains(1024));
      expect(await target.exists(), isTrue);
    });
  });
}
