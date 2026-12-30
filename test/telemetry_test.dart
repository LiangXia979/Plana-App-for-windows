import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show FrameTiming;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/app_info.dart';
import 'package:plana_app/core/platform/diagnostic_service.dart';
import 'package:plana_app/features/assistant/assistant_feedback.dart';
import 'package:plana_app/core/platform/telemetry.dart';
import 'package:plana_app/features/profile/widgets/telemetry_settings.dart';
import 'package:plana_app/l10n/l10n.dart';

class _Upload implements TelemetryUpload {
  _Upload(this.post);
  final Future<bool> Function(String payload) post;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;

  @override
  Future<bool> send(String body) => post(body);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const crash = TelemetryKind.crash;
  const performance = TelemetryKind.performance;
  const help = TelemetryKind.help;
  const startup = Duration(milliseconds: 1200);
  late Directory profile;
  late Telemetry telemetry;
  late List<Map<String, dynamic>> requests;
  late bool drawing;
  late int clients;

  Telemetry create() {
    final service = Telemetry(
      createUpload: () {
        clients++;
        return _Upload((body) async {
          requests.add(jsonDecode(body) as Map<String, dynamic>);
          return true;
        });
      },
    );
    addTearDown(service.dispose);
    return service;
  }

  setUp(() async {
    profile = await Directory.systemTemp.createTemp('plana-telemetry-test');
    requests = [];
    clients = 0;
    drawing = false;
    telemetry = create();
    await telemetry.initialize(profile, startup: startup, busy: () => drawing);
  });
  tearDown(() => profile.delete(recursive: true));

  test('fresh profile is completely opt-in, even with local logs', () async {
    await File('${profile.path}/crash-dump.preference').writeAsString('1');
    await File('${profile.path}/diagnostics.enabled').writeAsString('1');
    final service = create();
    await service.initialize(profile, startup: startup);
    expect(TelemetryKind.values.any(service.enabled), isFalse);
    service.frameworkError(unhandled: true);
    expect(service.beginHelp(), isNull);
    await service.flush();
    expect(service.preview, isEmpty);
    expect(clients, 0);
    expect(await Directory('${profile.path}/telemetry-v1').exists(), isFalse);
  });

  test(
    'build and counts only, skip drawing and count a completed turn once',
    () async {
      await telemetry.setEnabled(help, true);
      final sample = telemetry.beginHelp()!;
      sample.finish(
        QueryOutcome.partial,
        assisted: true,
        fault: QueryFault.timeout,
      );
      sample.finish(QueryOutcome.hit, assisted: true);
      telemetry.frameworkError(unhandled: true);
      drawing = true;
      await telemetry.flush();
      expect(clients, 0);
      final preview = telemetry.preview.single;
      drawing = false;
      await telemetry.flush();
      expect(requests.single, {
        'v': 1,
        'build': int.parse(kAppBuild),
        'kind': 'help',
        'counts': {'assist_partial': 1, 'err_timeout': 1, 't_lt1s': 1},
      });
      expect(jsonEncode(requests.single), preview);
      expect(telemetry.preview, isEmpty);
    },
  );

  test(
    'opt-out clears just that category, including old in-flight samples',
    () async {
      await telemetry.setEnabled(crash, true);
      await telemetry.setEnabled(help, true);
      final sample = telemetry.beginHelp()!;
      telemetry.beginHelp()!.finish(QueryOutcome.miss, assisted: false);
      telemetry.frameworkError(unhandled: false);
      await telemetry.setEnabled(help, false);
      await telemetry.setEnabled(help, true);
      sample.finish(QueryOutcome.hit, assisted: true);
      await telemetry.flush();
      expect(requests.single['counts'], {'flutter': 1});
      expect(telemetry.enabled(performance), isFalse);
      await telemetry.setEnabled(crash, false);
      expect(
        await File('${profile.path}/telemetry-v1/crash').exists(),
        isFalse,
      );
    },
  );

