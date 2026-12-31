import Foundation
import Observation

/// Which languages are on this Mac, and the downloads in progress.
@MainActor @Observable
public final class LanguageStore {
    public enum State: Equatable, Sendable {
        case available
        case downloading(Double)
        case installed
        case failed(InstallError)
    }

    public let catalogue: Catalogue
    public private(set) var states: [Pack.ID: State] = [:]
    /// The optional languages (see `isOptional`) the user has added.
    public private(set) var added: Set<String>
    @ObservationIgnored private let installer: PackInstaller
    @ObservationIgnored private let downloader: any PackDownloading
    @ObservationIgnored private let bundled: URL
    @ObservationIgnored private var downloads: [Pack.ID: Task<Void, Never>] = [:]

    /// `bundled` is the folder of models inside the app.
    public init(
        catalogue: Catalogue = .shared, bundled: URL, added: Set<String> = [],
        installer: PackInstaller = PackInstaller(folder: PackInstaller.defaultFolder),
        downloader: any PackDownloading = PackDownloader()
    ) {
        self.catalogue = catalogue
        self.bundled = bundled
        self.added = added
        self.installer = installer
        self.downloader = downloader
        installer.removeLeftovers()
        for pack in catalogue.packs {
            states[pack.id] = isBundled(pack) || installer.isInstalled(pack) ? .installed : .available
        }
    }

    public func isBundled(_ pack: Pack) -> Bool { pack.id == Catalogue.bundledPack }
    public func state(of pack: Pack) -> State { states[pack.id] ?? .available }

    /// English shares its file with languages few people need. Those are listed as available until the user adds them.
    public func isOptional(_ language: Language) -> Bool {
        language.code != Catalogue.fallbackLanguage && catalogue.pack(containing: language.code).map(isBundled) == true
    }

    public func state(of language: Language) -> State {
        if isOptional(language), !added.contains(language.code) { return .available }
        return catalogue.pack(containing: language.code).map { state(of: $0) } ?? .available
    }

    /// Instant, because the file is already here.
    public func add(_ language: Language) {
        if isOptional(language) { added.insert(language.code) }
    }

    public func remove(_ language: Language) { added.remove(language.code) }

    /// Sorted by name, the way they are listed everywhere.
    public var installedLanguages: [Language] {
        catalogue.languages.filter { state(of: $0) == .installed }.sorted { $0.name < $1.name }
    }

    public func model(for pack: Pack) -> SpeechModel {
        let file = isBundled(pack) ? bundled.appending(path: pack.fileName) : installer.file(for: pack)
        return SpeechModel(id: pack.id, file: file, codes: pack.languages.map(\.code))
    }

    public func download(_ pack: Pack) {
        switch state(of: pack) {
        case .installed, .downloading: return
        case .available, .failed: break
        }
        states[pack.id] = .downloading(0)
        downloads[pack.id] = Task {
            let result = await fetch(pack)
            downloads[pack.id] = nil
            states[pack.id] = result
        }
    }

    public func cancelDownload(of pack: Pack) { downloads[pack.id]?.cancel() }

    public func remove(_ pack: Pack) {
        guard !isBundled(pack), downloads[pack.id] == nil else { return }
        try? installer.remove(pack)
        states[pack.id] = installer.isInstalled(pack) ? .installed : .available
    }

    /// The engine could not use this pack: take it away and offer it again.
    public func markDamaged(_ pack: Pack) {
        guard !isBundled(pack) else { return }
        try? installer.remove(pack)
        states[pack.id] = .failed(.damaged)
    }

    /// Waits for a download to end. For tests.
    func finishDownload(of pack: Pack) async { await downloads[pack.id]?.value }

    private func fetch(_ pack: Pack) async -> State {
        do {
            try installer.checkSpace(for: pack)
            let file = try await downloader.download(catalogue.downloadURL(for: pack)) { [weak self] fraction in
                Task { @MainActor in self?.advance(pack, to: fraction) }
            }
            try await Self.install(file, pack, installer)
            return .installed
        } catch let error as InstallError {
            return .failed(error)
        } catch is CancellationError {
            return .available
        } catch {
            return .failed(PackInstaller.isFull(error) ? .noSpace : .server)
        }
    }

    private func advance(_ pack: Pack, to fraction: Double) {
        guard case .downloading(let shown) = state(of: pack), downloads[pack.id] != nil, fraction > shown else { return }
        states[pack.id] = .downloading(fraction)
    }

    /// Hashing and unpacking take a moment, so not on the main thread.
    @concurrent private static func install(_ file: URL, _ pack: Pack, _ installer: PackInstaller) async throws {
        do { try Task.checkCancellation() } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        try installer.install(file, as: pack)
    }
}
