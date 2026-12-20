import 'package:flutter/foundation.dart';

class Env {
  static const localPilotMap = bool.fromEnvironment('ROUTEOPT_LOCAL_MAP');
  static const searchApiKey = String.fromEnvironment(
    'SEARCH_API_KEY',
    defaultValue: mapglApiKey,
  );
  static const mapglApiKey = String.fromEnvironment('MAPGL_API_KEY');
  static const mapglStyleId = String.fromEnvironment('MAPGL_STYLE_ID');

  static const mapglDarkStyleId = String.fromEnvironment(
    'MAPGL_DARK_STYLE_ID',
    defaultValue: 'e05ac437-fcc2-4845-ad74-b1de9ce07555',
  );
  static const routingApiKey = String.fromEnvironment(
    'ROUTING_API_KEY',
    defaultValue: mapglApiKey,
  );

  static const String _backendBaseUrl = String.fromEnvironment(
    'BACKEND_BASE_URL',
  );

  static bool get hasConfiguredBackend => _backendBaseUrl.trim().isNotEmpty;

  static String get backendBaseUrl => hasConfiguredBackend
      ? _backendBaseUrl.trim()
      : !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? 'http://10.0.2.2:8000'
      : 'http://localhost:8000';

  static const String backendWsUrl = String.fromEnvironment(
    'BACKEND_WS_URL',
    defaultValue: 'ws://localhost:8000/ws/reroute',
  );
}
