import 'package:flutter/material.dart';

/// 应用内统一的动效时长与曲线，避免各页面各写一套。
abstract final class AppMotion {
  /// 图标、开关等短促反馈。
  static const Duration fast = Duration(milliseconds: 160);

  /// 内容切换、结果出现的默认时长。
  static const Duration normal = Duration(milliseconds: 260);

  /// 入场与位移使用的缓动曲线。
  static const Curve enter = Curves.easeOutCubic;
}

/// 列表卡片的入场动画：按序号错峰淡入并轻微上移，挂载后只播放一次。
class StaggeredEntrance extends StatelessWidget {
  const StaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
    this.step = const Duration(milliseconds: 28),
    this.maxSteps = 10,
    this.offset = 14,
  });

  final int index;
  final Widget child;

  /// 相邻两项之间的启动间隔。
  final Duration step;

  /// 错峰的最大步数，避免长列表末尾等待过久。
  final int maxSteps;

  /// 起始时的纵向位移（像素）。
  final double offset;

  @override
  Widget build(BuildContext context) {
    final steps = index.clamp(0, maxSteps);
    final delay = step * steps;
    final total = AppMotion.normal + delay;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: total,
      curve: Interval(
        delay.inMilliseconds / total.inMilliseconds,
        1.0,
        curve: AppMotion.enter,
      ),
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * offset),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// 淡入 + 缩放切换，用于图标状态变化（收藏、复制完成等）。
class PopSwitcher extends StatelessWidget {
  const PopSwitcher({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.fast,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.7, end: 1).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
          ),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// 淡入 + 轻微上移的内容切换容器，用于结果区、空状态与表单之间的切换。
class AnimatedContentSwitch extends StatelessWidget {
  const AnimatedContentSwitch({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.normal,
      switchInCurve: AppMotion.enter,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.02),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
