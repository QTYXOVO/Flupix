import 'dart:math' as math;

import 'package:flupix/core/squishy/squishy_mask.dart';
import 'package:flupix/core/squishy/squishy_mesh.dart';
import 'package:flupix/l10n/l10n.dart';
import 'package:flupix/tools/squishy_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

int _nearestVertex(SquishyMesh mesh, Offset point) {
  var best = 0;
  var bestDistance = double.infinity;
  for (var i = 0; i < mesh.vertexCount; i++) {
    final dx = mesh.rest[i * 2] - point.dx;
    final dy = mesh.rest[i * 2 + 1] - point.dy;
    final distance = dx * dx + dy * dy;
    if (distance < bestDistance) {
      bestDistance = distance;
      best = i;
    }
  }
  return best;
}

void main() {
  group('SquishyMesh', () {
    test('按住拖动时手边顶点被拉开，邻点随之位移', () {
      final mesh = SquishyMesh(size: const Size(320, 320));
      const origin = Offset(160, 160);
      final center = _nearestVertex(mesh, origin);
      final neighbor = _nearestVertex(mesh, const Offset(200, 160));

      for (var i = 1; i <= 10; i++) {
        mesh.grab(
          origin: origin,
          offset: Offset(6.0 * i, 4.0 * i),
          radius: 90,
        );
        mesh.step(1 / 60);
      }

      expect(
        mesh.positions[center * 2] - mesh.rest[center * 2],
        greaterThan(40),
      );
      expect(
        (mesh.positions[neighbor * 2] - mesh.rest[neighbor * 2]).abs(),
        greaterThan(1),
        reason: '影响半径内的邻点应该被一起拉走',
      );
    });

    test('松手后所有顶点回弹到原位并完全静止', () {
      final mesh = SquishyMesh(size: const Size(320, 320));
      const origin = Offset(160, 160);

      for (var i = 1; i <= 12; i++) {
        mesh.grab(
          origin: origin,
          offset: Offset(5.0 * i, -3.0 * i),
          radius: 90,
        );
        mesh.step(1 / 60);
      }
      mesh.release();

      var sawOvershoot = false;
      for (var i = 0; i < 300; i++) {
        mesh.step(1 / 60);
        final center = _nearestVertex(mesh, origin);
        if (mesh.positions[center * 2] < mesh.rest[center * 2] - 1) {
          sawOvershoot = true;
        }
        for (final value in mesh.positions) {
          expect(value.isFinite, isTrue);
        }
      }

      expect(sawOvershoot, isTrue, reason: '回弹应该越过原位，产生 Q 弹余震');
      expect(mesh.isSettled, isTrue);
    });

    test('影响半径之外的点不会被直接拉走', () {
      final mesh = SquishyMesh(size: const Size(320, 320));
      const origin = Offset(60, 60);
      final farVertex = _nearestVertex(mesh, const Offset(300, 300));

      for (var i = 1; i <= 10; i++) {
        mesh.grab(
          origin: origin,
          offset: Offset(40.0 * i / 10, 40.0 * i / 10),
          radius: 60,
        );
        mesh.step(1 / 60);
      }

      final distance = math.sqrt(
        math.pow(mesh.positions[farVertex * 2] - mesh.rest[farVertex * 2], 2) +
            math.pow(
              mesh.positions[farVertex * 2 + 1] - mesh.rest[farVertex * 2 + 1],
              2,
            ),
      );
      expect(distance, lessThan(12));
    });

    test('reset 立即恢复原始形状', () {
      final mesh = SquishyMesh(size: const Size(200, 200));
      mesh.grab(
        origin: const Offset(100, 100),
        offset: const Offset(30, 30),
        radius: 80,
      );
      mesh.step(1 / 60);
      mesh.reset();

      for (var i = 0; i < mesh.positions.length; i++) {
        expect(mesh.positions[i], mesh.rest[i]);
      }
      expect(mesh.isSettled, isTrue);
    });
  });

  group('SquishyMask', () {
    test('涂抹区域命中检测与撤销', () {
      final mask = SquishyMask();
      expect(mask.isEmpty, isTrue);

      mask.begin(const Offset(0.5, 0.5), 0.05);
      mask.extend(const Offset(0.6, 0.5));
      mask.end();

      const size = Size(400, 200);
      expect(mask.contains(const Offset(0.55, 0.5), size), isTrue);
      // 短边 200，半径 0.05 * 200 = 10 像素，纵向偏移 0.06 已超出笔刷。
      expect(mask.contains(const Offset(0.55, 0.56), size), isFalse);
      expect(mask.contains(const Offset(0.1, 0.1), size), isFalse);

      mask.undo();
      expect(mask.isEmpty, isTrue);
    });

    test('清空后不再命中', () {
      final mask = SquishyMask()
        ..begin(const Offset(0.3, 0.3), 0.08)
        ..extend(const Offset(0.7, 0.7))
        ..end();
      expect(mask.contains(const Offset(0.5, 0.5), const Size(300, 300)), isTrue);

      mask.clear();
      expect(mask.isEmpty, isTrue);
      expect(mask.contains(const Offset(0.5, 0.5), const Size(300, 300)), isFalse);
    });
  });

  testWidgets('捏捏乐页面加载默认插画并可开始涂抹', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const SquishyPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('捏捏乐'), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);

    // 未涂抹时「完成」不可点击。
    final done = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '完成'),
    );
    expect(done.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });
}
