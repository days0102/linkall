import 'dart:io';

import 'package:flutter/services.dart';

class PlatformNetworkSupport {
  static const networkChannel = MethodChannel('linkall/network');
  static const storageChannel = MethodChannel('linkall/storage');

  static Future<void> enableMulticast() async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await networkChannel.invokeMethod<void>('enableMulticast');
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
      await networkChannel.invokeMethod<void>('disableMulticast');
    } on PlatformException {
      // Best effort cleanup.
    } on MissingPluginException {
      // Desktop platforms do not register this channel.
    }
  }
}
