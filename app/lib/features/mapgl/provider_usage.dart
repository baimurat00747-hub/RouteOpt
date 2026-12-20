
enum ProviderCapability { routing, search }

abstract interface class ProviderUsagePolicy {

  bool tryAcquire(ProviderCapability capability);
}



class LocalProviderUsagePolicy implements ProviderUsagePolicy {
  LocalProviderUsagePolicy({
    DateTime Function()? clock,
    this.maxAttempts = 5,
    this.window = const Duration(minutes: 1),
  }) : assert(maxAttempts > 0),
       assert(window > Duration.zero),
       _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final int maxAttempts;
  final Duration window;
  final Map<ProviderCapability, List<DateTime>> _attempts = {};

  @override
  bool tryAcquire(ProviderCapability capability) {
    final now = _clock();
    final attempts = _attempts.putIfAbsent(capability, () => []);

    attempts.removeWhere((time) => now.difference(time) >= window);
    if (attempts.length >= maxAttempts) return false;
    attempts.add(now);
    return true;
  }
}


final ProviderUsagePolicy defaultProviderUsagePolicy =
    LocalProviderUsagePolicy();
