import 'dart:io';

import 'package:flutter/services.dart';

class PlatformNetworkSupport {
  static const _channel = MethodChannel('linkall/network');

  static Future<void> enableMulticast() async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('enableMulticast');
    } on PlatformException {
      // Android devices can still transfer directly even if multicast lock
      // acquisition fails; discovery may just be less reliable.
    } on MissingPluginException {
      // Desktop platforms do not register this channel.
    }
  }

  static Future<void> disableMulticast() async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('disableMulticast');
    } on PlatformException {
      // Best effort cleanup.
    } on MissingPluginException {
      // Desktop platforms do not register this channel.
    }
  }
}
