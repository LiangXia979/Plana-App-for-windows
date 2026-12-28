import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

typedef DirectoryProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      ProcessStartMode mode,
    });

final desktopDirectoryLauncherProvider = Provider<DesktopDirectoryLauncher>(
  (ref) => DesktopDirectoryLauncher(),
);

class DesktopDirectoryLauncher {
  static const _explorer = MethodChannel('plana/explorer');

  DesktopDirectoryLauncher({DirectoryProcessStarter? startProcess})
    : _startProcess = startProcess ?? Process.start;

  final DirectoryProcessStarter _startProcess;

  Future<void> open(
    Directory directory, {
    required bool Function() isCurrent,
  }) async {
    final root = Directory(p.normalize(p.absolute(directory.path)));
    // Use async filesystem calls: an unavailable drive must not block the UI.
    await _checkDirectory(root);
    if (!isCurrent()) return;
    await root.create(recursive: true);
    await _checkDirectory(root);
    if (!isCurrent()) return;
    await _explore(root);
  }

  /// Unlike opening an album folder, locating a work must create nothing.
  Future<void> reveal(File file, {required bool Function() isCurrent}) async {
    final original = File(p.normalize(p.absolute(file.path)));
    await _checkOriginal(original);
    if (!isCurrent()) return;
    if (Platform.isWindows) {
      // /select alone can leave the selection outside the viewport after
      // Explorer finishes sorting a large folder. The runner also checks the
      // active view after opening. Only fall back if no window was opened.
      try {
        final opened = await _explorer.invokeMethod<bool>(
          'revealFile',
          original.path,
        );
        if (opened == true) return;
      } on MissingPluginException {
        // Older Windows runners still support the command-line operation.
      }
      if (!isCurrent()) return;
      await _checkOriginal(original);
    }
    if (!isCurrent()) return;
    await _explore(original.parent, select: original);
  }

  Future<void> _checkOriginal(File file) async {
    await _checkDirectory(file.parent);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException('作品原文件不可用', file.path);
    }
  }

  Future<void> _explore(Directory root, {File? select}) async {
    if (Platform.isWindows) {
      final windows =
          Platform.environment['SystemRoot'] ?? Platform.environment['WINDIR'];
      if (windows == null || !p.isAbsolute(windows)) {
        throw const FileSystemException('无法定位 Windows 资源管理器');
      }
      // url_launcher calls ShellExecuteW on the platform thread. Explorer can
      // stall that call (e.g. while negotiating with an existing shell window).
      // Launch the system executable directly, without a shell command or an
      // exitCode wait; an Explorer window may stay open indefinitely.
      await _startProcess(p.join(windows, 'explorer.exe'), [
        if (select != null) '/select,',
        select?.path ?? root.path,
      ], mode: ProcessStartMode.detached);
    } else {
      final opened = await launchUrl(
        Uri.directory(root.path),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw FileSystemException('无法打开作品文件夹', root.path);
    }
  }

  Future<void> _checkDirectory(Directory directory) async {
    var path = directory.path;
    while (true) {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.notFound) {
        throw FileSystemException('作品路径不能是链接或文件', path);
      }
      final parent = p.dirname(path);
      if (parent == path) return;
      path = parent;
    }
  }
}
