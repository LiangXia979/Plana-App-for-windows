// flutter build windows --release --no-pub -t tool/assistant_help_release_probe.dart
// Run the resulting exe with --ocr for the optional Windows OCR round.
// Use a separate build directory. This target exits without showing the app.
// The JIT widget tests cannot exercise the native release loop optimizations.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/app_help_model.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/profile/manual/manual_search.dart';

Future<void> main(List<String> args) async {
  try {
    await HttpOverrides.runZoned(() async {
      WidgetsFlutterBinding.ensureInitialized();
      await _probe(args.contains('--ocr')).timeout(const Duration(seconds: 25));
    }, createHttpClient: (_) => throw StateError('Unexpected network access'));
    debugPrintSynchronously('PASS assistant help release');
    exit(0);
  } catch (error, stack) {
    debugPrintSynchronously('FAIL $error\n$stack');
    exit(1);
  }
}

Future<void> _probe(bool ocr) async {
  final book = decodeManual(
    await rootBundle.loadString('assets/user_manual/docs-data.js'),
  );
  final stores = AppStores.ephemeral();
  final replies = <String>[];
  final requests = <String>[];
  final container = ProviderContainer(
    overrides: [
      appStoresProvider.overrideWithValue(stores),
      desktopModeProvider.overrideWithValue(true),
      agentModelsProvider.overrideWith((_) async => const AgentModelList()),
      manualQueryProvider.overrideWithValue(
        (q, {required extended, topic}) async => (
          hits: findManualArticles(q, book, extended: extended, topic: topic),
          incomplete: false,
        ),
      ),
      helpModelProvider.overrideWithValue((request, abort, allowed) async {
        if (request.messages.single.images.isNotEmpty) {
          throw StateError('Image sent');
        }
        requests.add(request.system);
        return replies.removeAt(0);
      }),
    ],
  );
  try {
    await container.read(assistantSettingsProvider.future);
    await container
        .read(assistantSettingsProvider.notifier)
        .patch((s) => s.copyWith(helpMode: AppHelpMode.aiFirst));
    final assistant = container.read(assistantProvider.notifier);
    Future<void> ask(
      String text,
      List<String> answers,
      String expected, {
      ByteData? image,
    }) async {
      requests.clear();
      replies.addAll(answers);
      var accepted = false;
      debugPrintSynchronously('Submitting $text');
      await assistant.submit(
        text,
        image: image?.buffer.asUint8List(),
        onAccepted: () => accepted = true,
      );
      final state = container.read(assistantProvider);
      final reply = state.msgs.last;
      if (!accepted ||
          state.running ||
          reply.appHelp == null ||
          !reply.text.contains(expected) ||
          replies.isNotEmpty ||
          requests.length != answers.length ||
          (reply.appHelp!.organized && !requests.first.contains('可引用资料')) ||
          requests.any((q) => q.contains('本机确认的截图界面') != (image != null))) {
        throw StateError(
          'Unexpected result for $text (${requests.length} requests)',
        );
      }
    }

    await ask('猫猫想知道plana里面可以切换字体吗喵？', ['{}'], '没查到');
    await ask('目前plana支持上传自己的图片做app背景吗喵？', ['{}'], '没查到');
    const compare = ['{"sources":[1],"answer":"图片比对能让你并排查看两张原图，同步缩放看细节。"}'];
    await ask('图片对比有什么用？', compare, '并排查看');
    await ask('那它有什么用喵？', compare, '并排查看');
    if (ocr) {
      await ask(
        '这个有什么用？',
        ['{"sources":[1],"answer":"可以在 SD WebUI 和 NovelAI（NAI）之间转换提示词的权重写法。"}'],
        '截图里是',
        image: await rootBundle.load(
          'assets/user_manual/assets/guide-convert.png',
        ),
      );
      await ask('图片对比有什么用？', compare, '并排查看');
    }
  } finally {
    container.dispose();
    await stores.flushForExit();
    final root = stores.desktopOutput.root.parent;
    if (root.parent.absolute.path == Directory.systemTemp.absolute.path &&
        root.path
            .split(Platform.pathSeparator)
            .last
            .startsWith('plana_stores')) {
      await root.delete(recursive: true);
    }
  }
}
