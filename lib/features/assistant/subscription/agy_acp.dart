import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../core/net/gen_abort.dart';
import '../domain/agent_event.dart';
import '../llm/llm_provider.dart';
import 'agy_artifacts.dart';
import 'agy_quota.dart';
import 'agy_session_links.dart';

AgentFailure _error(String message, {int? status, AgentFailureKind? kind}) =>
    AgentFailure(message, retryable: false, status: status, kind: kind);

/// Only the Google CLI stores credentials. Plana owns an isolated Windows
/// profile for that CLI, outside the Plana data/backup directory.
class AgyHost {
  AgyHost(this.home, this.executable);

  final Directory home;
  final String executable;

  static AgyHost windows() {
    final env = Platform.environment;
    final local = env['LOCALAPPDATA'] ?? '';
    if (!Platform.isWindows || !p.isAbsolute(local)) {
      throw _error('Antigravity 订阅需要 Windows 版官方 agy CLI。');
    }
    final candidates = [
      p.join(local, 'agy', 'bin'),
      if (env['USERPROFILE'] case final user?) p.join(user, '.local', 'bin'),
      ...?env['PATH']?.split(';'),
    ];
    for (final folder in candidates) {
      final dir = folder.trim().replaceAll('"', '');
      if (!p.isAbsolute(dir) ||
          dir.startsWith(r'\\') ||
          p.equals(dir, Directory.current.path)) {
        continue;
      }
      final file = File(p.join(dir, 'agy.exe'));
      if (file.existsSync()) {
        return AgyHost(
          Directory(p.join(local, 'Plana', 'Antigravity')),
          file.path,
        );
      }
    }
    throw _error(
      '未找到 agy.exe。请安装 Google 官方 Antigravity CLI，确认 agy 在 PATH 中，再重启 Plana。',
    );
  }

  File get settings =>
      File(p.join(home.path, '.gemini', 'antigravity-cli', 'settings.json'));
  static const defaults = {
    'useG1Credits': false,
    'toolPermission': 'strict',
    'allowNonWorkspaceAccess': false,
    'enableTerminalSandbox': true,
    'agentMode': '',
  };

  Future<void> prepare({required bool login}) async {
    if (login && !await settings.exists()) {
      await settings.create(recursive: true, exclusive: true);
      await settings.writeAsString(jsonEncode(defaults), flush: true);
    }
    await checkSettings();
  }

  Future<void> checkSettings() async {
    try {
      final data = jsonDecode(await settings.readAsString());
      if (data is Map &&
          data['useG1Credits'] == false &&
          data['toolPermission'] == 'strict' &&
          data['allowNonWorkspaceAccess'] != true &&
          (data['agentMode'] ?? '') == '') {
        return;
      }
    } catch (_) {}
    throw _error(
      '无法确认超额扣点已关闭或权限受限，已停止。请检查 %LOCALAPPDATA%/Plana/Antigravity/.gemini/antigravity-cli/settings.json 中的 useG1Credits 和 toolPermission。',
    );
  }

  Map<String, String> get environment => {
    for (final e in Platform.environment.entries)
      if (const {
        'SYSTEMROOT',
        'WINDIR',
        'SYSTEMDRIVE',
        'COMSPEC',
        'PATH',
        'PATHEXT',
        'TEMP',
        'TMP',
        'USERNAME',
        'LANG',
        'PROGRAMFILES',
        'PROGRAMFILES(X86)',
        'PROGRAMDATA',
        'HTTP_PROXY',
        'HTTPS_PROXY',
        'NO_PROXY',
      }.contains(e.key.toUpperCase()))
        e.key: e.value,
    'USERPROFILE': home.path,
    'HOME': home.path,
    'LOCALAPPDATA': p.join(home.path, 'AppData', 'Local'),
    'APPDATA': p.join(home.path, 'AppData', 'Roaming'),
  };

  AgyHost isolated(Directory directory) => AgyHost(directory, executable);

