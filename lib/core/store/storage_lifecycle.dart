import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';

import '../util/runtime_diagnostics.dart';
import 'app_stores.dart';

final _groups = Expando<_StorageLifecycle>();

/// Each editor owns only its draft hook. One observer per store commits every
/// draft before flushing the shared queues and asking whether to exit.
StorageLifecycleRegistration createStorageLifecycleListener(
  AppStores stores, {
  VoidCallback? beforeFlush,
  Future<bool> Function()? beforeExit,
}) {
  final group = _groups[stores] ??= _StorageLifecycle(stores);
  final hook = StorageLifecycleRegistration._(group, beforeFlush, beforeExit);
  group.hooks.add(hook);
  return hook;
}

class StorageLifecycleRegistration {
  StorageLifecycleRegistration._(
    this._group,
    this._beforeFlush,
    this._beforeExit,
  );
  final _StorageLifecycle _group;
  final VoidCallback? _beforeFlush;
  final Future<bool> Function()? _beforeExit;

  void dispose() {
    if (_group.hooks.remove(this) && _group.hooks.isEmpty) {
      _group.listener.dispose();
      _groups[_group.stores] = null;
    }
  }
}

class _StorageLifecycle {
  _StorageLifecycle(this.stores) {
    listener = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused) {
          _commitDrafts();
          stores.flushNow();
        }
      },
      onExitRequested: () =>
          _pending ??= _exitRequest().whenComplete(() => _pending = null),
    );
  }

  final AppStores stores;
  final hooks = <StorageLifecycleRegistration>{};
  late final AppLifecycleListener listener;
  Future<AppExitResponse>? _pending;

  void _commitDrafts() {
    (Object, StackTrace)? failure;
    for (final hook in hooks.toList()) {
      try {
        if (hooks.contains(hook)) hook._beforeFlush?.call();
      } catch (error, stack) {
        // One failed editor must not prevent its siblings committing drafts.
        failure ??= (error, stack);
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
  }

  Future<AppExitResponse> _exitRequest() async {
    var exiting = false;
    stores.desktopOutput.beginExit();
    try {
      _commitDrafts();
      await stores.flushForExit();
      for (final hook in hooks.toList()) {
        final confirm = hook._beforeExit;
        if (confirm != null && hooks.contains(hook) && !await confirm()) {
          RuntimeDiagnostics.current?.event('exit-storage-cancelled');
          return AppExitResponse.cancel;
        }
      }
      RuntimeDiagnostics.current?.event('exit-storage-flushed');
      exiting = true;
      return AppExitResponse.exit;
    } catch (error, stack) {
      RuntimeDiagnostics.current?.error('exit-storage-failed', error, stack);
      stores.reportSaveError('保存未完成，应用已保留打开，请检查磁盘后重试');
      return AppExitResponse.cancel;
    } finally {
      stores.desktopOutput.finishExit(exiting: exiting);
    }
  }
}
