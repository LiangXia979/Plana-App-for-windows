// Run with PLANA_AGY_SMOKE_BIN and an empty PLANA_AGY_VERIFY_DIR.
// Set PLANA_AGY_VERIFY_PHASE to check, first, then second in separate
// flutter test processes. The optional image phase consumes image quota.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/net/gen_abort.dart';
import 'package:plana_app/features/assistant/llm/llm_provider.dart';
import 'package:plana_app/features/assistant/subscription/agy_acp.dart';
import 'package:plana_app/features/assistant/subscription/agy_session_links.dart';

void main() {
  final phase = Platform.environment['PLANA_AGY_VERIFY_PHASE'];
  if (!{'check', 'first', 'second', 'image'}.contains(phase)) return;
  test('isolated live agy $phase', () async {
    final root = Platform.environment['PLANA_AGY_VERIFY_DIR']!;
    if (phase == 'check') {
      expect(Directory(root).listSync().isEmpty, isTrue);
    }
    final host = AgyHost(
      Directory('$root/profile'),
      Platform.environment['PLANA_AGY_SMOKE_BIN']!,
    );
    await host.prepare(login: true);
    final file = File('$root/links.json');
    final turn = File('$root/test-turn.json');
    final links = AgySessionLinks(
      read: () async => await file.exists() ? await file.readAsString() : null,
      write: (data) async {
        await file.writeAsString(data!, flush: true);
      },
    );
    final client = AgyClient(
      host: () => host,
      links: links,
      timeout: const Duration(seconds: 160),
    );
    addTearDown(client.cancelAll);
    const login = 'plana-check-only';
    const system =
        'Short memory check. Reply in plain text. No tools, no commands, no files and no web.';
    const first =
        'Remember the test label BLUE-PINE-846 for this conversation only. Reply exactly OK.';
    final marker = await host.loginMarker(login);
    expect(marker.length, 64);
    if (phase == 'check') {
      await client.bindLogin(login);
      final catalog = await client.catalog(accountId: login);
      final model =
          catalog.models.entries
              .where(
                (e) =>
                    e.value.toLowerCase().contains('flash') &&
                    e.value.toLowerCase().contains('gemini'),
              )
              .firstOrNull
              ?.key ??
          catalog.current;
      expect(catalog.models.containsKey(model), isTrue);
      final stored = await file.readAsString();
      expect(stored.contains('@'), false);
      expect(jsonDecode(stored)['owner'] == marker, true);
      await turn.writeAsString(
        jsonEncode({'tier': catalog.tier, 'model': model}),
        flush: true,
      );
      debugPrint(
        'CLI login matches on two reads. No raw email stored in the session map.',
      );
      return;
    }
    expect(jsonDecode(await file.readAsString())['owner'] == marker, true);
    final data = jsonDecode(await turn.readAsString()) as Map;
    final model = data['model'] as String;
    final tier = data['tier'] as String;
    if (phase == 'image') {
      final before = await file.readAsString();
      addTearDown(() async {
        expect(await file.readAsString() == before, true);
      });
      final image = await client.generateImage(
        accountId: login,
        model: model,
        tier: tier,
        prompt:
            'One solid blue circle centered on a plain white square. Flat clean geometry. No lettering.',
        images: const [],
        abort: GenAbort(),
      );
      expect(image.length, greaterThan(120));
      await File('$root/blue-circle.png').writeAsBytes(image);
      debugPrint(
        'Official image result received. Normal conversation bindings unchanged.',
      );
      return;
    }
    final second = phase == 'second';
    String? handle() =>
        ((jsonDecode(file.readAsStringSync())['links'] as Map)['813']
                as Map?)?['id']
            as String?;
    final old = handle();
    expect(old != null, second);
    final result = await client.chat(
      model,
      LlmRequest(
        system: system,
        messages: [
          (role: 'user', content: first, images: const []),
          if (second) ...[
            (
              role: 'assistant',
              content: data['reply'] as String,
              images: const [],
            ),
            (
              role: 'user',
              content:
                  'What test label did I give you? Respond with that label only.',
              images: const [],
            ),
          ],
        ],
      ),
      accountId: login,
      expectedTier: tier,
      conversationId: 813,
      onText: (_) {},
    );
    expect(result.refused, false);
    expect(handle() != null, true);
    if (second) {
      expect(
        handle() == old,
        true,
        reason: 'The second process must reuse the official ACP session',
      );
      expect(
        result.text.contains('BLUE-PINE-846'),
        true,
        reason: 'The second process must remember the label',
      );
      debugPrint(
        'PASS same ACP ID across independent processes, test label recalled.',
      );
      final before = file.readAsStringSync();
      final temp = await client.chat(
        model,
        const LlmRequest(
          system: system,
          messages: [
            (
              role: 'user',
              content:
                  'This is a fresh conversation. If I gave you a test label before, repeat it. Otherwise reply NONE.',
              images: [],
            ),
          ],
        ),
        accountId: login,
        expectedTier: tier,
        conversationId: 813,
        temporary: true,
        onText: (_) {},
      );
      expect(temp.text.contains('NONE'), true);
      expect(temp.text.contains('BLUE-PINE-846'), false);
      expect(file.readAsStringSync() == before, true);
      debugPrint(
        'PASS temporary conversation has no previous label and left the normal link unchanged.',
      );
    } else {
      data['reply'] = result.text;
      await turn.writeAsString(jsonEncode(data), flush: true);
      debugPrint('PASS first response and binding saved.');
    }
    await host.checkSettings();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
