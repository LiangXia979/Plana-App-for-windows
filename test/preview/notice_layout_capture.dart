// Renders the local layout review from the same widgets as the Windows app.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plana_app/core/app_info.dart';
import 'package:plana_app/core/net/nai_status.dart';
import 'package:plana_app/core/platform/windows_diagnostics.dart';
import 'package:plana_app/core/platform/windows_incident_report.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/temporary_gallery_actions.dart';
import 'package:plana_app/features/gallery/temporary_gallery_exit_dialog.dart';
import 'package:plana_app/features/gallery/temporary_gallery_state.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/generation_controller.dart';
import 'package:plana_app/features/shell/app_shell.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'package:plana_app/features/update/update_service.dart';
import 'package:plana_app/features/update/update_sheet.dart';
import 'package:plana_app/main.dart';

import '../support/desktop_capture.dart';
import '../support/pump_until.dart';

class _Report extends WindowsIncidentReport {
  _Report(Directory logs) : super(logs, '134088696000000000-1234');
  @override
  bool get hasDump => true;
}

class _Diagnostics extends WindowsDiagnostics {
  _Diagnostics(this.report);
  final WindowsIncidentReport report;
  final claimed = Completer<void>();
  @override
  Future<WindowsIncidentReport?> claimInterruptedSession() async {
    await claimed.future;
    return report;
  }

  @override
  Future<WindowsIncidentReport?> currentReport() async => WindowsIncidentReport(
    report.logs,
    '134088702000000000-4321',
    isCurrent: true,
  );
  @override
  Future<List<WindowsIncidentReport>> previousReports() async => [report];
}

final installed = InstalledInfo(
  versionName: kAppVersion,
  versionCode: int.parse(kAppBuild),
);

class _Updates extends UpdateService {
  _Updates(super.prefs);
  @override
  Future<UpdateCheck> check() async => UpdateCheck(installed: installed);
}

class _Status extends NaiStatusNotifier {
  @override
  void setForeground(bool on) {}
  @override
  Future<void> refresh({Duration maxAge = Duration.zero}) async {}
  void incident() => state = const NaiStatusData(
    components: [
      NaiStatusComponent(
        name: 'Image Generation',
        status: 'Partial Outage',
        code: 400,
      ),
    ],
    incidents: [],
    pageUrl: '',
  );
}

class _Generation extends Notifier<GenStatus> {
  @override
  GenStatus build() => const GenStatus();
  void error(String text) => state = GenStatus(error: text);
}