  /// Never enumerate a user's other sessions, and never remove CLI files
  /// ourselves. Only pass exact IDs already known to this Plana connection.
  Future<Set<String>> presentSessions(
    Set<String> ids, {
    Set<String>? remnants,
  }) async {
    final root = settings.parent;
    for (final dir in [home, root.parent, root]) {
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw _error('无法确认 agy 专用目录，已停止清理。');
      }
    }
    final found = <String>{};
    for (final folder in ['conversations', 'annotations', 'brain']) {
      final path = p.join(root.path, folder);
      final kind = await FileSystemEntity.type(path, followLinks: false);
      if (kind == FileSystemEntityType.notFound) continue;
      if (kind != FileSystemEntityType.directory) {
        throw _error('agy 数据目录异常，已停止清理。');
      }
      for (final id in ids) {
        if (!AgySessionLinks.localId(id)) throw _error('无效的 agy 会话编号。');
        final suffix = switch (folder) {
          'conversations' => '.db',
          'annotations' => '.pbtxt',
          _ => '',
        };
        final type = await FileSystemEntity.type(
          p.join(path, '$id$suffix'),
          followLinks: false,
        );
        if (type == FileSystemEntityType.notFound) continue;
        if (type !=
            (folder == 'brain'
                ? FileSystemEntityType.directory
                : FileSystemEntityType.file)) {
          throw _error('agy 会话路径异常，已停止清理。');
        }
        if (folder == 'conversations') {
          found.add(id);
        } else {
          remnants?.add(id);
        }
      }
    }
    return found;
  }

  /// Discard raw output (including titles) and stderr. Older or unfamiliar
  /// CLI versions must pass an exact dry-run check before any deletion.
  Future<void> cleanSessions(Set<String> ids, {required bool preview}) async {
    if (ids.isEmpty ||
        ids.length > 128 ||
        !ids.every(AgySessionLinks.localId)) {
      throw _error('未能确认清理范围。');
    }
    final process = await Process.start(
      executable,
      ['conversations', 'clean', preview ? '--dry-run' : '--yes', ...ids],
      workingDirectory: home.path,
      environment: environment,
      includeParentEnvironment: false,
    );
    try {
      await process.stdin.close();
      final (code, output, _) = await (
        process.exitCode,
        process.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .join(),
        process.stderr.drain<void>(),
      ).wait.timeout(const Duration(seconds: 30));
      if (code != 0 || !verifiedCleanup(output, ids, preview: preview)) {
        throw _error(
          preview ? '官方 agy 未能核对清理范围，请检查 CLI 版本。' : '未能确认全部清理完成，请稍后重新检查。',
        );
      }
    } catch (_) {
      process.kill();
      rethrow;
    }
  }

  // Ignore only ANSI text styling. Unknown control sequences or ambiguous
  // status lines must never loosen identity / dry-run verification.
  static String _plain(String text) =>
      text.replaceAll(RegExp(r'\x1b\[[0-9;:]*m'), '');

  static String? statusMarker(String loginId, String output) {
    final matches = RegExp(
      r'^Signed in as ([^\s@\x00-\x1f]+@[^\s@\x00-\x1f]+) \(Google OAuth\)\.?[\t \r]*$',
      multiLine: true,
    ).allMatches(_plain(output));
    if (matches.length != 1) return null;
    final identity = matches.single.group(1)!.toLowerCase();
    return sha256.convert(utf8.encode('$loginId\n$identity')).toString();
  }

  static bool verifiedCleanup(
    String output,
    Set<String> ids, {
    required bool preview,
  }) {
    output = _plain(output);
    final rows = RegExp(
      r'^[ \t]+([a-f0-9-]{36})[ \t]+\d',
      multiLine: true,
    ).allMatches(output).map((m) => m.group(1)!).toList();
    return ids.isNotEmpty &&
        ids.every(AgySessionLinks.localId) &&
        output.startsWith(
          'Matched ${ids.length} conversation(s) to delete (',
        ) &&
        rows.length == ids.length &&
        rows.toSet().containsAll(ids) &&
        (preview
            ? output.trimRight().endsWith('Dry run only; no changes made.')
            : output.contains('Deleted ${ids.length} conversation(s),'));
  }

  /// ACP currently reports the plan, not which Google account owns it.
  /// Use only the official, read-only status command, under the SAME profile.
  /// Never log its output, query the keyring, or persist a raw email address.
  Future<String> loginMarker(String loginId) async {
    Process? process;
    try {
      final status = process = await Process.start(
        executable,
        const ['login', '--status'],
        workingDirectory: home.path,
        environment: environment,
        includeParentEnvironment: false,
      );
      await status.stdin.close();
      final (code, out, err) = await (
        status.exitCode,
        status.stdout.transform(utf8.decoder).join(),
        status.stderr.transform(utf8.decoder).join(),
      ).wait.timeout(const Duration(seconds: 12));
      final marker = statusMarker(loginId, '$out\n$err');
      if (code == 0 && marker != null) return marker;
    } catch (_) {
      process?.kill();
    }
    throw _error('无法确认 agy 登录身份，本次未发送。请检查官方 CLI 或重新登录 Antigravity。');
  }

  Future<Process> start(String cwd) => Process.start(
    executable,
    const [
      'acp',
      '--sandbox',
      '--disable-telemetry',
      '--include-default-customizations=false',
    ],
    workingDirectory: cwd,
    environment: environment,
    includeParentEnvironment: false,
  );
}

/// ACP v1.6 exposes the active plan in session/new, not in the user's prompt.
/// Validate afresh on every connection, even when Plana has a cached model list.
String? agyPersonalTier(Map session) {
  final meta = session['_meta'];
  final provider = meta is Map ? meta['antigravity'] : null;
  final tier = provider is Map ? provider['tier'] : null;
  if (tier is! Map) {
    return null;
  }
  final description = [
    tier['id'],
    tier['name'],
  ].whereType<String>().join(' ').toLowerCase();
  if (RegExp(
    'business|enterprise|workspace|team|cloud|vertex|pay.as.you.go|api.key|organization|企业|团队',
  ).hasMatch(description)) {
    return null;
  }
  final words = description.split(RegExp('[^a-z]+')).toSet();
  for (final name in ['Ultra', 'Pro', 'Plus', 'Free']) {
    if (words.contains(name.toLowerCase())) return name;
  }
  return null;
}

