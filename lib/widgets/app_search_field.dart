import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// 应用内统一的搜索输入框：带前置搜索图标与一键清空按钮。
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.dense = false,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool dense;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          textInputAction: TextInputAction.search,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          style: Theme.of(context).textTheme.bodyMedium,
          decoration: InputDecoration(
            isDense: dense,
            hintText: hintText,
            prefixIcon: Icon(
              Icons.search_rounded,
              size: dense ? 19 : 22,
              color: scheme.onSurfaceVariant,
            ),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: context.l10n.commonClear,
                    icon: Icon(
                      Icons.close_rounded,
                      size: dense ? 17 : 19,
                      color: scheme.onSurfaceVariant,
                    ),
                    onPressed: () {
                      controller.clear();
                      onChanged?.call('');
                      focusNode?.requestFocus();
                    },
                  ),
            contentPadding: dense
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
                : null,
          ),
        );
      },
    );
  }
}
