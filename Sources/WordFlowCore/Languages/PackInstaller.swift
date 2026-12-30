import CryptoKit
import CZlib
import Foundation

public enum InstallError: Error, Equatable {
    case offline, noSpace, badHash, server, damaged

    /// Says what to do next.
    public var message: String {
        switch self {
        case .offline: "No internet connection. Connect and try again."
        case .noSpace: "Not enough disk space. Free some up and try again."
        case .badHash: "The download was damaged. Try again."
        case .server: "The download didn’t finish. Try again."
        case .damaged: "This language is damaged. Download it again."
        }
    }
}

/// Checks, unpacks and installs a downloaded pack. The finished file appears in one step or not at all.
public struct PackInstaller: Sendable {
    public let folder: URL
    /// Work in progress lives here, on the same disk, so the last step is a rename.
    var workFolder: URL { folder.appending(path: ".partial", directoryHint: .isDirectory) }

    public init(folder: URL) { self.folder = folder }

    public static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Word Flow/Models", directoryHint: .isDirectory)
    }

    public func file(for pack: Pack) -> URL { folder.appending(path: pack.fileName) }

    public func isInstalled(_ pack: Pack) -> Bool { FileManager.default.fileExists(atPath: file(for: pack).path) }

    /// Clears whatever an interrupted download left behind.
    public func removeLeftovers() { try? FileManager.default.removeItem(at: workFolder) }

    public func remove(_ pack: Pack) throws { try FileManager.default.removeItem(at: file(for: pack)) }

    /// The download, the unpacked file (about a fifth larger) and some room to breathe.
    public func checkSpace(for pack: Pack) throws(InstallError) {
        var existing = folder
        while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" { existing.deleteLastPathComponent() }
        let values = try? existing.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free < pack.size * 5 / 2 + 50_000_000 { throw .noSpace }
    }

    /// `download` is consumed. Nothing is unpacked unless its hash is right.
    public func install(_ download: URL, as pack: Pack) throws {
        defer { try? FileManager.default.removeItem(at: download) }
        guard try Self.sha256(of: download) == pack.sha256 else { throw InstallError.badHash }
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        let unpacked = workFolder.appending(path: "\(UUID().uuidString).tzf")
        do {
            try Self.gunzip(download, to: unpacked)
            try Task.checkCancellation()
            _ = try FileManager.default.replaceItemAt(file(for: pack), withItemAt: unpacked)
        } catch {
            try? FileManager.default.removeItem(at: unpacked)
            throw Self.isFull(error) ? InstallError.noSpace : error
        }
    }

    static func isFull(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain { return error.code == Int(ENOSPC) }
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isFull) ?? false
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func gunzip(_ source: URL, to target: URL) throws {
        guard let input = gzopen(source.path, "rb") else { throw InstallError.damaged }
        defer { gzclose(input) }
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let count = gzread(input, &buffer, UInt32(buffer.count))
            guard count >= 0 else { throw InstallError.damaged }
            if count == 0 { break }
            try output.write(contentsOf: buffer[..<Int(count)])
        }
        // A file cut short reads as far as it goes, then reports it here.
        var status: Int32 = 0
        _ = gzerror(input, &status)
        guard status == Z_OK || status == Z_STREAM_END else { throw InstallError.damaged }
        try output.synchronize()
    }
}