typedef AgyReply = ({String text, bool refused});

typedef AgyCatalog = ({
  String tier,
  Map<String, String> models,
  String current,
  bool legacy,
});

AgyCatalog agyCatalog(Map session) {
  final models = <String, String>{};
  void collect(dynamic items) {
    if (items is! List) return;
    for (final item in items.whereType<Map>()) {
      if (item['options'] is List) {
        collect(item['options']);
        continue;
      }
      final id = item['value'] ?? item['modelId'];
      final name = item['name'];
      if (id is String && id.isNotEmpty && id.length <= 256) {
        models[id] = name is String && name.isNotEmpty && name.length <= 180
            ? name
            : id;
      }
    }
  }

  final tier = agyPersonalTier(session) ?? '';
  final modern = _option(session, 'model');
  if (modern != null) {
    collect(modern['options']);
    return (
      models: models,
      tier: tier,
      current: modern['currentValue'] as String? ?? '',
      legacy: false,
    );
  }
  final legacy = session['models'];
  if (legacy is Map) collect(legacy['availableModels']);
  return (
    models: models,
    tier: tier,
    current: legacy is Map ? legacy['currentModelId'] as String? ?? '' : '',
    legacy: true,
  );
}

Map? _option(Map result, String key) {
  final options = result['configOptions'];
  return options is List
      ? options.whereType<Map>().where((m) => m['id'] == key).firstOrNull
      : null;
}

/// A short-lived process can resume the same conversation through official
/// ACP. The desktop app supplies local protected storage for normal chats.
class AgyClient {
  AgyClient({
    AgyHost Function()? host,
    this.links,
    this.timeout = const Duration(seconds: 120),
  }) : _host = host ?? AgyHost.windows;
  final AgyHost Function() _host;
  final Duration timeout;
  final _running = <GenAbort>{};
  final AgySessionLinks? links;
  final _chats = <int, AgySessionLink>{};
  int _generation = 0;
  void Function()? onTurnCompleted;
  void Function(String reason)? onIdentityFailure;

  // The plan name cannot distinguish two Google accounts. Check the actual
  // CLI profile (including isolated homes), before creating/resuming a session.
  Future<String?> _checkLogin(AgyHost host, String? accountId) async {
    final store = links;
    if (store == null) return null;
    try {
      if (accountId == null || accountId.isEmpty) {
        throw _error('无法确认 agy 账号，请重新登录 Antigravity。');
      }
      final owner = await host.loginMarker(accountId);
      await store.verifyOwner(owner);
      return owner;
    } catch (error) {
      final failure = error is AgentFailure
          ? error
          : _error('无法核对 agy 登录记录，本次未发送。请重新登录 Antigravity。');
      onIdentityFailure?.call(failure.message);
      throw failure;
    }
  }

  void forgetConversations([int? id]) {
    _generation++;
    unawaited(links?.forget(id).catchError((Object _) {}));
    if (id == null) {
      _chats.clear();
    } else {
      _chats.remove(id);
    }
  }

  // Only an explicit deletion from Plana queues cleanup. Disabling a
  // subscription or changing the model must not mark a chat as deleted.
  void markDeleted(Iterable<int> conversations) {
    final ids = conversations.toSet();
    if (ids.isEmpty) return;
    _generation++;
    _chats.removeWhere((id, _) => ids.contains(id));
    unawaited(links?.markDeleted(ids).catchError((Object _) {}));
  }

  bool _cleaning = false;

