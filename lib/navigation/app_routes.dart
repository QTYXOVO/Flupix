import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/app_settings.dart';
import '../core/bili/bili_auth.dart';
import '../core/eh/eh_download.dart';
import '../core/eh/eh_models.dart';
import '../core/eh/eh_repository.dart';
import '../core/eh/eh_session.dart';
import '../core/nonogram/nonogram_engine.dart';
import '../screens/download_page.dart';
import '../screens/settings/error_log_page.dart';
import '../screens/settings/settings_section_page.dart';
import '../screens/settings_page.dart';
import '../tools/bili/bili_page.dart';
import '../tools/bili/bili_web_login_page.dart';
import '../tools/eh/eh_browse_page.dart';
import '../tools/eh/eh_detail_page.dart';
import '../tools/eh/eh_download_page.dart';
import '../tools/eh/eh_library_page.dart';
import '../tools/eh/eh_login_page.dart';
import '../tools/eh/eh_reader_page.dart';
import '../tools/eh/eh_tag_search_page.dart';
import '../tools/pixiv_login_page.dart';
import '../tools/nonogram/nonogram_editor_page.dart';
import '../tools/nonogram/nonogram_play_page.dart';
import '../tools/puzzle/puzzle_crop_page.dart';
import '../tools/qr/qr_scanner_page.dart';

/// 应用内的页面跳转表。
///
/// 所有页面跳转集中在此声明，保留各页面原有的泛型返回值；
/// 页面代码只描述「去哪里」，不关心 Route 的构造细节。
abstract final class AppRoutes {
  /// 工具页：由调用方提供的 builder 现成构建。
  static Route<void> tool(WidgetBuilder builder) {
    return MaterialPageRoute<void>(builder: builder);
  }

  static Route<void> settings(AppSettings settings) {
    return MaterialPageRoute<void>(
      builder: (_) => SettingsPage(settings: settings),
    );
  }

  /// 设置分类子页：根设置页只保留入口，具体内容在子页内展示。
  static Route<void> settingsSection({
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return MaterialPageRoute<void>(
      builder: (_) =>
          SettingsSectionPage(title: title, subtitle: subtitle, child: child),
    );
  }

  /// 开发者选项：查看运行期间捕获的错误信息与堆栈。
  static Route<void> errorLog() {
    return MaterialPageRoute<void>(builder: (_) => const ErrorLogPage());
  }

  static Route<String> pixivOAuth(String challenge) {
    return MaterialPageRoute<String>(
      builder: (_) => PixivOAuthPage(challenge: challenge),
    );
  }

  static Route<String> pixivCookie() {
    return MaterialPageRoute<String>(builder: (_) => const PixivCookiePage());
  }

  static Route<bool> ehLogin(EhSession session) {
    return MaterialPageRoute<bool>(
      builder: (_) => EhLoginPage(session: session),
    );
  }

  static Route<String> ehTagSearch() {
    return MaterialPageRoute<String>(builder: (_) => const EhTagSearchPage());
  }

  static Route<void> ehBrowse({String? initialKeyword}) {
    return MaterialPageRoute<void>(
      builder: (_) => EhBrowsePage(initialKeyword: initialKeyword ?? ''),
    );
  }

  static Route<void> ehLibrary({
    required EhSession session,
    required EhRepository repository,
    EhDownloadManager? downloadManager,
  }) {
    return MaterialPageRoute<void>(
      builder: (_) => EhLibraryPage(
        session: session,
        repository: repository,
        downloadManager: downloadManager,
      ),
    );
  }

  static Route<void> ehDownloads({
    required EhSession session,
    required EhDownloadManager manager,
  }) {
    return MaterialPageRoute<void>(
      builder: (_) => EhDownloadPage(session: session, manager: manager),
    );
  }

  static Route<void> ehDetail({
    required EhSession session,
    required EhRepository repository,
    required GalleryItem item,
    EhDownloadManager? downloadManager,
  }) {
    return MaterialPageRoute<void>(
      builder: (_) => EhDetailPage(
        session: session,
        repository: repository,
        item: item,
        downloadManager: downloadManager,
      ),
    );
  }

  static Route<void> ehReader({
    required EhRepository repository,
    required GalleryItem item,
    required GalleryDetail detail,
    required int totalPages,
    required int initialIndex,
    String? Function(int index)? localPagePath,
  }) {
    return MaterialPageRoute<void>(
      builder: (_) => EhReaderPage(
        repository: repository,
        item: item,
        detail: detail,
        totalPages: totalPages,
        initialIndex: initialIndex,
        localPagePath: localPagePath,
      ),
    );
  }

  static Route<Rect> puzzleCrop({
    required ui.Image image,
    required String sourceName,
  }) {
    return MaterialPageRoute<Rect>(
      builder: (_) => PuzzleCropPage(image: image, sourceName: sourceName),
    );
  }

  /// 数织编辑器：新建或编辑已有谜题。
  static Route<void> nonogramEditor({NonogramPuzzle? initial}) {
    return MaterialPageRoute<void>(
      builder: (_) => NonogramEditorPage(initial: initial),
    );
  }

  /// 数织游玩页。
  static Route<void> nonogramPlay(NonogramPuzzle puzzle) {
    return MaterialPageRoute<void>(
      builder: (_) => NonogramPlayPage(puzzle: puzzle),
    );
  }

  /// 相机扫描二维码，识别成功时返回二维码文本。
  static Route<String> qrScanner() {
    return MaterialPageRoute<String>(builder: (_) => const QrScannerPage());
  }

  /// B 站视频解析与下载页。
  static Route<void> bili() {
    return MaterialPageRoute<void>(builder: (_) => const BiliPage());
  }

  /// B 站网页账号密码登录页，登录成功后返回 true。
  static Route<bool> biliWebLogin(BiliAuthService auth) {
    return MaterialPageRoute<bool>(
      builder: (_) => BiliWebLoginPage(auth: auth),
    );
  }

  /// 下载整合页：统一查看所有工具的下载任务。
  static Route<void> downloads() {
    return MaterialPageRoute<void>(builder: (_) => const DownloadPage());
  }
}
