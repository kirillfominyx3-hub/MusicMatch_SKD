/// Флаг временного обхода локального embedded-прокси.
/// Используется при скачивании крупных файлов (APK обновления), чтобы
/// 186 МБ не шли через локальный туннель 127.0.0.1 и не рвались на мобильной сети.
class ProxyBypass {
  ProxyBypass._();

  static int _depth = 0;

  static bool get active => _depth > 0;

  static Future<T> run<T>(Future<T> Function() action) async {
    _depth++;
    try {
      return await action();
    } finally {
      _depth--;
    }
  }
}
