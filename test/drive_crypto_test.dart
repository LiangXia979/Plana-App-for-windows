import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/profile/drive_crypto.dart';

void main() {
  final fixture =
      jsonDecode(File('test/fixtures/drive_vault_v1.json').readAsStringSync())
          as Map;
  final bytes = utf8.encode(jsonEncode(fixture['header']));

  test(
    'reads the independent Node/OpenSSL v1 vector with either credential',
    () async {
      final header = DriveVaultHeader.parse(bytes);
      for (final key in [
        await header.unlock(fixture['password']),
        await header.unlock(fixture['code'], recovery: true),
      ]) {
        expect(key.id, fixture['header']['id']);
        expect(key.assetName(fixture['logical']), fixture['file']);
        expect(
          await key.decrypt(fixture['file'], base64.decode(fixture['sealed'])),
          base64.decode(fixture['payload']),
        );
      }
    },
  );
  test(
    'untrusted KDF parameters, wrong vault/slot and modified files fail before use',
    () async {
      final header = DriveVaultHeader.parse(bytes);
      final key = await header.unlock(fixture['code'], recovery: true);
      final mutable = jsonDecode(utf8.decode(bytes)) as Map;
      mutable['password']['memoryKiB'] = 1 << 30;
      expect(
        () => DriveVaultHeader.parse(utf8.encode(jsonEncode(mutable))),
        throwsA(VaultProblem.invalid),
      );
      mutable['password']['memoryKiB'] = 19456;
      mutable['auth'] = base64.encode(List.filled(32, 0));
      await expectLater(
        DriveVaultHeader.parse(
          utf8.encode(jsonEncode(mutable)),
        ).unlock(fixture['password']),
        throwsA(VaultProblem.invalid),
      );
      final wire = fixture['file'] as String,
          sealed = base64.decode(fixture['sealed']);
      await expectLater(
        key.decrypt(wire.replaceFirst('ep_', 'ev_'), sealed),
        throwsA(VaultProblem.unlockFailed),
      );
      await expectLater(
        key.decrypt(wire, Uint8List.sublistView(sealed, 0, sealed.length - 1)),
        throwsA(VaultProblem.unlockFailed),
      );
      final another = await key.encrypt(
        wire,
        base64.decode(fixture['payload']),
      );
      expect(another, isNot(equals(sealed)));
      final recovery =
          jsonDecode(utf8.decode(header.encode(recoveryOnly: true))) as Map;
      expect(
        recovery.keys,
        unorderedEquals(['format', 'version', 'id', 'recovery']),
      );
    },
  );
}
