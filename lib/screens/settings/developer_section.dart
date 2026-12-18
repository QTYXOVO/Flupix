import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../navigation/app_routes.dart';
import '../../widgets/ui_kit.dart';

/// 设置页的开发者选项，集中放置排查问题时使用的入口。
class DeveloperSection extends StatelessWidget {
  const DeveloperSection({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        leading: TonalIcon(
          icon: Icons.bug_report_outlined,
          size: 40,
          background: scheme.errorContainer,
          foreground: scheme.onErrorContainer,
        ),
        title: Text(
          l10n.settingsDeveloperErrorLog,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          l10n.settingsDeveloperErrorLogHint,
          style: textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
        trailing: Icon(
          Icons.chevron_right_rounded,
          color: scheme.onSurfaceVariant,
        ),
        onTap: () => Navigator.of(context).push(AppRoutes.errorLog()),
      ),
    );
  }
}
