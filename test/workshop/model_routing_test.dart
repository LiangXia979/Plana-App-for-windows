import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/custom_endpoint.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';

class _Endpoints extends CustomEndpointsNotifier {
  _Endpoints(this.endpoints);
  final List<CustomEndpoint> endpoints;
  @override
  Future<List<CustomEndpoint>> build() async => endpoints;
}

class _Settings extends AssistantSettingsNotifier {
  @override
  Future<AssistantSettings> build() async =>
      const AssistantSettings(stream: true);
}

void main() {
  test(
    'separate planner and writer hit their selected HTTP endpoints',
    () async {
      final routes = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join());
        routes.add(
          '${request.uri.path}:${data['model']}:${data['stream'] ?? false}',
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {'role': 'assistant', 'content': '{"ok":true}'},
              },
            ],
          }),
        );
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));
      final stores = AppStores.ephemeral();
      final endpoints = [
        for (final id in ['planner', 'writer'])
          CustomEndpoint(
            id: id,
            name: id,
            format: AgentApiFormat.openai,
            baseUrl: 'http://127.0.0.1:${server.port}/$id',
            apiKey: 'local-test',
            model: 'model-$id',
          ),
      ];
      final c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          customEndpointsProvider.overrideWith(() => _Endpoints(endpoints)),
          assistantSettingsProvider.overrideWith(_Settings.new),
        ],
      );
      addTearDown(c.dispose);
      final w = c.read(ideaWorkspaceProvider);
      for (final (role, stream) in [
        ('planner', false),
        ('planner', true),
        ('writer', false),
      ]) {
        final result = await w.completeModel!({
          'stage': role,
          'stream': stream,
          'model': customModelKey(role, 'model-$role'),
          'instruction': 'return data',
          'input': {},
          'schema': {},
        });
        expect(result, '{"ok":true}');
      }
      expect(routes, [
        '/planner/chat/completions:model-planner:false',
        '/planner/chat/completions:model-planner:true',
        '/writer/chat/completions:model-writer:true',
      ]);
    },
  );
}
