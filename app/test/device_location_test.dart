import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    'native settings dispatches to the requested Geolocator method',
    () async {
      const channel = MethodChannel('flutter.baseflow.com/geolocator');
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final location = NativeDeviceLocation();
      expect(
        await location.openSettings(LocationSettingsTarget.deviceLocation),
        isTrue,
      );
      expect(
        await location.openSettings(LocationSettingsTarget.appPermission),
        isTrue,
      );
      expect(calls, ['openLocationSettings', 'openAppSettings']);
    },
  );

  test(
    'quality applies action accuracy, validity and freshness boundaries',
    () {
      final now = DateTime.utc(2026, 11, 5);
      GeoFix sample(double accuracy, {Duration age = Duration.zero}) => GeoFix(
        point: const GeoPoint(lat: 43.238, lon: 76.944),
        accuracyM: accuracy,
        timestamp: now.subtract(age),
      );
      LocationQuality quality(GeoFix fix) =>
          LocationQualityPolicy.assess(fix, now);
      expect(quality(sample(75)), LocationQuality.usable);
      expect(quality(sample(75.1)), LocationQuality.degraded);
      expect(quality(sample(500)), LocationQuality.degraded);
      for (final accuracy in [
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(quality(sample(accuracy)), LocationQuality.invalid);
      }
      expect(
        quality(sample(5, age: const Duration(seconds: 121))),
        LocationQuality.invalid,
      );
      expect(
        quality(sample(5, age: const Duration(seconds: -6))),
        LocationQuality.invalid,
      );
      expect(
        quality(sample(5, age: const Duration(seconds: 120))),
        LocationQuality.usable,
      );
    },
  );

  test('iOS stream permits background updates with visible OS indicator', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final settings = NativeDeviceLocation.settings as AppleSettings;
    expect(settings.allowBackgroundLocationUpdates, isTrue);
    expect(settings.showBackgroundLocationIndicator, isTrue);
    expect(settings.pauseLocationUpdatesAutomatically, isFalse);
    expect(settings.timeLimit, isNull);
  });

  test('Android stream runs a visible ongoing location service', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final settings = NativeDeviceLocation.settings as AndroidSettings;
    final notification = settings.foregroundNotificationConfig!;
    expect(notification.setOngoing, isTrue);
    expect(notification.enableWakeLock, isTrue);
    expect(notification.notificationText, contains('фон'));
    expect(settings.timeLimit, isNull);
  });
}