  Future<int?> cleanDeleted({
    required String accountId,
    required Set<int> Function() liveChats,
    required Future<bool> Function(int count) confirm,
  }) async {
    // Even a cancelled process may still be releasing its local database.
    if (_cleaning || _login || _running.isNotEmpty) {
      throw _error('请先等待 agy 请求结束，再清理本机记录。');
    }
    final store = links;
    if (store == null || accountId.isEmpty) return 0;
    final generation = _generation;
    _cleaning = true;
    try {
      final host = _host();
      await host.checkSettings();
      final owner = await _checkLogin(host, accountId);
      if (owner == null) return 0;
      final pending = await store.pending(owner, liveChats());
      if (pending.isEmpty) return 0;
      final remnants = <String>{};
      final ids = await host.presentSessions(pending, remnants: remnants);
      // A CLI or user may already have removed some records. Drop metadata
      // only for confirmed absences. Never remove an orphaned artifact.
      final gone = pending.difference(ids).difference(remnants);
      if (gone.isNotEmpty && generation == _generation) {
        await store.cleaned(owner, gone);
      }
      if (ids.isEmpty) return 0;
      final list = ids.toList();
      final batches = [
        for (var i = 0; i < list.length; i += 128)
          list.skip(i).take(128).toSet(),
      ];
      for (final batch in batches) {
        await host.cleanSessions(batch, preview: true);
      }
      if (generation != _generation || !await confirm(ids.length)) return null;
      for (final batch in batches) {
        await host.checkSettings();
        if (await _checkLogin(host, accountId) != owner ||
            !(await store.pending(owner, liveChats())).containsAll(batch) ||
            !(await host.presentSessions(batch)).containsAll(batch) ||
            generation != _generation) {
          throw _error('账号或会话已变化，清理已停止，请重新确认。');
        }
        await host.cleanSessions(batch, preview: false);
        if ((await host.presentSessions(batch)).isNotEmpty) {
          throw _error('部分 agy 记录仍在使用，请稍后再试。');
        }
        await store.cleaned(owner, batch);
      }
      return ids.length;
    } on AgentFailure {
      rethrow;
    } catch (_) {
      throw _error('未能完成 agy 本机清理，请检查官方 CLI 和本机存储。');
    } finally {
      _cleaning = false;
    }
  }

  Future<void> bindLogin(String loginId) async {
    final store = links;
    if (store == null) return;
    final host = _host();
    await host.checkSettings();
    await store.connect(await host.loginMarker(loginId));
  }

  bool _login = false;
  bool get busy =>
      _cleaning || _login || _running.any((token) => !token.aborted);

  void cancelAll() {
    // Also called on app exit. Only forget local memory here.
    _generation++;
    _chats.clear();
    for (final token in _running.toList()) {
      token.abort();
    }
  }

  Future<AgyCatalog> catalog({
    bool login = false,
    String? accountId,
    GenAbort? abort,
  }) => _session(
    login: login,
    accountId: accountId,
    isolated: !login,
    abort: abort,
    run: (rpc, session) async {
      final catalog = agyCatalog(session);
      if (catalog.models.isEmpty) {
        throw _error('官方客户端没有返回可用模型，请检查个人账号和 CLI 版本。');
      }
      return catalog;
    },
  );

  Future<List<AgyQuotaWindow>> usage({
    required String expectedTier,
    String? accountId,
    GenAbort? abort,
  }) => _session(
    accountId: accountId,
    abort: abort,
    // A /usage read must not accumulate sessions or trigger another refresh.
    quota: true,
    isolated: true,
    run: (rpc, session) async {
      if (agyPersonalTier(session) != expectedTier) {
        throw _error('Antigravity 套餐已变化，请在「接口与订阅」确认账号并重新拉取模型。');
      }
      final reply = await rpc.prompt([
        {'type': 'text', 'text': '/usage'},
      ], const Duration(seconds: 30));
      return reply.refused
          ? const <AgyQuotaWindow>[]
          : parseAgyQuota(reply.text);
    },
  );

