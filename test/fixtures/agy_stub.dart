import 'dart:convert';
import 'dart:io';

/// Deterministic ACP peer running in its own process, with no network or login.
Future<void> main(List<String> args) async {
  final file = File(args[0]);
  final scenario = args[1];
  void send(Map frame) =>
      stdout.writeln(jsonEncode({'jsonrpc': '2.0', ...frame}));
  void chunk(
    String text, {
    String type = 'agent_message_chunk',
    String id = 'current',
  }) => send({
    'method': 'session/update',
    'params': {
      'sessionId': id,
      'update': {
        'sessionUpdate': type,
        'content': {'type': 'text', 'text': text},
      },
    },
  });
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    file.writeAsStringSync('$line\n', mode: FileMode.append);
    final msg = jsonDecode(line);
    final params = msg['params'];
    void result(Map data) => send({'id': msg['id'], 'result': data});
    void error(int code) => send({
      'id': msg['id'],
      'error': {'code': code, 'message': 'secret_from_server'},
    });
    switch (msg['method']) {
      case 'initialize':
        result({
          'protocolVersion': 1,
          'agentInfo': {'name': 'Antigravity ACP Server', 'version': 'fixture'},
          'agentCapabilities': {
            'promptCapabilities': {'image': scenario != 'text'},
          },
          'authMethods': [
            if (scenario != 'api') {'id': 'oauth-personal'},
            {'id': 'gemini-api-key'},
          ],
        });
      case 'authenticate':
        result({});
      case 'session/new':
        if (scenario == 'unauthorized') {
          error(-32000);
          continue;
        }
        result({
          'sessionId': 'current',
          if (scenario != 'unknown')
            '_meta': {
              'antigravity': {
                'tier': {
                  'name': scenario == 'team' ? 'Gemini Team' : 'Google AI Pro',
                },
              },
            },
          'configOptions': [
            {'id': 'mode', 'currentValue': 'auto'},
            {
              'id': 'model',
              'currentValue': 'fast',
              'options': [
                {
                  'group': 'g',
                  'options': [
                    {'value': 'fast', 'name': 'Fast'},
                    {'value': 'vision/1', 'name': 'Vision'},
                  ],
                },
              ],
            },
          ],
        });
      case 'session/set_mode':
        result({});
      case 'session/set_config_option':
        result({
          'configOptions': [
            {
              'id': 'model',
              'currentValue': scenario == 'wrong' ? 'fast' : params['value'],
            },
          ],
        });
      case 'session/prompt':
        if (scenario == 'quota') {
          error(429);
          continue;
        }
        if (scenario == 'exit') return;
        if (params['prompt'][0]['text'] == '/usage') {
          chunk('Remaining 60%');
        } else {
          send({
            'method': 'session/request_permission',
            'id': 90,
            'params': {},
          });
          send({'method': 'fs/read_text_file', 'id': 91, 'params': {}});
          chunk('do not show', type: 'agent_thought_chunk');
          chunk('wrong session', id: 'other');
          chunk('你好');
          if (scenario == 'hang') continue;
          chunk('，Plana');
          if (scenario == 'draw' || scenario == 'refuse') {
            chunk(
              '\n```nai_draw\n{"positive":"sky","negative":"blur","characters":[]}\n```',
            );
          }
        }
        result({'stopReason': scenario == 'refuse' ? 'refusal' : 'end_turn'});
      case 'session/cancel':
        return;
    }
  }
}
