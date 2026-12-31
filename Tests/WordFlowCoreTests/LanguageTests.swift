import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import WordFlowCore

struct CatalogueTests {
    private let catalogue = Catalogue.shared

    @Test func everyLanguageAppearsOnce() {
        let codes = catalogue.languages.map(\.code)
        #expect(Set(codes).count == codes.count)
        #expect(codes.count == 94)
        #expect(catalogue.packs.count == 37)
    }

    @Test func entriesAreComplete() {
        for pack in catalogue.packs {
            #expect(pack.sha256.count == 64 && pack.sha256.allSatisfy(\.isHexDigit))
            #expect(pack.size > 20_000_000)
            #expect(!pack.languages.isEmpty)
            #expect(pack.languages.allSatisfy { !$0.name.isEmpty && !$0.nativeName.isEmpty })
        }
    }

    @Test func chosenPacks() {
        #expect(catalogue.pack(containing: "bn")?.id == "bn")
        #expect(catalogue.pack(containing: "fa")?.id == "fa")
        #expect(catalogue.pack(containing: "en")?.id == Catalogue.bundledPack)
        #expect(!catalogue.packs.contains { $0.id == "en-fa" })
        #expect(catalogue.packs.first { $0.id == "en-ru-uk" }?.sha256 == "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53")
    }

    @Test func downloadAddressIsPinned() {
        let url = catalogue.downloadURL(for: catalogue.pack(containing: "de")!)
        #expect(url.absoluteString == "https://huggingface.co/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models/fr-de.tzf.gz")
    }

    @Test func searchMatchesNamesAndCodes() {
        func found(_ query: String) -> Set<String> { Set(catalogue.languages.filter { $0.matches(query) }.map(\.code)) }
        #expect(found("persian") == ["fa"])
        #expect(found("فارسی") == ["fa"])
        #expect(found("espanol") == ["es"])
        #expect(found("DE").contains("de"))
        #expect(found("ar-eg") == ["ar-EG"])
        #expect(found("arabic").count == 12)
        #expect(found("zzz").isEmpty)
    }
}

/// Serves prepared bytes, an error, or waits until cancelled.
private final class FakeDownloader: PackDownloading {
    enum Behaviour: Sendable { case data(Data), fail(InstallError), hang }
    let behaviour: Mutex<Behaviour>
    let started = Mutex(0)
    init(_ behaviour: Behaviour) { self.behaviour = Mutex(behaviour) }

    func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        started.withLock { $0 += 1 }
        progress(0.5)
        switch behaviour.withLock({ $0 }) {
        case .fail(let error): throw error
        case .hang:
            try await Task.sleep(for: .seconds(60))
            throw InstallError.server
        case .data(let data):
            let file = URL.temporaryDirectory.appending(path: "wordflow-test-\(UUID().uuidString)")
            try data.write(to: file)
            return file
        }
    }
}

