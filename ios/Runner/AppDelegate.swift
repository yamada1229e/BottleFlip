import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let storage = DispatchQueue(label: "bottleflip.storage")

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "bottleflip/local",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      guard call.method == "load" || call.method == "save" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let write = call.arguments as? [String: Any]
      self.storage.async {
        do {
          let url = try Self.snapshotURL()
          let value = FileManager.default.fileExists(atPath: url.path)
            ? try String(contentsOf: url, encoding: .utf8) : nil
          if call.method == "save", let incoming = write?["snapshot"] as? String {
            guard value == write?["expected"] as? String else {
              DispatchQueue.main.async { result(false) }
              return
            }
            try Data(incoming.utf8).write(to: url, options: .atomic)
            DispatchQueue.main.async { result(true) }
          } else {
            DispatchQueue.main.async { result(value) }
          }
        } catch {
          let error = FlutterError(code: "storage", message: error.localizedDescription, details: nil)
          DispatchQueue.main.async { result(error) }
        }
      }
    }
  }

  private static func snapshotURL() throws -> URL {
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true
    )
    var folder = support.appendingPathComponent("BottleFlip", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try folder.setResourceValues(attributes)
    return folder.appendingPathComponent("data.json")
  }
}