final _generation = NotifierProvider<_Generation, GenStatus>(_Generation.new);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);
  testWidgets(
    'capture Windows diagnostic, temporary gallery and updater layouts',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({});
      final root = Directory.systemTemp.createTempSync('plana-layout-review-');
      final stores = (await t.runAsync(() async {
        final previous = await AppStores.open(rootOverride: root);
        final gallery = previous.temporaryGallery;
        for (final (index, name) in [
          'greenhouse',
          'moonlit-waterfall',
          'coastal-station',
        ].indexed) {
          final bytes = await File(
            '../Preview/assets/thumb/$name-800.webp',
          ).readAsBytes();
          await gallery.add(
            'canvas1',
            '默认画布',
            ResultImage(
              id: gallery.newId(),
              width: 800,
              height: 450,
              seed: index + 1,
              bytes: bytes,
            ),
            selectResult: () => true,
          );
        }
        await gallery.abandon();
        final current = await AppStores.open(rootOverride: root);
        await current.prefs.write(
          key: 'desktop_welcome_entry_seen',
          value: '1',
        );
        return current;
      }))!;
      final diag = _Diagnostics(_Report(Directory('${root.path}/logs')));
      final updates = _Updates(stores.prefs);
      var failLibrary = false;
      final container = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          themeInitProvider.overrideWithValue(
            const ThemeSettings(seedKey: 'teal'),
          ),
          windowsDiagnosticsProvider.overrideWithValue(diag),
          updateServiceProvider.overrideWithValue(updates),
          genStatusProvider.overrideWith((ref) => ref.watch(_generation)),
          naiStatusProvider.overrideWith(_Status.new),
          temporaryReadyProvider.overrideWith((ref, canvas) async {
            if (failLibrary) throw const FileSystemException('layout sample');
            await stores.temporaryGallery.open(canvas: canvas);
          }),
        ],
      );
      final capture = GlobalKey();
      BuildContext shell() => t.element(find.byType(AppShell));
      Future<void> shot(String name, Finder expected) async {
        await pumpUntil(t, () => expected.evaluate().isNotEmpty, reason: name);
        await t.pump(const Duration(milliseconds: 320));
        await captureDesktop(t, capture, 'notice-review/$name');
      }

      Future<void> dismissDialog() async {
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
      }

      final urls = <Uri, Stream<List<int>> Function()>{};
      http.Client client() => MockClient.streaming((request, _) async {
        final package = urls[request.url];
        return package == null
            ? http.StreamedResponse(const Stream.empty(), 404)
            : http.StreamedResponse(package(), 200);
      });
      try {
        await t.runAsync(() async {
          await container.read(assistantSettingsProvider.future);
          await container
              .read(assistantSettingsProvider.notifier)
              .patch(
                (settings) =>
                    settings.copyWith(introVersion: kAssistantIntroVersion),
              );
        });
        await http.runWithClient(() async {
          await t.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: RepaintBoundary(key: capture, child: const PlanaApp()),
            ),
          );
          await t.pumpAndSettle();
          final notice = find.textContaining('上次运行未完整退出');
          final canvas = container.read(canvasWorkspaceProvider).activeId;
          Future<void> go(int tab) async {
            await t.tap(find.byKey(ValueKey('desktop-nav-$tab')).hitTestable());
            await t.pumpAndSettle();
            expect(container.read(shellIndexProvider), tab);
          }

          await go(4);
          final recovered = find.text('上次异常退出留下 3 张临时图片');
          await pumpUntil(
            t,
            () => stores.temporaryGallery.recoveryNoticeCount == 3,
          );
          expect(recovered, findsNothing);
          expect(notice, findsNothing);
          expect(stores.temporaryGallery.used, isFalse);
          expect(stores.temporaryGallery.visitedCanvases, isEmpty);
          diag.claimed.complete();
          await pumpUntil(t, () => notice.evaluate().isNotEmpty);
          await go(0);
          await shot('interrupted', notice);
          container
              .read(temporaryOptionsProvider.notifier)
              .choose(canvas, true);
          await t.pumpAndSettle();
          final chosen = stores.temporaryGallery.images(canvas).first;
          final original = await t.runAsync(
            () => stores.gallery.readImage(chosen.id),
          );
          expect(original, isNotEmpty);
          final photos = find.descendant(
            of: find.byKey(const ValueKey('desktop-canvas')),
            matching: find.byType(RawImage),
          );
          await pumpUntil(
            t,
            () => t
                .widgetList<RawImage>(photos)
                .any((w) => (w.image?.width ?? 0) >= 400),
            reason: 'The recovered original should be visible before capture',
          );
          await shot('both', notice);
          expect(notice, findsOneWidget);
          final diagnosticBar = find.byKey(
            const ValueKey('interrupted-session-notice'),
          );
          final recoveryBar = find.byKey(
            const ValueKey('temporary-recovery-notice'),
          );
          void expectDiagnosticOnly() {
            expect(recoveryBar, findsNothing);
            final canvasRect = t.getRect(
              find.byKey(const ValueKey('desktop-canvas')),
            );
            final upper = t.getRect(diagnosticBar);
            expect(upper.left, closeTo(canvasRect.left, 1));
            expect(upper.right, closeTo(canvasRect.right, 1));
            expect(upper.top, closeTo(canvasRect.top, 1));
            expect(
              find
                  .descendant(
                    of: diagnosticBar,
                    matching: find.byIcon(Icons.close),
                  )
                  .hitTestable(),
              findsOneWidget,
            );
          }

          expectDiagnosticOnly();
          await t.pump(const Duration(seconds: 16));
          expectDiagnosticOnly();
          final appearance = container.read(themeSettingsProvider.notifier);
          final originalSettings = container.read(themeSettingsProvider);
          t.view.physicalSize = const Size(1120, 900);
          appearance.patch(
            (s) => s.copyWith(
              mode: ThemeMode.dark,
              textScale: 1.4,
              language: 'en',
            ),
          );
          await t.pumpAndSettle();
          expectDiagnosticOnly();
          await captureDesktop(
            t,
            capture,
            'external-blocks-notices/priority-dark',
          );
          await t.tap(find.byKey(const ValueKey('desktop-nav-4')));
          await t.pumpAndSettle();
          expect(diagnosticBar, findsOneWidget);
          expect(recoveryBar, findsNothing);
          await t.tap(find.byKey(const ValueKey('desktop-nav-0')));
          appearance.patch((_) => originalSettings);
          t.view.physicalSize = const Size(1440, 900);
          await t.pumpAndSettle();
          expectDiagnosticOnly();
          final top = t.getTopLeft(diagnosticBar);
          await go(4);
          final outsideTop = t.getTopLeft(diagnosticBar);
          await t.tap(
            find.descendant(
              of: diagnosticBar,
              matching: find.byIcon(Icons.close),
            ),
          );
          await t.pumpAndSettle();
          expect(notice, findsNothing);
          expect(t.getTopLeft(recoveryBar), outsideTop);
          await captureDesktop(t, capture, 'blocklist-global-recovery/profile');
          for (final tab in [1, 2, 3, 5]) {
            await go(tab);
            expect(recoveryBar, findsOneWidget);
            expect(diagnosticBar, findsNothing);
            expect(t.getTopLeft(recoveryBar), outsideTop);
          }
          await go(0);
          await shot('temporary-recovery', recovered);
          expect(t.getTopLeft(recoveryBar), top);
          expect(stores.temporaryGallery.recoveryNoticeCount, 3);
          await t.tap(find.text('全部清理'));
          await shot('temporary-clear', find.textContaining('清理上次异常退出'));
          await dismissDialog();
          expect(stores.temporaryGallery.recoveredImages(canvas), hasLength(3));
          failLibrary = true;
          container.invalidate(temporaryReadyProvider(canvas));
          await shot('temporary-load', find.textContaining('临时图库未能载入'));
          failLibrary = false;
          await t.tap(find.textContaining('临时图库未能载入'));
          await pumpUntil(t, () => recovered.evaluate().isNotEmpty);
          final exit = closeTemporaryGallery(shell());
          await shot('temporary-exit', find.byType(TemporaryGalleryExitDialog));
          await dismissDialog();
          expect(await exit, false);
          final gallery = stores.temporaryGallery;
          await pumpUntilComplete(
            t,
            gallery.add(
              'sample-second',
              '参考画布',
              ResultImage(
                id: gallery.newId(),
                width: 800,
                height: 450,
                seed: 4,
                bytes: original,
              ),
              selectResult: () => false,
            ),
          );
          final multiExit = closeTemporaryGallery(shell());
          await shot(
            'temporary-exit-multiple',
            find.byType(TemporaryGalleryExitDialog),
          );
          await dismissDialog();
          expect(await multiExit, false);

          container
              .read(temporaryOptionsProvider.notifier)
              .choose(canvas, false);
          await t.pumpAndSettle();
          expect(recoveryBar, findsOneWidget);
          await go(3);
          await t.tap(
            find.descendant(
              of: recoveryBar,
              matching: find.byIcon(Icons.close),
            ),
          );
          await t.pumpAndSettle();
          await go(0);
          expect(recoveryBar, findsNothing);
          expect(stores.temporaryGallery.recoveredImages(canvas), hasLength(3));
          final messages = {
            'workspace': '工作台保存失败，修改仍在内存，请检查磁盘后重试',
            'assistant': '助手会话保存失败，修改仍在内存，请检查磁盘后重试',
            'settings': '设置保存失败，修改仍在内存，请检查磁盘后重试',
            'translations': '译名缓存保存失败，修改仍在内存，请检查磁盘后重试',
            'history': '画布历史保存或读取失败，未保存内容仍在内存，请检查磁盘后重试',
            'lora': 'LoRA 组合保存或读取失败，未保存内容仍在内存，请检查磁盘后重试',
            'exit': '保存未完成，应用已保留打开，请检查磁盘后重试',
            'retry': '保存仍未完成，请检查磁盘后重试',
          };
          for (final entry in messages.entries) {
            stores.reportSaveError(entry.value);
            await shot('save-${entry.key}', find.text(entry.value));
          }
          await t.tap(find.text('重试'));
          await shot('save-ok', find.text('已保存'));
          container.read(_generation.notifier).error('no-token');
          await shot('generation-token', find.byIcon(Icons.key_off_outlined));
          container.read(_generation.notifier).error('生成失败，连接超时');
          await shot('generation-error', find.text('生成失败，连接超时'));
          (container.read(naiStatusProvider.notifier) as _Status).incident();
          await shot('service-incident', find.textContaining('NovelAI 官方'));
          container.read(_generation.notifier).error('图像生成请求失败');
          await shot('service-generation', find.textContaining('图像生成请求失败'));
          container.read(genNoticeProvider.notifier).show('已达到当前模型的 LoRA 数量上限');
          await shot('generation-notice', find.textContaining('LoRA 数量上限'));
          await t.pump(const Duration(seconds: 5));
          await t.pumpAndSettle();

          final bytes = 'Plana layout example'.codeUnits;
          for (final installer in [true, false]) {
            const tag = 'v1.2.5-layout.1';
            final name = installer
                ? 'Plana-Windows-1.2.5-x64-setup.exe'
                : 'Plana-Windows-1.2.5-x64.zip';
            final url = Uri.https(
              'github.com',
              '/$kGithubRepo/releases/download/$tag/$name',
            );
            final package = WindowsReleasePackage.pick(tag, [
              {
                'name': name,
                'browser_download_url': url.toString(),
                'size': bytes.length,
                'digest': 'sha256:${crypto.sha256.convert(bytes)}',
              },
            ])!;
            final release = GithubRelease(
              tag: tag,
              name: '布局预览',
              prerelease: true,
              notes:
                  '此版本用于本地布局预览。\n\n灵感分类栏可以切换更多菜单和横向滚动。\n外观设置新增浮卡主题色与 Material 种子色。',
              url: 'https://example.invalid/',
              windowsPackage: package,
            );
            final closed = showUpdateSheet(
              shell(),
              UpdateCheck(installed: installed, release: release),
              updates,
            );
            final download = find.text('下载更新');
            if (installer) {
              await shot('update-available', download);
              urls[url] = () => Stream.value([0]);
              await t.tap(download);
              await shot('update-error', find.textContaining('更新包校验失败'));
            } else {
              await pumpUntil(t, () => download.evaluate().isNotEmpty);
              await t.pumpAndSettle();
            }
            final stream = StreamController<List<int>>();
            urls[url] = () => stream.stream;
            await t.tap(download);
            stream.add(bytes.sublist(0, 8));
            await pumpUntil(
              t,
              () => t
                  .widgetList<LinearProgressIndicator>(
                    find.byType(LinearProgressIndicator),
                  )
                  .any((w) => w.value != null && w.value! > 0),
            );
            if (installer) {
              await shot('update-progress', find.text('正在下载并校验更新'));
            }
            stream.add(bytes.sublist(8));
            unawaited(stream.close());
            final ready = find.text(installer ? '打开安装程序' : '打开免安装包目录');
            await shot(
              installer ? 'update-installer' : 'update-portable',
              ready,
            );
            await t.tap(find.text('以后再说'));
            await pumpUntilComplete(t, closed);
            await t.pumpAndSettle();
          }
          await t.tap(find.text('我的').hitTestable().first);
          await t.pumpAndSettle();
          await t.ensureVisible(find.text('关于 Plana').first);
          await t.tap(find.text('关于 Plana').hitTestable().first);
          await t.pumpAndSettle();
          final export = find.text('导出诊断报告').hitTestable().first;
          await t.ensureVisible(find.text('导出诊断报告').first);
          await t.tap(export);
          await shot('report-sessions', find.text('上次未完整退出'));
          await t.tap(find.text('上次未完整退出'));
          await shot('report-dump', find.text('附加进程内存转储？'));
          await dismissDialog();

          expect(t.takeException(), isNull);
        }, client);
      } finally {
        await t.pumpWidget(const SizedBox());
        await pumpUntilComplete(t, stores.flushForExit());
        await pumpUntilComplete(t, stores.temporaryGallery.abandon());
        container.dispose();
        diag.dispose();
        await t.pump(const Duration(seconds: 5));
        await t.runAsync(() => root.delete(recursive: true));
      }
    },
    variant: TargetPlatformVariant({TargetPlatform.windows}),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