@MainActor
struct LanguageStoreTests {
    private let folder = URL.temporaryDirectory.appending(path: "wordflow-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let content = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })

    private func gzip(_ data: Data) throws -> Data {
        let file = URL.temporaryDirectory.appending(path: "wordflow-test-\(UUID().uuidString)")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/gzip")
        process.arguments = ["-c", file.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        return try pipe.fileHandleForReading.readToEnd() ?? Data()
    }

    private func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private func store(_ downloader: FakeDownloader, sha256: String, size: Int64 = 1000) -> (LanguageStore, Pack) {
        let bundled = Pack(id: Catalogue.bundledPack, size: 1, sha256: "", languages: [Language(code: "en", name: "English", nativeName: "English")])
        let pack = Pack(id: "fr-de", size: size, sha256: sha256, languages: [
            Language(code: "fr", name: "French", nativeName: "Français"), Language(code: "de", name: "German", nativeName: "Deutsch"),
        ])
        let store = LanguageStore(
            catalogue: Catalogue(revision: "test", packs: [bundled, pack]), bundled: URL(filePath: "/none"),
            installer: PackInstaller(folder: folder), downloader: downloader)
        return (store, pack)
    }

    private var files: [String] { (try? FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0 != ".partial" }) ?? [] }
    private func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    @Test func installsAndRemoves() async throws {
        defer { cleanUp() }
        let gzipped = try gzip(content)
        let (store, pack) = store(FakeDownloader(.data(gzipped)), sha256: hash(gzipped))
        #expect(store.installedLanguages.map(\.code) == ["en"])
        store.download(pack)
        #expect(store.state(of: pack) == .downloading(0))
        await store.finishDownload(of: pack)
        #expect(store.state(of: pack) == .installed)
        #expect(store.installedLanguages.map(\.code) == ["en", "fr", "de"])
        #expect(try Data(contentsOf: store.model(for: pack).file) == content)
        #expect(files == ["fr-de.tzf"])

        // A new launch finds it again.
        let (relaunched, _) = self.store(FakeDownloader(.hang), sha256: "")
        #expect(relaunched.state(of: pack) == .installed)

        store.remove(pack)
        #expect(store.state(of: pack) == .available)
        #expect(files.isEmpty)
    }

    @Test func wrongHashInstallsNothingAndCanBeRetried() async throws {
        defer { cleanUp() }
        let gzipped = try gzip(content)
        let downloader = FakeDownloader(.data(gzipped + Data([0])))
        let (store, pack) = store(downloader, sha256: hash(gzipped))
        store.download(pack)
        await store.finishDownload(of: pack)
        #expect(store.state(of: pack) == .failed(.badHash))
        #expect(files.isEmpty)

        downloader.behaviour.withLock { $0 = .data(gzipped) }
        store.download(pack)
        await store.finishDownload(of: pack)
        #expect(store.state(of: pack) == .installed)
    }

    @Test func cutShortArchiveInstallsNothing() async throws {
        defer { cleanUp() }
        let cut = try gzip(content).prefix(2000)
        let (store, pack) = store(FakeDownloader(.data(cut)), sha256: hash(cut))
        store.download(pack)
        await store.finishDownload(of: pack)
        #expect(store.state(of: pack) == .failed(.damaged))
        #expect(files.isEmpty)
    }

    @Test func cancelLeavesNothingBehind() async throws {
        defer { cleanUp() }
        let downloader = FakeDownloader(.hang)
        let (store, pack) = store(downloader, sha256: "")
        store.download(pack)
        while downloader.started.withLock({ $0 }) == 0 { await Task.yield() }
        store.cancelDownload(of: pack)
        await store.finishDownload(of: pack)
        #expect(store.state(of: pack) == .available)
        #expect(files.isEmpty)
    }

    @Test func leftoversOfACrashAreCleared() throws {
        defer { cleanUp() }
        let partial = folder.appending(path: ".partial")
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try content.write(to: partial.appending(path: "half.tzf"))
        let (store, pack) = store(FakeDownloader(.hang), sha256: "")
        #expect(store.state(of: pack) == .available)
        #expect(files.isEmpty)
    }

    @Test func noNetworkIsReported() async {
        let (store, pack) = store(FakeDownloader(.fail(.offline)), sha256: "")
        store.download(pack)
        await store.finishDownload(of: pack)
        #expect(store.state(of: pack) == .failed(.offline))
    }

    @Test func fullDiskStopsBeforeDownloading() async {
        let downloader = FakeDownloader(.hang)
        let (store, pack) = store(downloader, sha256: "", size: 1 << 50)
        store.download(pack)
        await store.finishDownload(of: pack)
        #expect(store.state(of: pack) == .failed(.noSpace))
        #expect(downloader.started.withLock { $0 } == 0)
        #expect(PackInstaller.isFull(CocoaError(.fileWriteOutOfSpace)))
    }

    @Test func bundledPackCannotBeRemoved() {
        let (store, _) = store(FakeDownloader(.hang), sha256: "")
        store.remove(store.catalogue.packs[0])
        store.markDamaged(store.catalogue.packs[0])
        #expect(store.state(of: store.catalogue.packs[0]) == .installed)
    }

    @Test func onlyEnglishIsBuiltInUntilMoreIsAdded() throws {
        func store(added: Set<String> = []) -> LanguageStore {
            LanguageStore(bundled: URL(filePath: "/none"), added: added, installer: PackInstaller(folder: folder), downloader: FakeDownloader(.hang))
        }
        let fresh = store()
        #expect(fresh.installedLanguages.map(\.code) == ["en"])
        #expect(fresh.catalogue.languages.filter(fresh.isOptional).map(\.code) == ["ru", "uk"])
        let russian = try #require(fresh.catalogue.language("ru"))
        #expect(fresh.state(of: russian) == .available)

        fresh.add(russian)
        #expect(fresh.installedLanguages.map(\.code) == ["en", "ru"])
        #expect(store(added: fresh.added).installedLanguages.map(\.code) == ["en", "ru"])

        fresh.remove(russian)
        #expect(fresh.installedLanguages.map(\.code) == ["en"])
    }

    @Test func onlyOptionalLanguagesCanBeAdded() throws {
        let (store, pack) = store(FakeDownloader(.hang), sha256: "")
        store.add(pack.languages[0])
        store.add(try #require(store.catalogue.language("en")))
        #expect(store.added.isEmpty)
        #expect(store.installedLanguages.map(\.code) == ["en"])
    }

    @Test func addedLanguagesAreRemembered() throws {
        // Always the same name: macOS keeps an empty file for each one.
        let suite = "wordflow-test"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).addedLanguages.isEmpty)
        AppSettings(defaults: defaults).addedLanguages = ["uk", "ru"]
        #expect(AppSettings(defaults: defaults).addedLanguages == ["ru", "uk"])
    }

    @Test func damagedPackIsOfferedAgain() async throws {
        defer { cleanUp() }
        let gzipped = try gzip(content)
        let (store, pack) = store(FakeDownloader(.data(gzipped)), sha256: hash(gzipped))
        store.download(pack)
        await store.finishDownload(of: pack)
        store.markDamaged(pack)
        #expect(store.state(of: pack) == .failed(.damaged))
        #expect(files.isEmpty)
    }
}

/// The real engine must refuse a broken file with an error, not crash.
struct EngineTests {
    @Test func damagedModelIsAnError() async throws {
        let file = URL.temporaryDirectory.appending(path: "wordflow-test-\(UUID().uuidString).tzf")
        try Data("TZF7 not a model".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let engine = TinyASREngine(vad: URL(filePath: "vendor/models/silero_vad.onnx"))
        await #expect(throws: EngineError.self) { try await engine.load(SpeechModel(id: "x", file: file, codes: ["en"])) }
        await #expect(throws: EngineError.self) { try await engine.transcribe([0], language: "en", words: []) }
    }
}
