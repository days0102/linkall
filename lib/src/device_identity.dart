import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

class LocalDevice {
  const LocalDevice({
    required this.id,
    required this.name,
    required this.platform,
  });

  final String id;
  final String name;
  final String platform;
}

class DeviceIdentityStore {
  Future<LocalDevice> load() async {
    final file = await _identityFile();
    Map<String, Object?> data = {};
    if (await file.exists()) {
      try {
        data = jsonDecode(await file.readAsString()) as Map<String, Object?>;
      } catch (_) {
        data = {};
      }
    }

    var id = data['id'] as String?;
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
    }

    var name = data['name'] as String?;
    if (name == null || name.isEmpty) {
      name = _defaultDeviceName();
    }

    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode({'id': id, 'name': name}));

    return LocalDevice(id: id, name: name, platform: _platformLabel());
  }

  Future<File> _identityFile() async {
    final base = _configBaseDirectory();
    return File('${base.path}${Platform.pathSeparator}identity.json');
  }

  Directory _configBaseDirectory() {
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData != null && appData.isNotEmpty) {
        return Directory('$appData${Platform.pathSeparator}LinkAll');
      }
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile != null && userProfile.isNotEmpty) {
        return Directory(
          '$userProfile${Platform.pathSeparator}AppData${Platform.pathSeparator}Roaming${Platform.pathSeparator}LinkAll',
        );
      }
    }

    if (Platform.isAndroid) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory('$home${Platform.pathSeparator}.linkall');
      }
      return Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}linkall',
      );
    }

    final xdgConfig = Platform.environment['XDG_CONFIG_HOME'];
    if (xdgConfig != null && xdgConfig.isNotEmpty) {
      return Directory('$xdgConfig${Platform.pathSeparator}linkall');
    }
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return Directory(
        '$home${Platform.pathSeparator}.config${Platform.pathSeparator}linkall',
      );
    }
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}linkall',
    );
  }

  String _defaultDeviceName() {
    final host = Platform.localHostname.trim();
    if (host.isNotEmpty && host.toLowerCase() != 'localhost') {
      return host;
    }
    return 'LinkAll ${_platformLabel()}';
  }

  String _platformLabel() {
    if (kIsWeb) {
      return 'Web';
    }
    if (Platform.isAndroid) {
      return 'Android';
    }
    if (Platform.isLinux) {
      return 'Linux';
    }
    if (Platform.isWindows) {
      return 'Windows';
    }
    if (Platform.isMacOS) {
      return 'macOS';
    }
    return 'Unknown';
  }
}
