import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The only secure-storage instance. Android: AES via EncryptedSharedPreferences, reset instead of
/// bricking if the Keystore key is lost. iOS: available after first unlock, this device only
/// (never synced to iCloud Keychain, never restored onto another phone).
const secureStore = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true, resetOnError: true),
  iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device, synchronizable: false),
);
