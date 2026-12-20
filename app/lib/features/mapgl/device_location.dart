import 'package:geolocator/geolocator.dart';
import 'package:flutter/foundation.dart';

import 'map_contract.dart';

enum LocationQuality { invalid, degraded, usable }




class LocationQualityPolicy {
  static const maxActionAccuracyM = 75.0;
  static const maxAge = Duration(seconds: 120);
  static const futureTolerance = Duration(seconds: 5);

  static LocationQuality assess(GeoFix fix, DateTime now) {
    final age = now.difference(fix.timestamp);
    if (age > maxAge ||
        age < -futureTolerance ||
        GeoPoint.parse(fix.point.toJson()) == null ||
        !fix.accuracyM.isFinite ||
        fix.accuracyM < 0) {
      return LocationQuality.invalid;
    }
    return fix.accuracyM <= maxActionAccuracyM
        ? LocationQuality.usable
        : LocationQuality.degraded;
  }
}

class GeoFix {
  const GeoFix({
    required this.point,
    required this.accuracyM,
    required this.timestamp,
    this.heading,
    this.mocked = false,
  });
  final GeoPoint point;
  final double accuracyM;
  final DateTime timestamp;
  final double? heading;
  final bool mocked;

  factory GeoFix.fromPosition(Position position) => GeoFix(
    point: GeoPoint(lat: position.latitude, lon: position.longitude),
    accuracyM: position.accuracy,
    timestamp: position.timestamp,

    heading:
        position.speed >= 1.5 &&
            position.heading.isFinite &&
            position.heading >= 0 &&
            position.heading < 360 &&
            position.headingAccuracy.isFinite &&
            position.headingAccuracy >= 0 &&
            position.headingAccuracy <= 45
        ? position.heading
        : null,
    mocked: position.isMocked,
  );
}

class LocationFailure implements Exception {
  const LocationFailure(this.code);
  final String code;

  String get message => switch (code) {
    'disabled' => 'Включите геолокацию устройства.',
    'denied' => 'Разрешите геолокацию, чтобы строить маршрут от своей позиции.',
    'denied_forever' => 'Разрешите геолокацию в настройках приложения.',
    _ => 'Не удалось получить свежую геопозицию. Повторите запрос GPS.',
  };
}

abstract class DeviceLocation {
  Future<GeoFix> current();
  Stream<GeoFix> watch();
  Future<bool> openSettings(LocationSettingsTarget target);
}

enum LocationSettingsTarget { deviceLocation, appPermission }

class NativeDeviceLocation implements DeviceLocation {
  static LocationSettings get settings =>
      defaultTargetPlatform == TargetPlatform.iOS
      ? AppleSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 0,
          activityType: ActivityType.automotiveNavigation,
          pauseLocationUpdatesAutomatically: false,
          allowBackgroundLocationUpdates: true,
          showBackgroundLocationIndicator: true,
        )
      : AndroidSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 0,
          intervalDuration: const Duration(seconds: 3),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: 'Traffic Router · геопозиция',
            notificationText:
                'GPS работает, пока приложение открыто, включая фон.',
            notificationChannelName: 'Геопозиция',
            enableWakeLock: true,
            setOngoing: true,
          ),
        );

  @override
  Future<GeoFix> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const LocationFailure('disabled');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        throw const LocationFailure('denied_forever');
      }
      if (!const {
        LocationPermission.whileInUse,
        LocationPermission.always,
      }.contains(permission)) {
        throw const LocationFailure('denied');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (DateTime.now().difference(position.timestamp).inSeconds > 30) {
        throw const LocationFailure('unavailable');
      }
      return GeoFix.fromPosition(position);
    } on LocationFailure {
      rethrow;
    } catch (_) {
      throw const LocationFailure('unavailable');
    }
  }

  @override
  Stream<GeoFix> watch() => Geolocator.getPositionStream(
    locationSettings: settings,
  ).map(GeoFix.fromPosition);

  @override
  Future<bool> openSettings(LocationSettingsTarget target) => switch (target) {
    LocationSettingsTarget.deviceLocation => Geolocator.openLocationSettings(),
    LocationSettingsTarget.appPermission => Geolocator.openAppSettings(),
  };
}
