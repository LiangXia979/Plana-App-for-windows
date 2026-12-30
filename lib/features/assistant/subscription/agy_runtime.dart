import 'dart:async';

import '../../../core/net/gen_abort.dart';
import '../agent_trace.dart';
import '../custom_endpoint.dart';
import '../domain/agent_event.dart';
import '../domain/agent_result.dart';
import '../domain/turn_request.dart';
import '../protocol/reply_parser.dart';
import '../runtime/agent_runtime.dart';
import 'agy_account.dart';
import 'agy_acp.dart';
import 'plan_runtime.dart';

/// A routing marker only. No URL, API key or Google OAuth token enters Plana.
class AgyEndpoint extends CustomEndpoint implements SubscriptionEndpoint {
  AgyEndpoint(this.client, AgyChoice choice, this.allowed, {this.tier})
    : super(
        id: choice.client,
        name: agyTitle,
        format: AgentApiFormat.google,
        baseUrl: '',
        apiKey: '',
        model: choice.model,
      );
  final AgyClient client;
  final String? tier;
  final bool Function() allowed;
}

/// Scoped to this result, so a cancelled or superseded turn cannot commit
/// a handle to another chat. Only the controller knows the final replay text.
class AgyDone extends AgentDone {
  const AgyDone(super.result, this.commit);
  final Future<void> Function(String replay) commit;
}

class AgyRuntime implements AgentRuntime {
  AgyRuntime(this.endpoint);
  final AgyEndpoint endpoint;

  @override
  String get route => AgentTrace.routeAgy;

  @override
  Stream<AgentEvent> run(
    AgentTurnRequest request, {
    AgentTrace? trace,
    GenAbort? abort,
  }) {
    final cancel = GenAbort();
    abort?.whenAbort(cancel.abort);
    late final StreamController<AgentEvent> stream;
    Future<void> respond() async {
      try {
        if (cancel.aborted) return;
        final prepared = await prepareSubscriptionTurn(
          request,
          trace: trace,
          antigravity: true,
        );
        if (cancel.aborted) return;
        if (!endpoint.allowed()) {
          throw AgentFailure(agyUnavailable, retryable: false);
        }
        final live = StringBuffer();
        Future<void> Function(String)? commit;
        final reply = await endpoint.client.chat(
          endpoint.model,
          prepared.request,
          abort: cancel,
          expectedTier: endpoint.tier,
          temporary: request.temporary,
          turnNote: request.turnNote,
          onCommitReady: (save) => commit = save,
          conversationId: request.conversationId,
          allowResume:
              request.canvas == null &&
              prepared.request.messages.last.content == request.userText,
          accountId: endpoint.id,
          onText: (delta) {
            if (!request.stream || cancel.aborted) return;
            live.write(delta);
            stream.add(liveDeltaOf((text: live.toString(), reasoning: '')));
          },
        );
        if (cancel.aborted) return;
        final done = reply.refused
            ? AgentDone(AgentResult(replyText: reply.text))
            : prepared.finish(reply.text);
        final save = commit;
        if (save != null &&
            !reply.refused &&
            canReplayReply(
              reply.text,
              done.result.replyText,
              hasDraw: done.result.hasDraw,
            )) {
          stream.add(AgyDone(done.result, save));
        } else {
          stream.add(done);
        }
      } on OutputFailure catch (e) {
        stream.addError(
          AgentFailure('绘图方案的格式不完整。${e.instruction}', retryable: false),
        );
      } catch (e) {
        if (abort?.aborted != true) {
          stream.addError(
            e is AgentFailure
                ? e
                : AgentFailure('Antigravity 回复失败，请检查订阅连接。', retryable: false),
          );
        }
      } finally {
        unawaited(stream.close());
      }
    }

    stream = StreamController<AgentEvent>(
      onListen: respond,
      onCancel: cancel.abort,
    );
    return stream.stream;
  }
}