  test(
    'crash from previous build consumed once and startup only after opt-in',
    () async {
      await telemetry.setEnabled(crash, true);
      await telemetry.setEnabled(performance, true);
      expect(telemetry.preview, isEmpty);
      final file = File('${profile.path}/telemetry-v1/crash');
      await file.writeAsString('A:v1:45');
      final next = create();
      await next.initialize(profile, startup: startup);
      await next.flush();
      expect(requests.first['build'], 45);
      expect(requests.first['counts'], {'access': 1});
      expect(requests.last['counts'], {'start_lt3s': 1});
      final third = create();
      await third.initialize(profile, startup: startup);
      expect(third.preview.single, contains('performance'));
      expect(await file.readAsString(), '1:v1:$kAppBuild');
    },
  );

  test(
    'invalid markers never grant consent and external revoke is checked before POST',
    () async {
      await telemetry.setEnabled(help, true);
      telemetry.beginHelp()!.finish(QueryOutcome.hit, assisted: false);
      await File('${profile.path}/telemetry-v1/help').writeAsString('????');
      await File('${profile.path}/telemetry-v1/crash').writeAsString('A:v1:x');
      await telemetry.flush();
      expect(clients, 0);
      expect(telemetry.enabled(help), isFalse);
      final next = create();
      await next.initialize(profile, startup: startup);
      expect(TelemetryKind.values.any(next.enabled), isFalse);
    },
  );

  test(
    'unreadable consent drops only its own batch and does not block other kinds',
    () async {
      await telemetry.setEnabled(help, true);
      await telemetry.setEnabled(crash, true);
      telemetry.beginHelp()!.finish(QueryOutcome.hit, assisted: false);
      telemetry.frameworkError(unhandled: true);
      await File('${profile.path}/telemetry-v1/help').writeAsBytes([0xff]);
      await telemetry.flush();
      expect(telemetry.enabled(help), isFalse);
      expect(telemetry.beginHelp(), isNull);
      expect(telemetry.enabled(crash), isTrue);
      expect(telemetry.preview, isEmpty);
      expect(requests.single['kind'], 'crash');
      expect(requests.single['counts'], {'unhandled': 1});
    },
  );

  test(
    'an opt-out closes the current upload, network failures stay isolated',
    () async {
      final started = Completer<void>();
      final pending = Completer<bool>();
      final upload = _Upload((_) {
        started.complete();
        return pending.future;
      });
      final service = Telemetry(createUpload: () => upload);
      addTearDown(service.dispose);
      await service.initialize(profile, startup: startup);
      await service.setEnabled(crash, true);
      service.frameworkError(unhandled: true);
      final flush = service.flush();
      await started.future;
      await service.setEnabled(crash, false);
      expect(upload.cancelled, true);
      pending.completeError(const SocketException('sensitive'));
      await flush;
      expect(service.preview, isEmpty);
    },
  );

  test(
    'frame counts cover build and raster stalls and stop on opt-out',
    () async {
      FrameTiming timing(int build, int raster) => FrameTiming(
        vsyncStart: 0,
        buildStart: 0,
        buildFinish: build,
        rasterStart: build,
        rasterFinish: build + raster,
        rasterFinishWallTime: build + raster,
      );
      await telemetry.setEnabled(performance, true);
      final dispatcher = WidgetsBinding.instance.platformDispatcher;
      dispatcher.onReportTimings!([
        timing(120, 120),
        timing(18000, 1),
        timing(1, 100000),
      ]);
      await telemetry.flush();
      expect(requests.single['counts'], {
        'frame_ok': 1,
        'frame_slow': 1,
        'frame_stall': 1,
      });
      await telemetry.setEnabled(performance, false);
      dispatcher.onReportTimings?.call([timing(200000, 1)]);
      expect(telemetry.preview, isEmpty);
    },
  );

