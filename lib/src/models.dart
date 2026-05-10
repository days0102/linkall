enum PayloadKind {
  file,
  folder,
  text;

  String get wireName => name;

  String get label {
    switch (this) {
      case PayloadKind.file:
        return '文件';
      case PayloadKind.folder:
        return '文件夹';
      case PayloadKind.text:
        return '文本';
    }
  }

  static PayloadKind fromWire(String value) {
    return PayloadKind.values.firstWhere(
      (kind) => kind.wireName == value,
      orElse: () => PayloadKind.file,
    );
  }
}

enum TransferDirection { incoming, outgoing }

enum TransferStatus {
  waiting,
  transferring,
  success,
  rejected,
  failed,
  canceled,
}

class DeviceInfo {
  const DeviceInfo({
    required this.id,
    required this.name,
    required this.platform,
    required this.address,
    required this.port,
    required this.lastSeen,
  });

  final String id;
  final String name;
  final String platform;
  final String address;
  final int port;
  final DateTime lastSeen;

  String get endpoint => 'http://$address:$port';

  DeviceInfo copyWith({
    String? id,
    String? name,
    String? platform,
    String? address,
    int? port,
    DateTime? lastSeen,
  }) {
    return DeviceInfo(
      id: id ?? this.id,
      name: name ?? this.name,
      platform: platform ?? this.platform,
      address: address ?? this.address,
      port: port ?? this.port,
      lastSeen: lastSeen ?? this.lastSeen,
    );
  }
}

class TransferOffer {
  const TransferOffer({
    required this.id,
    required this.kind,
    required this.name,
    required this.size,
    required this.sha256,
    required this.senderId,
    required this.senderName,
    required this.senderPlatform,
    required this.fileCount,
    required this.createdAt,
  });

  final String id;
  final PayloadKind kind;
  final String name;
  final int size;
  final String sha256;
  final String senderId;
  final String senderName;
  final String senderPlatform;
  final int fileCount;
  final DateTime createdAt;

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'kind': kind.wireName,
      'name': name,
      'size': size,
      'sha256': sha256,
      'senderId': senderId,
      'senderName': senderName,
      'senderPlatform': senderPlatform,
      'fileCount': fileCount,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory TransferOffer.fromJson(Map<String, Object?> json) {
    return TransferOffer(
      id: json['id'] as String,
      kind: PayloadKind.fromWire(json['kind'] as String? ?? 'file'),
      name: json['name'] as String? ?? '未命名',
      size: (json['size'] as num?)?.toInt() ?? 0,
      sha256: json['sha256'] as String? ?? '',
      senderId: json['senderId'] as String? ?? '',
      senderName: json['senderName'] as String? ?? '未知设备',
      senderPlatform: json['senderPlatform'] as String? ?? '',
      fileCount: (json['fileCount'] as num?)?.toInt() ?? 1,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class PendingIncomingOffer {
  const PendingIncomingOffer({required this.offer, required this.complete});

  final TransferOffer offer;
  final void Function(bool accepted) complete;
}

class TransferRecord {
  const TransferRecord({
    required this.id,
    required this.direction,
    required this.kind,
    required this.name,
    required this.peerName,
    required this.size,
    required this.progress,
    required this.status,
    required this.updatedAt,
    this.message,
    this.savedPath,
  });

  final String id;
  final TransferDirection direction;
  final PayloadKind kind;
  final String name;
  final String peerName;
  final int size;
  final double progress;
  final TransferStatus status;
  final DateTime updatedAt;
  final String? message;
  final String? savedPath;

  TransferRecord copyWith({
    TransferDirection? direction,
    PayloadKind? kind,
    String? name,
    String? peerName,
    int? size,
    double? progress,
    TransferStatus? status,
    DateTime? updatedAt,
    String? message,
    String? savedPath,
  }) {
    return TransferRecord(
      id: id,
      direction: direction ?? this.direction,
      kind: kind ?? this.kind,
      name: name ?? this.name,
      peerName: peerName ?? this.peerName,
      size: size ?? this.size,
      progress: progress ?? this.progress,
      status: status ?? this.status,
      updatedAt: updatedAt ?? this.updatedAt,
      message: message ?? this.message,
      savedPath: savedPath ?? this.savedPath,
    );
  }
}

class TransferPayload {
  const TransferPayload({
    required this.kind,
    required this.name,
    required this.size,
    required this.sha256,
    required this.openRead,
    this.fileCount = 1,
    this.cleanup,
  });

  final PayloadKind kind;
  final String name;
  final int size;
  final String sha256;
  final int fileCount;
  final Stream<List<int>> Function() openRead;
  final Future<void> Function()? cleanup;
}
