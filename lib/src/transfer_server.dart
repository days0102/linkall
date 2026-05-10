import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'file_utils.dart';
import 'models.dart';

class TransferServer {
  TransferServer({
    required void Function(PendingIncomingOffer offer) onIncomingOffer,
    required void Function(TransferRecord record) onRecord,
  }) : _onIncomingOffer = onIncomingOffer,
       _onRecord = onRecord;

  final void Function(PendingIncomingOffer offer) _onIncomingOffer;
  final void Function(TransferRecord record) _onRecord;
  final Map<String, _OfferState> _offers = {};

  HttpServer? _server;

  int get port => _server?.port ?? 0;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _server!.listen(_handleRequest);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (request.method == 'GET' && request.uri.path == '/health') {
        await _writeJson(request.response, {'ok': true});
        return;
      }

      if (request.method == 'POST' && request.uri.path == '/offers') {
        await _handleOffer(request);
        return;
      }

      if (request.method == 'PUT' &&
          request.uri.pathSegments.length == 2 &&
          request.uri.pathSegments.first == 'transfers') {
        await _handleTransfer(request, request.uri.pathSegments.last);
        return;
      }

      if (request.method == 'GET' &&
          request.uri.pathSegments.length == 2 &&
          request.uri.pathSegments.first == 'transfers') {
        await _handleStatus(request, request.uri.pathSegments.last);
        return;
      }

      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (error) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await _writeJson(request.response, {'error': error.toString()});
      } catch (_) {
        await request.response.close();
      }
    }
  }

  Future<void> _handleOffer(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final json = jsonDecode(body) as Map<String, Object?>;
    final offer = TransferOffer.fromJson(json);
    final completer = Completer<bool>();
    _offers[offer.id] = _OfferState(
      offer: offer,
      decision: completer,
      status: TransferStatus.waiting,
    );

    _onRecord(
      TransferRecord(
        id: offer.id,
        direction: TransferDirection.incoming,
        kind: offer.kind,
        name: offer.name,
        peerName: offer.senderName,
        size: offer.size,
        progress: 0,
        status: TransferStatus.waiting,
        updatedAt: DateTime.now(),
        message: '等待确认',
      ),
    );

    _onIncomingOffer(
      PendingIncomingOffer(
        offer: offer,
        complete: (accepted) {
          if (!completer.isCompleted) {
            completer.complete(accepted);
          }
        },
      ),
    );

    final accepted = await completer.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () => false,
    );

    final state = _offers[offer.id];
    if (state != null) {
      state.status = accepted
          ? TransferStatus.transferring
          : TransferStatus.rejected;
      state.message = accepted ? '已接受，等待传输' : '已拒绝';
    }

    _onRecord(
      TransferRecord(
        id: offer.id,
        direction: TransferDirection.incoming,
        kind: offer.kind,
        name: offer.name,
        peerName: offer.senderName,
        size: offer.size,
        progress: 0,
        status: accepted
            ? TransferStatus.transferring
            : TransferStatus.rejected,
        updatedAt: DateTime.now(),
        message: accepted ? '已接受，等待传输' : '已拒绝',
      ),
    );

    await _writeJson(request.response, {
      'offerId': offer.id,
      'accepted': accepted,
    });
  }

  Future<void> _handleTransfer(HttpRequest request, String offerId) async {
    final state = _offers[offerId];
    if (state == null) {
      request.response.statusCode = HttpStatus.notFound;
      await _writeJson(request.response, {'error': 'offer_not_found'});
      return;
    }
    if (state.status == TransferStatus.rejected) {
      request.response.statusCode = HttpStatus.forbidden;
      await _writeJson(request.response, {'error': 'offer_rejected'});
      return;
    }

    IOSink? sink;
    AndroidDownloadWriter? androidWriter;
    File? file;
    var received = 0;

    try {
      androidWriter = await createAndroidDownloadWriter(
        id: offerId,
        name: state.offer.name,
      );
      if (androidWriter == null) {
        final directory = await linkAllDownloadsDirectory();
        file = await uniqueFileInDirectory(directory, state.offer.name);
        sink = file.openWrite();
      }
      await for (final chunk in request) {
        received += chunk.length;
        await androidWriter?.add(chunk);
        sink?.add(chunk);
        _onRecord(
          _recordForState(
            state,
            progress: state.offer.size == 0 ? 0 : received / state.offer.size,
            status: TransferStatus.transferring,
            message:
                '正在接收 ${formatBytes(received)} / ${formatBytes(state.offer.size)}',
          ),
        );
      }
      await sink?.flush();
      await sink?.close();
      final savedPath = androidWriter == null ? file!.path : await androidWriter.finish();
      if (androidWriter == null) {
        final digest = await sha256OfStream(file!.openRead());
        if (state.offer.sha256.isNotEmpty && digest != state.offer.sha256) {
          await file.delete();
          state.status = TransferStatus.failed;
          state.message = '校验失败';
          _onRecord(
            _recordForState(
              state,
              progress: 0,
              status: TransferStatus.failed,
              message: '校验失败，已删除不完整文件',
            ),
          );
          request.response.statusCode = HttpStatus.badRequest;
          await _writeJson(request.response, {'error': 'checksum_mismatch'});
          return;
        }
      }

      state.status = TransferStatus.success;
      state.message = '已保存';
      state.savedPath = savedPath;
      _onRecord(
        _recordForState(
          state,
          progress: 1,
          status: TransferStatus.success,
          message: '已保存到 $savedPath',
          savedPath: savedPath,
        ),
      );
      await _writeJson(request.response, {'ok': true, 'savedPath': savedPath});
    } catch (error) {
      await sink?.close();
      await androidWriter?.delete();
      if (file != null && await file.exists()) {
        await file.delete();
      }
      state.status = TransferStatus.failed;
      state.message = error.toString();
      _onRecord(
        _recordForState(
          state,
          status: TransferStatus.failed,
          message: '接收失败：$error',
        ),
      );
      rethrow;
    } finally {
      _offers.remove(offerId);
    }
  }

  Future<void> _handleStatus(HttpRequest request, String offerId) async {
    final state = _offers[offerId];
    if (state == null) {
      request.response.statusCode = HttpStatus.notFound;
      await _writeJson(request.response, {'error': 'offer_not_found'});
      return;
    }
    await _writeJson(request.response, {
      'status': state.status.name,
      'message': state.message,
      'savedPath': state.savedPath,
    });
  }

  TransferRecord _recordForState(
    _OfferState state, {
    double? progress,
    TransferStatus? status,
    required String message,
    String? savedPath,
  }) {
    return TransferRecord(
      id: state.offer.id,
      direction: TransferDirection.incoming,
      kind: state.offer.kind,
      name: state.offer.name,
      peerName: state.offer.senderName,
      size: state.offer.size,
      progress: (progress ?? 0).clamp(0, 1),
      status: status ?? state.status,
      updatedAt: DateTime.now(),
      message: message,
      savedPath: savedPath ?? state.savedPath,
    );
  }

  Future<void> _writeJson(HttpResponse response, Object data) async {
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(data));
    await response.close();
  }
}

class _OfferState {
  _OfferState({
    required this.offer,
    required this.decision,
    required this.status,
  });

  final TransferOffer offer;
  final Completer<bool> decision;
  TransferStatus status;
  String? message;
  String? savedPath;
}
