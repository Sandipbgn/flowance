import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    Self.protectDatabaseFolder()
    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Application Support/secure holds the SQLite DB: readable only while the phone is unlocked
  /// (NSFileProtectionComplete, inherited by files created inside) and never in iCloud/iTunes backups.
  /// The app does no background database work, so "Complete" is safe.
  private static func protectDatabaseFolder() {
    let fm = FileManager.default
    guard var dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("secure", isDirectory: true) else { return }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
    try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dir.path)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? dir.setResourceValues(values)
  }
}
