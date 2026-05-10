import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkall/src/file_utils.dart';
import 'package:linkall/src/models.dart';

void main() {
  test('transfer offer serializes and deserializes protocol fields', () {
    final offer = TransferOffer(
      id: 'offer-1',
      kind: PayloadKind.text,
      name: 'hello.txt',
      size: 12,
      sha256: 'abc',
      senderId: 'device-1',
      senderName: 'Laptop',
      senderPlatform: 'Linux',
      fileCount: 1,
      createdAt: DateTime.utc(2026, 5, 10),
    );

    final decoded = TransferOffer.fromJson(
      jsonDecode(jsonEncode(offer.toJson())) as Map<String, Object?>,
    );

    expect(decoded.id, offer.id);
    expect(decoded.kind, PayloadKind.text);
    expect(decoded.name, offer.name);
    expect(decoded.senderName, offer.senderName);
  });

  test('sanitizeFileName strips unsafe path characters', () {
    expect(sanitizeFileName('../bad:name?.txt'), '.._bad_name_.txt');
    expect(sanitizeFileName('   '), startsWith('LinkAll-'));
  });

  test('sha256OfStream hashes streamed data', () async {
    final digest = await sha256OfStream(
      Stream<List<int>>.fromIterable([
        utf8.encode('hello'),
        utf8.encode(' world'),
      ]),
    );

    expect(
      digest,
      'b94d27b9934d3e08a52e52d7da7dabfac484'
      'efe37a5380ee9088f7ace2efcde9',
    );
  });

  test('downloads directory resolves to an existing writable directory', () async {
    final directory = await linkAllDownloadsDirectory();
    expect(await directory.exists(), isTrue);

    final probe = File('${directory.path}/.linkall-write-test');
    await probe.writeAsString('ok');
    expect(await probe.readAsString(), 'ok');
    await probe.delete();
  });
}
