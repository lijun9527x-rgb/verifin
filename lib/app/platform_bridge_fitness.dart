part of 'platform_bridge.dart';

/// Session state is persisted and timed by Android, including while locked.
class AppFitnessBridge {
  AppFitnessBridge._();

  static AsyncCallback? _routeHandler;

  static void setRouteHandler(AsyncCallback? handler) {
    _routeHandler = handler;
    _ensureInboundDispatcher();
  }

  static Future<void> handleRoute() async {
    await _routeHandler?.call();
  }

  static Future<bool> consumeRoute() async {
    try {
      return await _channel.invokeMethod<bool>('fitnessConsumeRoute') ?? false;
    } on MissingPluginException {
      // Desktop test hosts have no Android intents to consume.
      return false;
    }
  }

  static Future<void> openNotificationSettings() =>
      _channel.invokeMethod<void>('fitnessOpenNotificationSettings');

  static Future<bool> requestPermission() async =>
      await _channel.invokeMethod<bool>('fitnessPermission') ?? false;

  static Future<String?> load() =>
      _channel.invokeMethod<String>('fitnessState');

  static Future<String?> command(Map<String, Object?> arguments) =>
      _channel.invokeMethod<String>('fitnessCommand', arguments);
}
