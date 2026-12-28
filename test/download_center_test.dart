import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flupix/core/download_center.dart';

void main() {
  Future<DownloadCenter> centerWith(Directory root) async {
    final center = DownloadCenter.create(rootProvider: () async => root);
    await center.load();
    return center;
  }

  // Windows 下异步持久化写入可能与清理竞争，带重试地删除临时目录。
  Future<void> cleanupTemp(Directory dir) async {
    for (var i = 0; i < 20; i++) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  }

  test('add 创建排队任务并出现在列表中', () async {
    final root = Directory.systemTemp.createTempSync('flupix_dl');
    addTearDown(() => cleanupTemp(root));
    final center = await centerWith(root);

    final task = center.add(toolId: 'bili', title: '视频.mp4');
    expect(task.status, DownloadTaskStatus.queued);
    expect(center.tasks.length, 1);
    expect(center.find(task.id), isNotNull);
    expect(task.tool, DownloadTool.bili);
  });

  test('update / complete 更新进度与最终位置', () async {
    final root = Directory.systemTemp.createTempSync('flupix_dl');
    addTearDown(() => cleanupTemp(root));
    final center = await centerWith(root);

    final task = center.add(toolId: 'bili', title: '视频.mp4');
    center.update(task.id, progress: 0.5, receivedBytes: 100, totalBytes: 200);
    expect(task.progress, 0.5);
    expect(task.receivedBytes, 100);

    center.complete(task.id, location: '/tmp/video.mp4');
    expect(task.status, DownloadTaskStatus.completed);
    expect(task.progress, 1);
    expect(task.location, '/tmp/video.mp4');
  });

  test('fail 记录错误状态', () async {
    final root = Directory.systemTemp.createTempSync('flupix_dl');
    addTearDown(() => cleanupTemp(root));
    final center = await centerWith(root);

    final task = center.add(toolId: 'xdl', title: 'img.jpg');
    center.fail(task.id, '网络失败');
    expect(task.status, DownloadTaskStatus.failed);
    expect(task.error, '网络失败');
  });

  test('cancel 触发 onCancel 回调并标记取消', () async {
    final root = Directory.systemTemp.createTempSync('flupix_dl');
    addTearDown(() => cleanupTemp(root));
    final center = await centerWith(root);

    final task = center.add(toolId: 'bili', title: '视频.mp4');
    var cancelled = false;
    task.onCancel = () => cancelled = true;

    center.cancel(task.id);
    expect(cancelled, isTrue);
    expect(task.status, DownloadTaskStatus.cancelled);
  });

  test('remove 移除任务，clearCompleted 清理终态任务', () async {
    final root = Directory.systemTemp.createTempSync('flupix_dl');
    addTearDown(() => cleanupTemp(root));
    final center = await centerWith(root);

    final a = center.add(toolId: 'bili', title: 'a.mp4');
    final b = center.add(toolId: 'xdl', title: 'b.jpg');
    center.complete(a.id, location: '/tmp/a.mp4');
    center.fail(b.id, 'err');

    center.remove(a.id);
    expect(center.find(a.id), isNull);
    expect(center.find(b.id), isNotNull);

    center.clearCompleted();
    expect(center.find(b.id), isNull);
    expect(center.tasks, isEmpty);
  });

  test('持久化：新实例可恢复已完成任务', () async {
    final root = Directory.systemTemp.createTempSync('flupix_dl');
    addTearDown(() => cleanupTemp(root));

    final center = await centerWith(root);
    final task = center.add(toolId: 'bili', title: '视频.mp4');
    center.complete(task.id, location: '/tmp/video.mp4');
    // 等待持久化完成。
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final reloaded = await centerWith(root);
    expect(reloaded.tasks.length, 1);
    final restored = reloaded.tasks.first;
    expect(restored.status, DownloadTaskStatus.completed);
    expect(restored.location, '/tmp/video.mp4');
    expect(restored.title, '视频.mp4');
  });

  test('fromJson 将上次残留的进行中状态重置为已取消', () {
    final task = DownloadTask.fromJson({
      'id': 'bili_1',
      'tool': 'bili',
      'title': 'x.mp4',
      'status': 'downloading',
      'progress': 0.3,
    });
    expect(task, isNotNull);
    expect(task!.status, DownloadTaskStatus.cancelled);
  });

  test('downloadToolFromId 未知 id 回退为 other', () {
    expect(downloadToolFromId('bili'), DownloadTool.bili);
    expect(downloadToolFromId('unknown'), DownloadTool.other);
  });
}