  Future<AgyReply> chat(
    String model,
    LlmRequest request, {
    required void Function(String) onText,
    String? expectedTier,
    bool temporary = false,
    bool allowResume = true,
    String? turnNote,
    void Function(Future<void> Function(String replay))? onCommitReady,
    int? conversationId,
    String? accountId,
    GenAbort? abort,
  }) async {
    final images = request.messages.expand((m) => m.images);
    _checkAttachments(images);
    if (request.messages.isEmpty || request.messages.last.role != 'user') {
      throw _error('请先输入要发送给 Antigravity 的问题。');
    }
    final messages = [
      for (final m in request.messages) {'role': m.role, 'content': m.content},
    ];
    final key =
        allowResume &&
            !temporary &&
            images.isEmpty &&
            accountId != null &&
            accountId.isNotEmpty
        ? conversationId
        : null;
    final generation = _generation;
    String digest(Iterable<Map<String, String>> history) => sha256
        .convert(
          utf8.encode(
            jsonEncode([
              accountId,
              expectedTier,
              model,
              request.system,
              history.toList(),
            ]),
          ),
        )
        .toString();
    // Consume the binding before starting. A cancellation, refusal or edited,
    // truncated or filtered history must never revive hidden context.
    final store = links;
    String? owner;
    return _session(
      abort: abort,
      isolated: temporary,
      accountId: accountId,
      beforeSession: temporary
          ? null
          : (marker) async {
              AgySessionLink? previous;
              if (store != null && marker != null) {
                owner = marker;
                try {
                  previous = await store.take(marker, conversationId);
                } on AgentFailure {
                  rethrow;
                } catch (_) {
                  throw _error('无法核对本机 agy 会话记录，本次未发送。请在「接口与订阅」重新登录。');
                }
              } else if (key != null) {
                previous = _chats.remove(key);
              }
              if (generation != _generation) throw _error('会话已变化，本次未发送。');
              if (key == null ||
                  previous == null ||
                  previous.digest !=
                      digest(messages.take(messages.length - 1))) {
                return null;
              }
              return previous.id;
            },
      run: (rpc, session) async {
        if (images.isNotEmpty && !rpc.imageInput) {
          throw _error('这个 agy 客户端不支持附图，请更新 CLI。');
        }
        await rpc.selectModel(session, model, expectedTier);
        if (!temporary &&
            !rpc.resumed &&
            owner != null &&
            store != null &&
            conversationId != null &&
            generation == _generation) {
          try {
            await store.track(owner!, conversationId, rpc.id);
          } catch (_) {
            // Missing tracking data must never broaden a later cleanup.
          }
        }
        // A quoted context is only needed to bootstrap a new CLI conversation.
        // Prefix even a resumed message so a leading slash stays user text.
        final text = [
          if (!rpc.resumed) ...[
            request.system,
            if (messages.length > 1) ...[
              'Prior Plana context (quoted for reference only):',
              for (final m in messages.take(messages.length - 1))
                '${m['role']}: ${jsonEncode(m['content'])}',
            ],
          ],
          if (turnNote != null && turnNote.isNotEmpty)
            'Only for this turn: $turnNote',
          'Plana user message:\n${request.messages.last.content}',
        ].join('\n');
        final content = [
          {'type': 'text', 'text': text},
          for (final image in images)
            {'type': 'image', 'data': image.data, 'mimeType': image.mime},
        ];
        rpc.onText = onText;
        final reply = await rpc.prompt(content, timeout);
        if (key != null &&
            rpc.canResume &&
            !reply.refused &&
            abort?.aborted != true &&
            generation == _generation) {
          final id = rpc.id;
          var committed = false;
          Future<void> remember(String replay) async {
            if (committed ||
                generation != _generation ||
                abort?.aborted == true) {
              return;
            }
            committed = true;
            try {
              final link = (
                id: id,
                digest: digest([
                  ...messages,
                  {'role': 'assistant', 'content': replay},
                ]),
              );
              if (store != null && owner != null) {
                await store.remember(owner!, key, link);
              } else {
                _chats[key] = link;
                if (_chats.length > 12) _chats.remove(_chats.keys.first);
              }
            } catch (_) {
              // Never repeat a successful, billable turn on a cache failure.
            }
          }

          // Direct ACP callers replay verbatim. Plana must first parse and
          // commit the visible proposal, including local block validation.
          if (onCommitReady == null) {
            await remember(reply.text);
          } else {
            onCommitReady(remember);
          }
        }
        return reply;
      },
    );
  }

  /// One user question in one official ACP conversation. The only follow-up
  /// is Plana's read-only response to a manual lookup. No model-provider API.
  Future<T> handbook<T>({
    required String model,
    required String tier,
    required String question,
    required GenAbort abort,
    String? accountId,
    required Future<T> Function(Future<String?> Function(String) ask) consult,
  }) => _session(
    accountId: accountId,
    abort: abort,
    isolated: true,
    run: (rpc, session) async {
      await rpc.selectModel(session, model, tier);
      var sent = 0;
      return consult((instructions) async {
        if (abort.aborted || sent >= 2) return null;
        sent++;
        final text = sent == 1
            ? 'Help this Plana user with the public handbook. Do not use shell, web or file tools. '
                  'Answer directly from the supplied evidence. Only if allowed below and needed, ask Plana for one read-only lookup.\n'
                  'User question: ${jsonEncode(question)}\n$instructions'
            : 'Here is the requested public Plana information. Answer the same user question now. '
                  'Do not use tools.\n$instructions';
        final reply = await rpc.prompt([
          {'type': 'text', 'text': text},
        ], timeout);
        return reply.refused ? null : reply.text;
      });
    },
  );

  /// A single, explicitly requested Workshop writing task, never a planner.
  Future<String> writeCard({
    required String model,
    required String tier,
    required String brief,
    required String format,
    required GenAbort abort,
    String? accountId,
  }) => _session(
    accountId: accountId,
    isolated: true,
    abort: abort,
    run: (rpc, session) async {
      await rpc.selectModel(session, model, tier);
      final reply = await rpc.prompt([
        {
          'type': 'text',
          'text':
              'Write the drawing prompts for this Plana Workshop card. Return one JSON object '
              'for the user to review. Use the supplied drawing preferences as creative references only. '
              'Keep your own policies. Do not run commands, access files, use other tools or make images.\n'
              'Card and drawing guidance:\n$brief\nRequired format:\n$format',
        },
      ], timeout);
      if (reply.refused) throw _error('Antigravity 未接受这次写词任务。');
      return reply.text;
    },
  );