  test(
    'feedback and telemetry share one compiled HTTPS host and never redirect',
    () async {
      expect(diagnosticOrigin, 'https://$diagnosticHost');
      expect(healthUrl, '$diagnosticOrigin/health');
      expect(Telemetry.endpoint, '$diagnosticOrigin/v1/telemetry');
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final client = _Client();
      final result = await HttpOverrides.runZoned(
        () => c.read(sendFeedbackProvider)(
          const AssistantFeedback(reason: FeedbackReason.steps, help: true),
        ),
        createHttpClient: (_) => client,
      );
      expect(result, FeedbackStatus.unknown);
      expect(client.uri.toString(), '$diagnosticOrigin/v1/feedback');
      expect(client.request.followRedirects, isFalse);
      expect(client.closed, isTrue);
      expect(
        (jsonDecode(utf8.decode(client.request.bytes)) as Map).keys,
        unorderedEquals(['v', 'build', 'reason', 'source']),
      );
    },
  );

  test(
    'manual feedback never retries uncertain or rejected submissions',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final send = container.read(sendFeedbackProvider);
      const sample = AssistantFeedback(
        reason: FeedbackReason.steps,
        help: true,
        note: '模拟说明',
        question: '删改后的问题',
        answer: '删改后的回答',
      );
      for (final response in {
        204: FeedbackStatus.sent,
        400: FeedbackStatus.rejected,
        413: FeedbackStatus.rejected,
        415: FeedbackStatus.rejected,
        429: FeedbackStatus.limited,
        503: FeedbackStatus.unknown,
        0: FeedbackStatus.unknown,
      }.entries) {
        final client = _Client();
        client.request.status = response.key;
        final result = await HttpOverrides.runZoned(
          () => send(sample),
          createHttpClient: (_) => client,
        );
        expect(result, response.value);
        expect(client.posts, 1);
        expect(client.closed, isTrue);
        expect(client.request.followRedirects, isFalse);
        expect(client.request.contentLength, client.request.bytes.length);
        expect(jsonDecode(utf8.decode(client.request.bytes)), sample.toJson());
      }
      expect(telemetry.preview, isEmpty);
      expect(TelemetryKind.values.any(telemetry.enabled), isFalse);
    },
  );

  test('wire format is fixed, isolated and never follows a redirect', () async {
    final client = _Client();
    final real = Telemetry();
    addTearDown(real.dispose);
    await real.initialize(profile, startup: startup);
    await real.setEnabled(help, true);
    real.beginHelp()!.finish(QueryOutcome.clarify, assisted: false);
    final expected = real.preview.single;
    await HttpOverrides.runZoned(real.flush, createHttpClient: (_) => client);
    expect(client.uri?.toString(), Telemetry.endpoint);
    expect(client.userAgent, 'Plana-Windows');
    expect(client.closed, isTrue);
    expect(client.request.followRedirects, isFalse);
    expect(client.request.persistentConnection, isFalse);
    expect(client.request.headers.contentType?.mimeType, 'application/json');
    expect(client.request.contentLength, utf8.encode(expected).length);
    expect(utf8.decode(client.request.bytes), expected);
    expect(real.preview, isEmpty);
  });

  testWidgets(
    'three off switches and readable privacy disclosure without posting',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [telemetryProvider.overrideWithValue(telemetry)],
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(child: TelemetrySettings()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Switch>(find.byType(Switch)).map((w) => w.value),
        [false, false, false],
      );
      await tester.tap(find.text('查看发送内容'));
      await tester.pumpAndSettle();
      expect(find.text(Telemetry.endpoint), findsOneWidget);
      expect(find.textContaining('暂无待发送数据'), findsOneWidget);
      expect(clients, 0);
    },
  );
}

class _Client extends Fake implements HttpClient {
  @override
  String? userAgent;
  @override
  Duration? connectionTimeout;
  Uri? uri;
  int posts = 0;
  bool closed = false;
  final request = _Request();

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    posts++;
    uri = url;
    return request;
  }

  @override
  void close({bool force = false}) => closed = force;
}

class _Request extends Fake implements HttpClientRequest {
  int status = 302;
  @override
  bool followRedirects = true;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;
  @override
  final headers = _Headers();
  List<int> bytes = [];
  @override
  void add(List<int> data) => bytes.addAll(data);
  @override
  Future<HttpClientResponse> close() async {
    if (status == 0) throw const SocketException('lost after submit');
    return _Response(status);
  }
}

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;
}

class _Response extends Fake implements HttpClientResponse {
  _Response(this.statusCode);
  @override
  final int statusCode;
}
