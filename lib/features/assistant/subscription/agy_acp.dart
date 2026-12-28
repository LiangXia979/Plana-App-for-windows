import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/net/gen_abort.dart';
import '../domain/agent_event.dart';
import '../llm/llm_provider.dart';

AgentFailure _error(String message) => AgentFailure(message, retryable: false);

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

/// One ACP process per command. No background daemon, HTTP fallback, model
/// retries or shared model sessions. The CLI may retain its own transcript.
class AgyClient {
  AgyClient({
    AgyHost Function()? host,
    this.timeout = const Duration(seconds: 120),
  }) : _host = host ?? AgyHost.windows;
  final AgyHost Function() _host;
  final Duration timeout;
  final _running = <GenAbort>{};
  bool _login = false;

  void cancelAll() {
    for (final token in _running.toList()) {
      token.abort();
    }
  }

  Future<AgyCatalog> catalog({bool login = false, GenAbort? abort}) => _session(
    login: login,
    abort: abort,
    run: (rpc, session) async {
      final catalog = agyCatalog(session);
      if (catalog.models.isEmpty) {
        throw _error('官方客户端没有返回可用模型，请检查个人账号和 CLI 版本。');
      }
      return catalog;
    },
  );

  Future<String> usage({GenAbort? abort}) => _session(
    abort: abort,
    run: (rpc, session) async {
      final reply = await rpc.prompt([
        {'type': 'text', 'text': '/usage'},
      ], const Duration(seconds: 30));
      return reply.text;
    },
  );

  Future<AgyReply> chat(
    String model,
    LlmRequest request, {
    required void Function(String) onText,
    String? expectedTier,
    GenAbort? abort,
  }) async {
    final images = request.messages.expand((m) => m.images);
    if (images.fold<int>(0, (sum, image) => sum + image.data.length) >
        40 * 1024 * 1024) {
      throw _error('附图合计超过 Antigravity 的 30 MiB 限制，请减少图片数量。');
    }
    return _session(
      abort: abort,
      run: (rpc, session) async {
        if (images.isNotEmpty && !rpc.imageInput) {
          throw _error('这个 agy 客户端不支持附图，请更新 CLI。');
        }
        final catalog = agyCatalog(session);
        if (expectedTier != null && expectedTier != catalog.tier) {
          throw _error('Antigravity 套餐已变化，请在「接口与订阅」确认账号并重新拉取模型。');
        }
        if (!catalog.models.containsKey(model)) {
          throw _error('当前 Google 账号未提供这个模型，请重新拉取模型。');
        }
        if (catalog.current != model) {
          if (catalog.legacy) {
            await rpc.call('session/set_model', {
              'sessionId': rpc.id,
              'modelId': model,
            });
          } else {
            final result = await rpc.call('session/set_config_option', {
              'sessionId': rpc.id,
              'configId': 'model',
              'value': model,
            });
            if (_option(result, 'model')?['currentValue'] != model) {
              throw _error('未能确认所选 Antigravity 模型，已停止发送。');
            }
          }
        }
        final content = [
          {
            'type': 'text',
            'text':
                '${request.system}\n\nPlana conversation (JSON, respond to the last user message only)\n${jsonEncode([
                  for (final m in request.messages) {'role': m.role, 'content': m.content},
                ])}',
          },
          for (final image in images)
            {'type': 'image', 'data': image.data, 'mimeType': image.mime},
        ];
        rpc.onText = onText;
        return rpc.prompt(content, timeout);
      },
    );
  }

  Future<T> _session<T>({
    bool login = false,
    GenAbort? abort,
    required Future<T> Function(_Acp rpc, Map session) run,
  }) async {
    if (_login || (login && _running.isNotEmpty)) {
      throw _error('请先结束正在进行的 Antigravity 请求。');
    }
    final token = abort ?? GenAbort();
    if (login) _login = true;
    _running.add(token);
    Directory? workspace;
    _Acp? rpc;
    void check() {
      if (token.aborted) throw _error('已取消 Antigravity 请求。');
    }

    try {
      check();
      final host = _host();
      await host.prepare(login: login);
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
      final session = await connection.call('session/new', {
        'cwd': workspace.path,
        'mcpServers': [],
      });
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
        await workspace?.delete();
      } on FileSystemException {
        /* Only remove an empty workspace. */
      }
    }
  }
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
  final _output = StringBuffer();
  void Function(String)? onText;

  void _fail(String message) {
    _stopped = true;
    final pending = _pending;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(_error(message));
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
          );
        },
      );
    } finally {
      _pending = null;
    }
  }

  Future<AgyReply> prompt(
    List<Map<String, String>> content,
    Duration timeout,
  ) async {
    await host.checkSettings();
    _prompting = true;
    final result = await call('session/prompt', {
      'sessionId': id,
      'prompt': content,
    }, timeout: timeout);
    _prompting = false;
    final text = _output.toString().trim();
    if (!const {'end_turn', 'refusal'}.contains(result['stopReason']) ||
        text.isEmpty) {
      throw _error('Antigravity 未完成回复，请检查登录和剩余额度。');
    }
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
        _fail(switch (error['code']) {
          -32000 => '请在「接口与订阅」重新登录 Google 个人账号。',
          429 => 'Antigravity 额度不足或请求过多，请查看用量。',
          -32601 => '当前 agy 不支持这项操作，请更新官方 CLI。',
          _
              when message.contains('quota') ||
                  message.contains('resource_exhausted') ||
                  message.contains('rate limit') =>
            'Antigravity 额度不足或请求过多，请查看用量。',
          _ => 'Google 未完成该请求，请检查账号、模型或网络。',
        });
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
    }
    unawaited(subscription.cancel().catchError((_) {}));
  }
}