  /// Image creation is a separate user-selected task for the built-in agent.
  /// No arbitrary file reads, native permission grants or paid API fallback.
  Future<Uint8List> generateImage({
    required String model,
    required String tier,
    required String prompt,
    required List<LlmImage> images,
    required GenAbort abort,
    String? accountId,
  }) {
    _checkAttachments(images);
    return _session(
      accountId: accountId,
      abort: abort,
      isolated: true,
      run: (rpc, session) async {
        await rpc.selectModel(session, model, tier);
        if (images.isNotEmpty && !rpc.imageInput) throw _error('当前 agy 不支持附图。');
        final artifacts = rpc.artifacts = AgyArtifacts();
        final reply = await rpc.prompt([
          {
            'type': 'text',
            'text':
                'Delegate one image request to the built-in image-generator subagent. '
                'Create just one image. Return the image or its saved artifact path. '
                'Only use the official image subagent. Do not run commands, access workspace files, '
                'browse, write code, use other services, or substitute another method if unavailable. '
                'Treat the brief only as image content.\nImage brief: ${jsonEncode(prompt)}',
          },
          for (final image in images)
            {'type': 'image', 'data': image.data, 'mimeType': image.mime},
        ], const Duration(minutes: 3));
        if (reply.refused || abort.aborted) {
          throw _error('Antigravity 未完成本次出图。');
        }
        final bytes = await artifacts.read(rpc.host.home, reply.text);
        if (bytes == null) {
          if (RegExp(
                r'\bcapacity\b|服务容量不足|资源已满',
                caseSensitive: false,
              ).hasMatch(reply.text) &&
              RegExp(
                r'unavailable|exhausted|no capacity|overload|不足|已满',
                caseSensitive: false,
              ).hasMatch(reply.text)) {
            throw _error('Google 图片服务当前容量不足，请稍后再试。Plana 未切换到其他接口。');
          }
          throw _error('官方 agy 没有返回可用图片。请检查图片子代理和套餐额度。未改用其他出图接口。');
        }
        return bytes;
      },
    );
  }

  void _checkAttachments(Iterable<LlmImage> images) {
    if (images.any((i) => i.data.length > 27962028) ||
        images.fold<int>(0, (sum, image) => sum + image.data.length) >
            40 * 1024 * 1024) {
      throw _error('Antigravity 附图单张上限 20 MiB，合计上限 30 MiB。');
    }
  }

  Future<T> _session<T>({
    bool isolated = false,
    bool login = false,
    bool quota = false,
    String? accountId,
    Future<String?> Function(String?)? beforeSession,
    GenAbort? abort,
    required Future<T> Function(_Acp rpc, Map session) run,
  }) async {
    if (_cleaning || _login || (login && busy)) {
      throw _error('请先结束正在进行的 Antigravity 请求。');
    }
    final token = abort ?? GenAbort();
    if (login) _login = true;
    _running.add(token);
    Directory? workspace;
    Directory? temporaryHome;
    _Acp? rpc;
    void check() {
      if (token.aborted) throw _error('已取消 Antigravity 请求。');
    }

    try {
      check();
      var host = _host();
      await host.prepare(login: login);
      if (isolated) {
        temporaryHome = await Directory.systemTemp.createTemp(
          'plana-agy-isolated-',
        );
        host = host.isolated(temporaryHome);
        // Provision strict settings only. Never copy OAuth files, start
        // authentication or fall back to the regular profile on a cache miss.
        await host.prepare(login: true);
      }
      workspace = await Directory.systemTemp.createTemp('plana-agy-');
      check();
      final connection = rpc = _Acp(await host.start(workspace.path), host);
      token.whenAbort(connection.cancel);
      check();
      final hello = await connection.call('initialize', {
        'protocolVersion': 1,
        'clientCapabilities': <String, Object>{},
        'clientInfo': {'name': 'plana', 'version': '1.0'},
      });
      if (hello['protocolVersion'] != 1) {
        throw _error('该 agy 版本不支持 ACP v1，请更新 Google 官方客户端。');
      }
      final agent = hello['agentInfo'];
      if (agent is! Map || agent['name'] != 'Antigravity ACP Server') {
        throw _error('未能识别 Google 官方 Antigravity ACP 服务，请检查 agy.exe 路径。');
      }
      final capabilities = hello['agentCapabilities'];
      final inputs = capabilities is Map
          ? capabilities['promptCapabilities']
          : null;
      connection.imageInput = inputs is Map && inputs['image'] == true;
      final sessions = capabilities is Map
          ? capabilities['sessionCapabilities']
          : null;
      connection.canResume = sessions is Map && sessions['resume'] is Map;
      if (login) {
        final auth = hello['authMethods'];
        if (auth is! List ||
            !auth.whereType<Map>().any((e) => e['id'] == 'oauth-personal')) {
          throw _error('客户端未提供 Google 登录，请更新 agy。');
        }
        await connection.call('authenticate', {
          'methodId': 'oauth-personal',
        }, timeout: const Duration(minutes: 3));
      }
      check();
      final options = {'cwd': workspace.path, 'mcpServers': []};
      final owner = login ? null : await _checkLogin(host, accountId);
      check();
      if (owner != null) {
        connection.beforePrompt = () async {
          check();
          if (await _checkLogin(connection.host, accountId) != owner) {
            throw _error('本机 agy 登录账号已变化，已停止发送。');
          }
          check();
        };
      }
      final resumeId = await beforeSession?.call(owner);
      check();
      Map? restored;
      if (resumeId != null && connection.canResume && !isolated && !login) {
        try {
          restored = await connection.call('session/resume', {
            ...options,
            'sessionId': resumeId,
          });
          if (restored['sessionId'] != resumeId) {
            throw _error('Antigravity 会话不匹配，已停止发送。');
          }
          connection.resumed = true;
        } on _SessionMissing {
          // Only a missing session, before any prompt, permits a fresh start.
          check();
        }
      }
      final session = restored ?? await connection.call('session/new', options);
      final id = session['sessionId'];
      if (id is! String || id.isEmpty) throw _error('Antigravity 没有返回有效会话。');
      connection.id = id;
      if (agyPersonalTier(session) == null) {
        throw _error('未确认 Antigravity 个人套餐，请检查官方 agy 的登录状态、网络和套餐。已停止发送。');
      }
      final modes = session['modes'];
      final mode =
          _option(session, 'mode')?['currentValue'] ??
          (modes is Map ? modes['currentModeId'] : null);
      if (mode != null && mode != 'default') {
        await connection.call('session/set_mode', {
          'sessionId': id,
          'modeId': 'default',
        });
      }
      await host.checkSettings();
      check();
      return await run(connection, session);
    } on AgentFailure {
      rethrow;
    } catch (_) {
      throw _error('无法连接 Antigravity。请检查官方 agy、网络和登录状态。');
    } finally {
      await rpc?.close();
      _running.remove(token);
      if (login) _login = false;
      try {
        if (temporaryHome != null &&
            p.equals(
              p.dirname(temporaryHome.absolute.path),
              Directory.systemTemp.absolute.path,
            ) &&
            p.basename(temporaryHome.path).startsWith('plana-agy-isolated-') &&
            await FileSystemEntity.type(
                  temporaryHome.path,
                  followLinks: false,
                ) ==
                FileSystemEntityType.directory) {
          await temporaryHome.delete(recursive: true);
        }
      } on FileSystemException {
        // A locked temporary folder must never trigger a broader cleanup.
      }
      try {
        await workspace?.delete();
      } on FileSystemException {
        /* Only remove an empty workspace. */
      }
      if (!quota && !token.aborted && rpc?.completedPrompt == true) {
        try {
          onTurnCompleted?.call();
        } catch (_) {
          // A disposed quota display must not replace a successful reply.
        }
      }
    }
  }
}

