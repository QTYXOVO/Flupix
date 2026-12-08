import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/nonogram/nonogram_engine.dart';
import '../../l10n/l10n.dart';
import '../../widgets/ui_kit.dart';

/// 谜题在界面上显示的名称，未命名时回退到默认文案。
String nonogramTitleText(AppLocalizations l10n, NonogramPuzzle puzzle) {
  return puzzle.title.isEmpty ? l10n.nonogramDefaultTitle : puzzle.title;
}

/// 分享谜题：展示二维码与可复制的分享码。
Future<void> showNonogramShareDialog(
  BuildContext context,
  NonogramPuzzle puzzle,
) {
  final l10n = context.l10n;
  final scheme = Theme.of(context).colorScheme;
  final code = puzzle.code;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(l10n.nonogramShareTitle),
        content: SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.nonogramShareHint,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: QrImageView(
                      data: code,
                      version: QrVersions.auto,
                      size: 216,
                      gapless: true,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: Color(0xFF101010),
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: Color(0xFF101010),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  l10n.nonogramShareCodeLabel,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SelectableText(
                    code,
                    maxLines: 6,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => copyText(dialogContext, code),
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(l10n.commonCopy),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.commonClose),
          ),
        ],
      );
    },
  );
}

/// 导入分享码，成功时返回解析出的谜题。
///
/// [onScan] 提供时，界面会额外显示扫码入口，由调用方决定如何拉起相机。
Future<NonogramPuzzle?> showNonogramImportDialog(
  BuildContext context, {
  Future<String?> Function()? onScan,
}) {
  return showDialog<NonogramPuzzle>(
    context: context,
    builder: (_) => _ImportPuzzleDialog(onScan: onScan),
  );
}

class _ImportPuzzleDialog extends StatefulWidget {
  const _ImportPuzzleDialog({this.onScan});

  final Future<String?> Function()? onScan;

  @override
  State<_ImportPuzzleDialog> createState() => _ImportPuzzleDialogState();
}

class _ImportPuzzleDialogState extends State<_ImportPuzzleDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    setState(() {
      _controller.text = text.trim();
      _error = null;
    });
  }

  Future<void> _scan() async {
    final onScan = widget.onScan;
    if (onScan == null) return;
    final text = await onScan();
    if (!mounted || text == null) return;
    final puzzle = NonogramPuzzle.tryDecode(text);
    if (puzzle == null) {
      setState(() {
        _controller.text = text.trim();
        _error = context.l10n.nonogramImportFailed;
      });
      return;
    }
    Navigator.of(context).pop(puzzle);
  }

  void _submit() {
    final puzzle = NonogramPuzzle.tryDecode(_controller.text);
    if (puzzle == null) {
      setState(() => _error = context.l10n.nonogramImportFailed);
      return;
    }
    Navigator.of(context).pop(puzzle);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.nonogramImportTitle),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              minLines: 3,
              maxLines: 5,
              autofocus: true,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(
                labelText: l10n.nonogramShareCodeLabel,
                hintText: l10n.nonogramImportHint,
                errorText: _error,
                errorMaxLines: 2,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: l10n.nonogramPaste,
                  onPressed: _paste,
                  icon: const Icon(Icons.content_paste_rounded),
                ),
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
          ],
        ),
      ),
      actions: [
        if (widget.onScan != null)
          TextButton.icon(
            onPressed: _scan,
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: Text(l10n.qrScanTitle),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.nonogramImportAction),
        ),
      ],
    );
  }
}
