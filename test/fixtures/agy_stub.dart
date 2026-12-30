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
            if (scenario != 'legacy') 'sessionCapabilities': {'resume': {}},
          },
          'authMethods': [
            if (scenario != 'api') {'id': 'oauth-personal'},
            {'id': 'gemini-api-key'},
          ],
        });
      case 'authenticate':
        result({});
      case 'session/new':
      case 'session/resume':
        if (msg['method'] == 'session/resume' && scenario == 'missing') {
          error(-32002);
          continue;
        }
        if (scenario == 'unauthorized') {
          error(-32000);
          continue;
        }
        result({
          'sessionId': scenario == 'wrong' ? 'other' : 'current',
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
        final message = params['prompt'][0]['text'] as String;
        if (message.startsWith('Delegate one image')) {
          const data =
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
          if (scenario == 'inline') {
            send({
              'method': 'session/update',
              'params': {
                'sessionId': 'current',
                'update': {
                  'sessionUpdate': 'agent_message_chunk',
                  'content': {
                    'type': 'image',
                    'data': data,
                    'mimeType': 'image/png',
                  },
                },
              },
            });
          } else if (scenario == 'artifact') {
            final file = File(
              '${args[2]}/.gemini/antigravity-cli/brain/current/blue.png',
            );
            file.parent.createSync(recursive: true);
            file.writeAsBytesSync(base64Decode(data));
            chunk('Created blue.png');
          } else if (scenario == 'capacity') {
            chunk('Image unavailable: no capacity');
          } else {
            chunk('See ${args[0]}.png');
          }
        } else if (message.startsWith('Help this Plana user') &&
            !message.contains('这是最后一次请求')) {
          chunk(
            scenario == 'miss'
                ? '{"name":"search_manual","arguments":{"query":"假想星际航行器"}}'
                : '{"name":"search_manual","arguments":{"query":"图片比对"}}',
          );
        } else if (message.startsWith('Here is the requested public') ||
            message.startsWith('Help this Plana user')) {
          chunk('{"sources":[1],"answer":"图片比对能让你并排查看两张原图。"}');
        } else if (message.startsWith('Write the drawing prompts')) {
          chunk('{"prompt":"blue sky"}');
        } else if (message == '/usage') {
          chunk('### Session\n- Context: 0 / 1048576 tokens (0%)\n');
          chunk(
            '### Quota\n- **Gemini Models**\n  - Weekly Limit Remaining: 60% (resets 2027-01-06 10:47 CST)',
          );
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
          if (scenario == 'padded') {
            chunk(
              '\n```nai_draw\n{\n  "negative": "blur", "characters": [],\n  "positive": "sky"\n}\n```',
            );
          }
          if (scenario == 'hidden') chunk('<Think>not replayed</Think>');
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
