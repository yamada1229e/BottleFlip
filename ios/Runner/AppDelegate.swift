import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private static let storage = DispatchQueue(label: "bottleflip.storage")

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerBackupChannel(engineBridge.applicationRegistrar.messenger())
    let channel = FlutterMethodChannel(
      name: "bottleflip/local",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "pickBackup" {
        let limit = call.arguments as? Int ?? 0
        let text = UIPasteboard.general.string
        if let text, text.utf8.count > limit {
          result(FlutterError(code: "backup_limit", message: "Backup is too large", details: nil))
        } else {
          result(text)
        }
        return
      }
      guard call.method == "load" || call.method == "save" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let write = call.arguments as? [String: Any]
      Self.storage.async {
        do {
          let url = try Self.snapshotURL()
          let value = try Self.readSnapshot(at: url)
          if call.method == "save" {
            let expected: Data?
            switch write?["expected"] {
            case let text as String: expected = Data(text.utf8)
            case let bytes as FlutterStandardTypedData: expected = bytes.data
            case is NSNull, nil: expected = nil
            default: throw CocoaError(.fileWriteUnknown)
            }
            guard let incoming = write?["snapshot"] as? String else {
              throw CocoaError(.fileWriteUnknown)
            }
            guard value == expected else {
              DispatchQueue.main.async { result(false) }
              return
            }
            try Data(incoming.utf8).write(to: url, options: .atomic)
            DispatchQueue.main.async { result(true) }
          } else {
            DispatchQueue.main.async { result(value.map { FlutterStandardTypedData(bytes: $0) }) }
          }
        } catch {
          let error = FlutterError(code: "storage", message: "Local storage operation failed", details: nil)
          DispatchQueue.main.async { result(error) }
        }
      }
    }
  }

  private var backupResult: FlutterResult?
  private var backupExporting = false
  private var backupReading = false
  private let backupIO = DispatchQueue(label: "bottleflip.backup")
  // Accessed only on backupIO. The URL stays scoped until Dart closes the stream.
  private var backupSource: (URL, FileHandle)?

  private func registerBackupChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "bottleflip/backup", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "directory":
        do {
          result(try Self.exportDirectory().path)
        } catch {
          result(Self.backupError())
        }
      case "open", "export":
        self.presentBackupPicker(path: call.arguments as? String, exporting: call.method == "export", result: result)
      case "read":
        self.backupIO.async {
          do {
            guard let input = self.backupSource?.1 else { throw CocoaError(.fileReadUnknown) }
            let data = try input.read(upToCount: 64 * 1024)
            let chunk = data.flatMap { $0.isEmpty ? nil : FlutterStandardTypedData(bytes: $0) }
            DispatchQueue.main.async { result(chunk) }
          } catch {
            DispatchQueue.main.async { result(Self.backupError()) }
          }
        }
      case "close":
        self.backupIO.async {
          if let (url, input) = self.backupSource {
            self.backupSource = nil
            try? input.close()
            url.stopAccessingSecurityScopedResource()
          }
          DispatchQueue.main.async {
            self.backupReading = false
            result(nil)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func presentBackupPicker(path: String?, exporting: Bool, result: @escaping FlutterResult) {
    let presentationRoot = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)?.rootViewController
    guard backupResult == nil, !backupReading, var presenter = presentationRoot else {
      result(FlutterError(code: "backup_file", message: "Backup picker unavailable", details: nil))
      return
    }
    while let presented = presenter.presentedViewController { presenter = presented }
    let picker: UIDocumentPickerViewController
    if exporting {
      guard let path else {
        result(FlutterError(code: "backup_file", message: "Backup file missing", details: nil))
        return
      }
      let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
      let destination = file.deletingLastPathComponent()
      guard let root = try? Self.exportDirectory().resolvingSymlinksInPath(),
            destination.deletingLastPathComponent().path == root.path,
            destination.lastPathComponent.hasPrefix("bottleflip-export-"),
            (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      else {
        result(Self.backupError())
        return
      }
      picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    } else {
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .plainText], asCopy: false)
    }
    backupResult = result
    backupExporting = exporting
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let result = backupResult
    backupResult = nil
    if backupExporting {
      result?(!urls.isEmpty)
    } else if let file = urls.first {
      backupReading = true
      backupIO.async {
        guard file.startAccessingSecurityScopedResource() else {
          DispatchQueue.main.async {
            self.backupReading = false
            result?(Self.backupError())
          }
          return
        }
        var coordinatorError: NSError?
        var opened: FileHandle?
        var size: Int?
        NSFileCoordinator(filePresenter: nil).coordinate(
          readingItemAt: file, options: .withoutChanges, error: &coordinatorError
        ) { url in
          opened = try? FileHandle(forReadingFrom: url)
          size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        }
        guard coordinatorError == nil, let input = opened else {
          try? opened?.close()
          file.stopAccessingSecurityScopedResource()
          DispatchQueue.main.async {
            self.backupReading = false
            result?(Self.backupError())
          }
          return
        }
        self.backupSource = (file, input)
        let length = size.map { $0 as Any } ?? NSNull()
        DispatchQueue.main.async { result?(["length": length]) }
      }
    } else {
      result?(nil)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let result = backupResult
    backupResult = nil
    result?(nil)
  }

  private static func backupError() -> FlutterError {
    FlutterError(code: "backup_file", message: "Could not access the selected backup file", details: nil)
  }

  private static func exportDirectory() throws -> URL {
    var directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("bottleflip-exports", isDirectory: true)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.complete]
    )
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    return directory
  }

  private static func readSnapshot(at url: URL) throws -> Data? {
    do {
      return try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
      return nil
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
