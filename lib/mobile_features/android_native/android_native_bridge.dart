import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Безопасный мост к нативным функциям Android (ACTION_SEND, ярлыки, эквалайзер, сеть).
class AndroidNativeBridge {
  AndroidNativeBridge._();

  static const MethodChannel _channel = MethodChannel('musicmatch/native');

  static Future<String?> consumeInitialSharedText() async {
    if (kIsWeb) return null;
    try {
      return await _channel.invokeMethod<String>('getInitialSharedText');
    } catch (_) {
      return null;
    }
  }

  static Future<String?> consumeInitialShortcut() async {
    if (kIsWeb) return null;
    try {
      return await _channel.invokeMethod<String>('getInitialShortcut');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> openSystemEqualizer({int audioSessionId = 0}) async {
    if (kIsWeb) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'openSystemEqualizer',
        {'audioSessionId': audioSessionId},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isUnmeteredNetwork() async {
    if (kIsWeb) return true;
    try {
      final ok = await _channel.invokeMethod<bool>('isUnmeteredNetwork');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static void listen({
    void Function(String sharedText)? onSharedText,
    void Function(String shortcut)? onShortcut,
  }) {
    if (kIsWeb) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        onSharedText?.call(call.arguments as String);
      } else if (call.method == 'onShortcut' && call.arguments is String) {
        onShortcut?.call(call.arguments as String);
      }
    });
  }
}