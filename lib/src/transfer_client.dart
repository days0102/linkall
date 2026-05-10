import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import 'device_identity.dart';
import 'file_utils.dart';
import 'models.dart';

class TransferClient {
  TransferClient({
    required LocalDevice localDevice,
    required void Function(TransferRecord record) onRecord,
  }) : _localDevice = localDevice,
       _onRecord = onRecord;

  final LocalDevice _localDevice;
  final void Function(TransferRecord record) _onRecord;

  Future<void> send(DeviceInfo device, TransferPayload payload) async {
    final offer = TransferOffer(
      id: const Uuid().v4(),
      kind: payload.kind,
      name: payload.name,
      size: payload.size,
      sha256: payload.sha256,
      senderId: _localDevice.id,
      senderName: _localDevice.name,
      senderPlatform: _localDevice.platform,
      fileCount: payload.fileCount,
      createdAt: DateTime.now(),
    );

    _emit(
      offer,
      device,
      status: TransferStatus.waiting,
      progress: 0,
      message: '等待 ${device.name} 确认',
    );

    final client = HttpClient();
    try {
      final accepted = await _postOffer(client, device, offer);
      if (!accepted) {
        _emit(
          offer,
          device,
          status: TransferStatus.rejected,
          progress: 0,
          message: '对方已拒绝',
        );
        return;
      }

      _emit(
        offer,
        device,
        status: TransferStatus.transferring,
        progress: 0,
        message: '正在发送',
      );

      final request = await client.putUrl(
        Uri.parse('${device.endpoint}/transfers/${offer.id}'),
      );
      request.headers.contentType = ContentType.binary;
      request.headers.contentLength = payload.size;

      var sent = 0;
      await request.addStream(
        progressStream(payload.openRead(), (value) {
          sent = value;
          _emit(
            offer,
            device,
            status: TransferStatus.transferring,
            progress: payload.size == 0 ? 0 : sent / payload.size,
            message: '正在发送 ${formatBytes(sent)} / ${formatBytes(payload.size)}',
          );
        }),
      );

      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        _emit(
          offer,
          device,
          status: TransferStatus.success,
          progress: 1,
          message: '发送完成',
        );
      } else {
        _emit(
          offer,
          device,
          status: TransferStatus.failed,
          progress: payload.size == 0 ? 0 : sent / payload.size,
          message: '发送失败：${response.statusCode} $body',
        );
      }
    } catch (error) {
      _emit(
        offer,
        device,
        status: TransferStatus.failed,
        progress: 0,
        message: '发送失败：$error',
      );
    } finally {
      client.close(force: true);
      await payload.cleanup?.call();
    }
  }

  Future<bool> _postOffer(
    HttpClient client,
    DeviceInfo device,
    TransferOffer offer,
  ) async {
    final request = await client.postUrl(
      Uri.parse('${device.endpoint}/offers'),
    );
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(offer.toJson()));
    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('发送请求失败：${response.statusCode} $body');
    }
    final json = jsonDecode(body) as Map<String, Object?>;
    return json['accepted'] == true;
  }

  void _emit(
    TransferOffer offer,
    DeviceInfo device, {
    required TransferStatus status,
    required double progress,
    required String message,
  }) {
    _onRecord(
      TransferRecord(
        id: offer.id,
        direction: TransferDirection.outgoing,
        kind: offer.kind,
        name: offer.name,
        peerName: device.name,
        size: offer.size,
        progress: progress.clamp(0, 1),
        status: status,
        updatedAt: DateTime.now(),
        message: message,
      ),
    );
  }
}