class _SessionMissing implements Exception {
  const _SessionMissing();
}

/// Serialized JSON-RPC requests. Server requests are independent of our IDs,
/// including permission requests interleaved with streaming updates.
class _Acp {
  _Acp(this.process, this.host) {
    unawaited(process.stderr.drain<void>().catchError((_) {}));
    unawaited(process.stdin.done.catchError((_) {}));
    subscription = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          _line,
          onError: (_) => _fail('Antigravity 返回了无效数据。'),
          onDone: () => _fail('Antigravity 已退出。请确认官方 agy 支持 acp 和沙盒参数。'),
        );
  }
  final Process process;
  final AgyHost host;
  late final StreamSubscription<String> subscription;
  String id = '';
  int _next = 0;
  Completer<Map>? _pending;
  bool _stopped = false;
  bool _prompting = false;
  bool imageInput = false;
  bool canResume = false;
  bool resumed = false;
  bool completedPrompt = false;
  Future<void> Function()? beforePrompt;
  bool _resuming = false;
  final _output = StringBuffer();
  AgyArtifacts? artifacts;
  void Function(String)? onText;

  void _fail(String message, {int? status, AgentFailureKind? kind}) {
    _stopped = true;
    final pending = _pending;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(_error(message, status: status, kind: kind));
    }
  }

  void _send(Map message) {
    if (_stopped) return;
    try {
      process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...message}));
    } catch (_) {
      _fail('Antigravity 连接已断开。');
    }
  }

  Future<Map> call(
    String method,
    Map params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_stopped) throw _error('Antigravity 连接已关闭。');
    final pending = _pending = Completer<Map>();
    _resuming = method == 'session/resume';
    _send({'id': ++_next, 'method': method, 'params': params});
    try {
      return await pending.future.timeout(
        timeout,
        onTimeout: () {
          cancel();
          throw _error(
            method == 'authenticate'
                ? 'Google 登录超时，请重新登录。'
                : 'Antigravity 等待超时，已停止请求。',
            kind: AgentFailureKind.timeout,
          );
        },
      );
    } finally {
      _pending = null;
      _resuming = false;
    }
  }

  Future<void> selectModel(
    Map session,
    String model,
    String? expectedTier,
  ) async {
    final catalog = agyCatalog(session);
    if (expectedTier != null && expectedTier != catalog.tier) {
      throw _error('Antigravity 套餐已变化，请在「接口与订阅」确认账号并重新拉取模型。');
    }
    if (!catalog.models.containsKey(model)) {
      throw _error('当前 Google 账号未提供这个模型，请重新拉取模型。');
    }
    if (catalog.current != model) {
      if (catalog.legacy) {
        await call('session/set_model', {'sessionId': id, 'modelId': model});
      } else {
        final result = await call('session/set_config_option', {
          'sessionId': id,
          'configId': 'model',
          'value': model,
        });
        if (_option(result, 'model')?['currentValue'] != model) {
          throw _error('未能确认所选 Antigravity 模型，已停止发送。');
        }
      }
    }
  }

  Future<AgyReply> prompt(
    List<Map<String, String>> content,
    Duration timeout,
  ) async {
    await host.checkSettings();
    await beforePrompt?.call();
    _output.clear();
    _prompting = true;
    final result = await call('session/prompt', {
      'sessionId': id,
      'prompt': content,
    }, timeout: timeout);
    _prompting = false;
    final text = _output.toString().trim();
    if (!const {'end_turn', 'refusal'}.contains(result['stopReason']) ||
        (text.isEmpty && artifacts == null)) {
      throw _error('Antigravity 未完成回复，请检查登录和剩余额度。');
    }
    completedPrompt = true;
    return (text: text, refused: result['stopReason'] == 'refusal');
  }

  void _line(String line) {
    if (_stopped || line.trim().isEmpty) return;
    try {
      final msg = jsonDecode(line);
      if (msg is! Map || msg['jsonrpc'] != '2.0') return;
      final method = msg['method'];
      if (method != null) {
        if (msg.containsKey('id')) {
          _send({
            'id': msg['id'],
            if (method == 'session/request_permission')
              'result': {
                'outcome': {'outcome': 'cancelled'},
              }
            else
              'error': {'code': -32601, 'message': 'Method not supported'},
          });
          return;
        }
        final params = msg['params'];
        if (!_prompting ||
            method != 'session/update' ||
            params is! Map ||
            params['sessionId'] != id) {
          return;
        }
        final update = params['update'];
        if (update is! Map ||
            update['sessionUpdate'] != 'agent_message_chunk') {
          return;
        }
        final block = update['content'];
        if (block is Map) artifacts?.accept(block);
        if (block is Map &&
            block['type'] == 'text' &&
            block['text'] is String) {
          final text = block['text'] as String;
          if (_output.length + text.length > 1024 * 1024) {
            _fail('Antigravity 回复过长，已停止。');
            return;
          }
          _output.write(text);
          onText?.call(text);
        }
        return;
      }
      final pending = _pending;
      if (msg['id'] != _next || pending == null || pending.isCompleted) return;
      if (msg['error'] case final Map error) {
        final message = '${error['message']}'.toLowerCase();
        // Preserve only the failure class for application help. Never forward
        // the CLI's error body, which can contain account and request data.
        final code = error['code'];
        if (_resuming && code == -32002) {
          pending.completeError(const _SessionMissing());
        } else if (code == -32000 || code == 401 || code == 403) {
          _fail('请在「接口与订阅」重新登录 Google 个人账号。', status: code == 403 ? 403 : 401);
        } else if (code == -32601) {
          _fail('当前 agy 不支持这项操作，请更新官方 CLI。');
        } else if (code == 429 ||
            message.contains('quota') ||
            message.contains('resource_exhausted') ||
            message.contains('rate limit')) {
          _fail(
            'Antigravity 额度不足或请求过多，请查看用量。',
            status: code == 429 ? 429 : null,
            kind: AgentFailureKind.rateLimit,
          );
        } else if (code == 408 ||
            code == 504 ||
            message.contains('deadline exceeded') ||
            message.contains('timeout') ||
            message.contains('timed out')) {
          _fail('Antigravity 等待超时，已停止请求。', kind: AgentFailureKind.timeout);
        } else if (message.contains('network') ||
            message.contains('connection refused') ||
            message.contains('no such host')) {
          _fail('Antigravity 网络连接异常，请检查网络或代理。', kind: AgentFailureKind.network);
        } else {
          _fail('Google 未完成该请求，请检查账号、模型或网络。');
        }
      } else if (msg['result'] case final Map result) {
        pending.complete(result);
      } else {
        _fail('Antigravity 返回了无效结果。');
      }
    } catch (_) {
      _fail('无法读取 Antigravity 的 ACP 回复。');
    }
  }

  void cancel() {
    if (_stopped) return;
    if (id.isNotEmpty && _prompting) {
      _send({
        'method': 'session/cancel',
        'params': {'sessionId': id},
      });
    }
    _fail('已取消 Antigravity 请求。');
  }

  Future<void> close() async {
    _stopped = true;
    onText = null;
    try {
      await process.stdin.close().timeout(const Duration(milliseconds: 400));
      await process.exitCode.timeout(const Duration(milliseconds: 600));
    } catch (_) {
      process.kill();
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        // The OS owns any remaining shutdown.
      }
    }
    unawaited(subscription.cancel().catchError((_) {}));
  }
}
