import 'package:connectivity_plus/connectivity_plus.dart';

/// Only a hint for *when to try* (captive portals report "online"); the real request decides.
abstract class ConnectivityHint {
  /// Emits true when a network interface comes up.
  Stream<bool> get onlineChanges;
}

class PlusConnectivityHint implements ConnectivityHint {
  @override
  Stream<bool> get onlineChanges =>
      Connectivity().onConnectivityChanged.map((l) => l.any((r) => r != ConnectivityResult.none)).distinct();
}
