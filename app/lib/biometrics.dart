import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';

class AndroidBiometrics {
  static const _channel = MethodChannel('com.rmcs.rmcs/biometrics');

  static bool get supported =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      companyOrigin(Api.configuredOrigin) != null;

  static Future<({bool available, bool saved})> status() async {
    if (!supported) return (available: false, saved: false);
    final state = await _channel.invokeMapMethod<String, bool>('status');
    return (
      available: state?['available'] == true,
      saved: state?['saved'] == true,
    );
  }

  static Future<bool> save(String origin, String token) async =>
      await _channel.invokeMethod<bool>('save', {
        'origin': origin,
        'token': token,
      }) ??
      false;

  static Future<String?> unlock(String origin) =>
      _channel.invokeMethod<String>('unlock', {'origin': origin});

  static Future<void> clear() async {
    if (supported) await _channel.invokeMethod<void>('clear');
  }
}
