import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'platform_network.dart';


Future<TransferPayload?> pickFilePayload() async {
  final result = await FilePicker.pickFiles(
    allowMultiple: false,
    withReadStream: true,
    dialogTitle: '选择要发送的文件',
  );
  if (result == null || result.files.isEmpty) {
    return null;
  }

  final picked = result.files.single;
  final path = picked.path;
  if (path == null || path.isEmpty) {
    throw const FileSystemException('无法读取所选文件路径');
  }

  final file = File(path);
  final stat = await file.stat();
  final digest = await sha256OfStream(file.openRead());
  return TransferPayload(
    kind: PayloadKind.file,
    name: picked.name,
    size: stat.size,
    sha256: digest,
    openRead: file.openRead,
  );
}

Future<TransferPayload?> pickFolderPayload() async {
  final path = await FilePicker.getDirectoryPath(dialogTitle: '选择要发送的文件夹');
  if (path == null || path.isEmpty || path == '/') {
    return null;
  }

  final directory = Directory(path);
  final stat = await directory.stat();
  if (stat.type != FileSystemEntityType.directory) {
    throw const FileSystemException('所选路径不是文件夹');
  }

  final tempDir = await Directory.systemTemp.createTemp('linkall-');
  final folderName = _entityName(path);
  final zipPath =
      '${tempDir.path}${Platform.pathSeparator}${_safeBaseName(folderName)}-${DateTime.now().millisecondsSinceEpoch}.zip';
  final zipFile = File(zipPath);

  final encoder = ZipFileEncoder();
  encoder.create(zipPath);
  await encoder.addDirectory(directory, includeDirName: true);
  await encoder.close();

  final digest = await sha256OfStream(zipFile.openRead());
  final zipStat = await zipFile.stat();
  final fileCount = await _countFiles(directory);

  return TransferPayload(
    kind: PayloadKind.folder,
    name: '$folderName.zip',
    size: zipStat.size,
    sha256: digest,
    fileCount: fileCount,
    openRead: zipFile.openRead,
    cleanup: () async {
      if (await zipFile.exists()) {
        await zipFile.delete();
      }
    },
  );
}

Future<TransferPayload?> textPayload(String text) async {
  final normalized = text.trim();
  if (normalized.isEmpty) {
    return null;
  }
  final bytes = utf8.encode(normalized);
  final digest = sha256.convert(bytes).toString();
  final name = '文本-${_timestampForFileName(DateTime.now())}.txt';
  return TransferPayload(
    kind: PayloadKind.text,
    name: name,
    size: bytes.length,
    sha256: digest,
    openRead: () => Stream<List<int>>.fromIterable([bytes]),
  );
}

Future<Directory> linkAllDownloadsDirectory() async {
  final base = await _downloadsBaseDirectory();
  final dir = Directory('${base.path}${Platform.pathSeparator}LinkAll');
  if (!await dir.exists()) {
    try {
      await dir.create(recursive: true);
    } on FileSystemException catch (error) {
      throw FileSystemException(
        '无法创建接收目录: ${dir.path}; base=${base.path}; os=${Platform.operatingSystem}; error=${error.message}',
        dir.path,
        error.osError,
      );
    }
  }
  return dir;
}

Future<AndroidDownloadWriter?> createAndroidDownloadWriter({
  required String id,
  required String name,
  String mimeType = 'application/octet-stream',
}) async {
  if (!Platform.isAndroid) {
    return null;
  }
  final uri = await PlatformNetworkSupport.storageChannel.invokeMethod<String>(
    'createDownload',
    {'id': id, 'name': sanitizeFileName(name), 'mimeType': mimeType},
  );
  if (uri == null || uri.isEmpty) {
    throw const FileSystemException('MediaStore 创建下载项失败');
  }
  return AndroidDownloadWriter._(id, uri);
}

class AndroidDownloadWriter {
  AndroidDownloadWriter._(this.id, this.uri);

  final String id;
  final String uri;

  Future<void> add(List<int> chunk) async {
    await PlatformNetworkSupport.storageChannel.invokeMethod<void>(
      'appendDownload',
      {'id': id, 'bytes': Uint8List.fromList(chunk)},
    );
  }

  Future<String> finish() async {
    return await PlatformNetworkSupport.storageChannel.invokeMethod<String>(
          'finishDownload',
          {'id': id},
        ) ??
        uri;
  }

  Future<void> delete() async {
    await PlatformNetworkSupport.storageChannel.invokeMethod<void>(
      'deleteDownload',
      {'id': id},
    );
  }
}

Future<Directory> downloadsBaseDirectoryForPlatform() => _downloadsBaseDirectory();

Future<Directory> _downloadsBaseDirectory() async {
  if (Platform.isAndroid) {
    return Directory.systemTemp;
  }

  if (Platform.isWindows) {
    final userProfile = Platform.environment['USERPROFILE'];
    if (userProfile != null && userProfile.isNotEmpty) {
      return Directory('$userProfile${Platform.pathSeparator}Downloads');
    }
  }

  final home = Platform.environment['HOME'];
  if (home != null && home.isNotEmpty) {
    return Directory('$home${Platform.pathSeparator}Downloads');
  }

  return Directory.current;
}

Future<File> uniqueFileInDirectory(Directory directory, String fileName) async {
  final sanitized = sanitizeFileName(fileName);
  final dot = sanitized.lastIndexOf('.');
  final hasExtension = dot > 0 && dot < sanitized.length - 1;
  final stem = hasExtension ? sanitized.substring(0, dot) : sanitized;
  final extension = hasExtension ? sanitized.substring(dot) : '';

  var candidate = File('${directory.path}${Platform.pathSeparator}$sanitized');
  var index = 1;
  while (await candidate.exists()) {
    candidate = File(
      '${directory.path}${Platform.pathSeparator}$stem ($index)$extension',
    );
    index += 1;
  }
  return candidate;
}

String sanitizeFileName(String input) {
  final sanitized = input
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'[\x00-\x1F]'), '')
      .trim();
  if (sanitized.isEmpty || sanitized == '.' || sanitized == '..') {
    return 'LinkAll-${_timestampForFileName(DateTime.now())}';
  }
  return sanitized;
}

String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  if (unit == 0) {
    return '$bytes ${units[unit]}';
  }
  return '${value.toStringAsFixed(value >= 10 ? 1 : 2)} ${units[unit]}';
}

Future<String> sha256OfStream(Stream<List<int>> stream) async {
  return (await sha256.bind(stream).single).toString();
}

Stream<List<int>> progressStream(
  Stream<List<int>> source,
  void Function(int sent) onProgress,
) async* {
  var sent = 0;
  await for (final chunk in source) {
    sent += chunk.length;
    onProgress(sent);
    yield chunk;
  }
}

String _entityName(String path) {
  final normalized = path.replaceAll(RegExp(r'[\\/]+$'), '');
  final separator = normalized.lastIndexOf(RegExp(r'[\\/]'));
  if (separator == -1) {
    return normalized;
  }
  return normalized.substring(separator + 1);
}

String _safeBaseName(String input) {
  return sanitizeFileName(input).replaceAll(RegExp(r'\s+'), '-');
}

String _timestampForFileName(DateTime dateTime) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${dateTime.year}${two(dateTime.month)}${two(dateTime.day)}-${two(dateTime.hour)}${two(dateTime.minute)}${two(dateTime.second)}';
}

Future<int> _countFiles(Directory directory) async {
  var count = 0;
  await for (final entity in directory.list(recursive: true)) {
    if (entity is File) {
      count += 1;
    }
  }
  return count;
}
