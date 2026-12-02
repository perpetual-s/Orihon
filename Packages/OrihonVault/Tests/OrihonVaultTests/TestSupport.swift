import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OrihonVault

/// A low iteration count keeps key derivation fast in tests; production uses the 600,000 default.
let fastConfiguration = VaultConfiguration(kdfIterations: 1_000)
let testPasscode = "correct horse battery"

/// A temporary directory owned by one test. Everything the test creates lives under `root`;
/// the owning suite calls `removeAll()` from its `deinit`.
final class Sandbox: Sendable {
    let root: URL
    let vaultDirectory: URL
    let documents: URL
    let secretStore = InMemoryDeviceSecretStore()
    let biometricStore = InMemoryBiometricKeyStore()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrihonVaultTests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = root.appendingPathComponent("Vault", isDirectory: true)
        documents = root.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }

    func openVault(
        secretStore: (any DeviceSecretStore)? = nil,
        configuration: VaultConfiguration = fastConfiguration
    ) throws -> Vault {
        try Vault(
            directory: vaultDirectory, secretStore: secretStore ?? self.secretStore,
            biometricKeyStore: biometricStore, configuration: configuration)
    }

    func unlockedVault(configuration: VaultConfiguration = fastConfiguration) throws -> Vault {
        let vault = try openVault(configuration: configuration)
        try vault.setPasscode(testPasscode)
        return vault
    }

    /// Creates `Documents/<title>` holding `files` (relative path to contents).
    func makeFolder(_ title: String, _ files: [String: Data]) throws -> URL {
        let folder = documents.appendingPathComponent(title, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeTree(files, under: folder)
        return folder
    }

    // The documented on-disk layout, spelled out so the tests pin it down.
    var itemsDirectory: URL { vaultDirectory.appendingPathComponent("items", isDirectory: true) }

    func itemDirectory(_ id: UUID) -> URL {
        itemsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func sealedFile(_ index: Int, of id: UUID) -> URL {
        itemDirectory(id).appendingPathComponent("f", isDirectory: true).appendingPathComponent(String(index))
    }

    func manifestFile(of id: UUID) -> URL {
        itemDirectory(id).appendingPathComponent("manifest")
    }

    func itemsDirectoryEntries() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: itemsDirectory.path)) ?? []
    }

    func documentsEntries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: documents.path).sorted()
    }
}

/// A small manga-like folder: two chapters, a non-image file, and Finder metadata that is not locked.
func sampleFiles() -> [String: Data] {
    [
        "Chapter 01/001.png": makePNG(width: 40, height: 60, shade: 1),
        "Chapter 01/002.png": makePNG(width: 80, height: 60, shade: 2),
        "Chapter 02/2.png": makePNG(width: 40, height: 60, shade: 3),
        "Chapter 02/10.png": makePNG(width: 40, height: 60, shade: 4),
        "notes.txt": Data("not an image".utf8),
    ]
}

func writeTree(_ files: [String: Data], under root: URL) throws {
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url)
    }
}

/// Every regular file under `root`, hidden ones included, keyed by "/"-separated relative path.
func readTree(_ root: URL) throws -> [String: Data] {
    var tree: [String: Data] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
        let url = root.appendingPathComponent(path)
        let type = try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        if type == .typeRegular {
            tree[path] = try Data(contentsOf: url)
        }
    }
    return tree
}

func makePNG(width: Int, height: Int, shade: UInt8) -> Data {
    makeImage(width: width, height: height, shade: shade, type: "public.png", orientation: nil)
}

func makeJPEG(width: Int, height: Int, orientation: Int) -> Data {
    makeImage(width: width, height: height, shade: 0, type: "public.jpeg", orientation: orientation)
}

private func makeImage(width: Int, height: Int, shade: UInt8, type: String, orientation: Int?) -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: CGFloat(shade) / 255, green: 0.5, blue: 0.25, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil)!
    let properties = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
    CGImageDestinationAddImage(destination, context.makeImage()!, properties)
    precondition(CGImageDestinationFinalize(destination))
    return output as Data
}

/// The ways a marker could show up on disk: UTF-8, UTF-16 either way round, or inside base64 at any alignment.
func encodedForms(of marker: String) -> [Data] {
    let utf8 = Data(marker.utf8)
    var forms = [utf8, marker.data(using: .utf16LittleEndian)!, marker.data(using: .utf16BigEndian)!]
    for offset in 0..<3 {
        let encoded = Array((Data(repeating: 0, count: offset) + utf8).base64EncodedString().utf8)
        // Drop the quantum mixed with the padding bytes and the possibly partial last quantum.
        let start = offset == 0 ? 0 : 4
        forms.append(Data(encoded[start..<(encoded.count - 4)]))
    }
    return forms
}

/// Collects values from `@Sendable` callbacks and concurrent work.
final class Recorder<Value: Sendable>: @unchecked Sendable {
    // `recorded` is only touched under `lock`.
    private let lock = NSLock()
    private var recorded: [Value] = []

    func record(_ value: Value) {
        lock.withLock { recorded.append(value) }
    }

    var values: [Value] {
        lock.withLock { recorded }
    }
}
