import Foundation
import Testing
@testable import MacCare

@Suite("Sviluppo — DeviceSupport, cache degli strumenti e pacchetti Swift in DerivedData")
struct DeveloperCleanupTests {
    let home: TemporaryHome
    let policy: SafetyPolicy
    let remover = SafeRemover()

    init() throws {
        home = try TemporaryHome()
        policy = home.policy
    }

    private func validated(_ relative: String, rule: String, category: CategoryID) throws -> ValidatedTarget {
        try policy.validateRemoval(of: home.path(relative), ruleID: rule, category: category).get()
    }

    private func execute(_ relatives: [String], rule: String, category: CategoryID, probe: StubProbe = .idle) async -> CleanupSummary {
        let logger = OperationLogger(fileURL: home.path("log/activity.json"))
        let items = relatives.map { PlannedRemoval(ruleID: rule, url: home.path($0), estimatedBytes: 0) }
        let plan = CleanupPlan(method: .deletePermanently, categories: [
            CategoryPlan(category: category, title: "Test", operation: .removeItems(items), estimatedBytes: nil, risks: [], isConfirmed: true),
        ])
        return await CleanupManager(policy: policy, probe: probe, logger: logger).execute(plan)
    }

    private static func probe(executables: Set<String> = [], commandLines: [String] = [], bundleIDs: Set<String> = []) -> StubProbe {
        StubProbe(result: RunningSoftwareSnapshot(bundleIdentifiers: bundleIDs, executableNames: executables, commandLines: commandLines, isReliable: true))
    }

    // MARK: DerivedData con dipendenze Swift Package

    @Test("DerivedData: i pacchetti Swift clonati da Xcode non bloccano la pulizia")
    func derivedDataWithSourcePackagesIsCertain() throws {
        let base = "Library/Developer/Xcode/DerivedData/App-abc"
        try home.write("\(base)/Build/Intermediates/a.o", bytes: 8192)
        try home.write("\(base)/SourcePackages/checkouts/swift-log/.git/HEAD")
        try home.write("\(base)/SourcePackages/checkouts/swift-log/Sources/Logging/Logging.swift")
        try home.write("\(base)/SourcePackages/repositories/swift-log-1a2b3c/HEAD")
        try home.mkdir("\(base)/SourcePackages/repositories/swift-log-1a2b3c/objects")
        try home.mkdir("\(base)/SourcePackages/repositories/swift-log-1a2b3c/refs")

        let inspection = remover.inspect(try validated(base, rule: "xcode.derivedData", category: .xcodeDerivedData))
        #expect(inspection.isCertain, "Motivo: \(inspection.uncertaintyReason ?? "-")")
    }

    @Test("DerivedData: un repository fuori dalle posizioni di Xcode resta un motivo di salto", arguments: [
        "SourcePackages/.git/HEAD",
        "SourcePackages/checkouts/.git/HEAD",
        "SourcePackages/checkouts/pkg/nested/.git/HEAD",
        "Progetto/.git/HEAD",
    ])
    func derivedDataRejectsOtherRepositories(gitFile: String) throws {
        let base = "Library/Developer/Xcode/DerivedData/App-abc"
        try home.write("\(base)/\(gitFile)")
        let inspection = remover.inspect(try validated(base, rule: "xcode.derivedData", category: .xcodeDerivedData))
        #expect(inspection.forbiddenFinding?.contains("repository Git") == true)
    }

    @Test("DerivedData: le estensioni vietate restano controllate anche dentro un pacchetto Swift")
    func forbiddenExtensionInsideCheckoutIsDetected() throws {
        let base = "Library/Developer/Xcode/DerivedData/App-abc"
        try home.write("\(base)/SourcePackages/checkouts/pkg/.git/HEAD")
        try home.write("\(base)/SourcePackages/checkouts/pkg/Tests/identity.p12")
        let inspection = remover.inspect(try validated(base, rule: "xcode.derivedData", category: .xcodeDerivedData))
        #expect(inspection.forbiddenFinding?.contains(".p12") == true)
    }

    @Test("Pattern dei repository consentiti: confronto per componenti esatti")
    func gitPatternMatching() {
        let policy = ForbiddenContentPolicy.derivedData
        #expect(policy.allowsGitRepository(at: ["App", "SourcePackages", "checkouts", "pkg"]))
        #expect(policy.allowsGitRepository(at: ["App", "SourcePackages", "repositories", "pkg-1"]))
        #expect(!policy.allowsGitRepository(at: ["App", "SourcePackages", "checkouts"]))
        #expect(!policy.allowsGitRepository(at: ["App", "SourcePackages", "checkouts", "pkg", "sub"]))
        #expect(!policy.allowsGitRepository(at: ["App", "sourcepackages", "checkouts", "pkg"]))
        #expect(!ForbiddenContentPolicy.standard.allowsGitRepository(at: ["pkg"]))
    }

    // MARK: DeviceSupport

    @Test("Nomi delle cartelle DeviceSupport")
    func parsesDeviceSupportNames() throws {
        let modern = try #require(DeviceSupportFolder("iPhone18,1 27.3 (24C5058a)"))
        #expect(modern.device == "iPhone18,1")
        #expect(modern.version == SemanticVersion(major: 27, minor: 3, patch: 0))
        #expect(modern.build == "24C5058a")
        let legacy = try #require(DeviceSupportFolder("17.0 (21A329) arm64e"))
        #expect(legacy.device == "")
        #expect(DeviceSupportFolder("Symbols") == nil)
        #expect(DeviceSupportFolder("iPhone18,1 27.3") == nil)
        #expect(DeviceSupportFolder("iPhone18,1 abc (24C5058a)") == nil)
        #expect(DeviceSupportFolder(".DS_Store") == nil)
    }

    @Test("DeviceSupport: conserva la versione più recente di ogni dispositivo")
    func keepsNewestPerDevice() {
        let names = [
            "iPhone18,1 27.3 (24C5037i)",
            "iPhone18,1 27.3 (24C5049f)",
            "iPhone18,1 27.3 (24C5058a)",
            "iPhone19,2 27.2.1 (24B156)",
            "iPhone17,5 26.4 (23E244)",
            "iPhone17,5 27.0 (24A437)",
            "16.4 (20E247)",
            "17.0 (21A329) arm64e",
            "Cartella sconosciuta",
        ]
        let removable = RetentionPolicy.keepNewestPerDevice.removableNames(names)
        #expect(removable == [
            "iPhone18,1 27.3 (24C5037i)",
            "iPhone18,1 27.3 (24C5049f)",
            "iPhone17,5 26.4 (23E244)",
            "16.4 (20E247)",
        ])
    }

    @Test("DeviceSupport: un'unica versione per dispositivo non viene mai proposta")
    func singleVersionIsKept() {
        #expect(RetentionPolicy.keepNewestPerDevice.removableNames(["iPhone18,1 27.3 (24C5058a)"]).isEmpty)
        #expect(RetentionPolicy.none.removableNames(["a", "b"]) == ["a", "b"])
    }

    @Test("DeviceSupport: le regole esistono per ogni piattaforma e conservano le versioni recenti")
    func deviceSupportRules() throws {
        let rules = policy.rules(for: .deviceSupport)
        #expect(Set(rules.map(\.rootRelativePath)) == [
            "Library/Developer/Xcode/iOS DeviceSupport",
            "Library/Developer/Xcode/watchOS DeviceSupport",
            "Library/Developer/Xcode/tvOS DeviceSupport",
            "Library/Developer/Xcode/visionOS DeviceSupport",
        ])
        #expect(rules.allSatisfy { $0.retention == .keepNewestPerDevice && $0.blockingBundleIDs.contains("com.apple.dt.Xcode") })
    }

    @Test("DeviceSupport: rimozione di una versione superata, Xcode chiuso")
    func removesOutdatedDeviceSupport() async throws {
        let old = "Library/Developer/Xcode/iOS DeviceSupport/iPhone18,1 27.3 (24C5037i)"
        let new = "Library/Developer/Xcode/iOS DeviceSupport/iPhone18,1 27.3 (24C5058a)"
        try home.write("\(old)/Symbols/usr/lib/dyld", bytes: 8192)
        try home.write("\(new)/Symbols/usr/lib/dyld", bytes: 8192)

        let summary = await execute([old], rule: "xcode.deviceSupport.ios", category: .deviceSupport)
        #expect(summary.outcomes.first?.status == .completed)
        #expect(!home.exists(old))
        #expect(home.exists(new))
        #expect(home.exists("Library/Developer/Xcode/iOS DeviceSupport"))
    }

    @Test("DeviceSupport: con Xcode aperto la pulizia viene saltata")
    func deviceSupportSkippedWhileXcodeRuns() async throws {
        let old = "Library/Developer/Xcode/iOS DeviceSupport/iPhone18,1 27.3 (24C5037i)"
        try home.write("\(old)/Symbols/a", bytes: 4096)
        let summary = await execute([old], rule: "xcode.deviceSupport.ios", category: .deviceSupport, probe: Self.probe(bundleIDs: ["com.apple.dt.Xcode"]))
        #expect(summary.outcomes.first?.status == .skipped)
        #expect(home.exists(old))
    }

    // MARK: Cache degli strumenti

    @Test("Cache degli strumenti: figli diretti consentiti", arguments: [
        ("Library/Caches/org.swift.swiftpm/repositories/swift-log-1a2b", "devcache.swiftpmRepositories"),
        ("Library/Caches/org.swift.swiftpm/artifacts/firebase", "devcache.swiftpmArtifacts"),
        ("Library/Caches/CocoaPods/Pods", "devcache.cocoapods"),
        (".npm/_cacache/content-v2", "devcache.npmCache"),
        (".npm/_npx/0a1b2c3d", "devcache.npx"),
        (".cache/uv/wheels-v5", "devcache.uv"),
        ("Library/Caches/pip/http-v2", "devcache.pip"),
        ("Library/Caches/dotslash/bc", "devcache.dotslash"),
        ("Library/Caches/Homebrew/downloads", "devcache.homebrew"),
    ])
    func developerCacheChildrenAreAllowed(relative: String, rule: String) throws {
        try home.write("\(relative)/file", bytes: 4096)
        let result = policy.validateRemoval(of: home.path(relative), ruleID: rule, category: .developerCaches)
        #expect(result.isSuccess, "\(relative): \(String(describing: result.failure))")
        #expect(policy.classify(home.path(relative)) == .cleanableItem(ruleID: rule))
    }

    @Test("Cache degli strumenti: le cartelle che le contengono non sono mai bersagli", arguments: [
        ".npm", ".cache", "Library/Caches/org.swift.swiftpm",
    ])
    func developerCacheParentsAreContainers(relative: String) throws {
        try home.mkdir(relative)
        #expect(policy.classify(home.path(relative)) == .container)
        let broadRule = AllowRule(id: "unsafe.home", category: .developerCaches, title: "Regola errata", rootRelativePath: "", note: "")
        let unsafePolicy = SafetyPolicy(home: home.url, rules: [broadRule], protectedAreas: SafetyPolicy.standardProtectedAreas, containerRelativePaths: SafetyPolicy.standardContainers)
        let parent = relative.split(separator: "/").first.map(String.init) ?? relative
        guard case .failure = unsafePolicy.validateRemoval(of: home.path(parent), ruleID: "unsafe.home", category: .developerCaches) else {
            Issue.record("\(parent) non deve essere rimovibile")
            return
        }
    }

    @Test("Cache degli strumenti: file di servizio di uv esclusi", arguments: ["CACHEDIR.TAG", ".gitignore", ".lock"])
    func uvServiceFilesAreExcluded(name: String) throws {
        try home.write(".cache/uv/\(name)")
        #expect(policy.validateRemoval(of: home.path(".cache/uv/\(name)"), ruleID: "devcache.uv", category: .developerCaches).failure == .excludedName(name))
    }

    @Test("SwiftPM: i mirror bare sono rimovibili")
    func swiftPMMirrorsAreCertain() throws {
        let mirror = "Library/Caches/org.swift.swiftpm/repositories/swift-log-1a2b"
        try home.write("\(mirror)/HEAD")
        try home.write("\(mirror)/objects/pack/pack-1.pack", bytes: 8192)
        try home.mkdir("\(mirror)/refs")
        let inspection = remover.inspect(try validated(mirror, rule: "devcache.swiftpmRepositories", category: .developerCaches))
        #expect(inspection.isCertain, "Motivo: \(inspection.uncertaintyReason ?? "-")")
    }

    @Test("Un programma avviato da npx blocca la pulizia di _npx")
    func npxRunningProgramBlocksCleanup() async throws {
        let item = ".npm/_npx/0a1b2c3d"
        try home.write("\(item)/node_modules/server/index.js")
        let probe = Self.probe(executables: ["node"], commandLines: ["node \(home.url.path)/.npm/_npx/0a1b2c3d/node_modules/.bin/mcp-server"])
        let summary = await execute([item], rule: "devcache.npx", category: .developerCaches, probe: probe)
        #expect(summary.outcomes.first?.status == .skipped)
        #expect(home.exists(item))
    }

    @Test("Uno strumento avviato con uvx blocca la pulizia della cache di uv")
    func uvxRunningProgramBlocksCleanup() async throws {
        let item = ".cache/uv/archive-v0"
        try home.write("\(item)/abc/bin/tool")
        let probe = Self.probe(executables: ["python3"], commandLines: ["\(home.url.path)/.cache/uv/archive-v0/abc/bin/python3 -m tool"])
        let summary = await execute([item], rule: "devcache.uv", category: .developerCaches, probe: probe)
        #expect(summary.outcomes.first?.status == .skipped)
        #expect(home.exists(item))
    }

    @Test("Cache di npm: rimozione con npm non in esecuzione")
    func removesNpmCache() async throws {
        try home.write(".npm/_cacache/content-v2/sha512/aa/file", bytes: 8192)
        try home.write(".npm/_logs/debug.log")
        let summary = await execute([".npm/_cacache/content-v2"], rule: "devcache.npmCache", category: .developerCaches)
        #expect(summary.outcomes.first?.status == .completed)
        #expect(!home.exists(".npm/_cacache/content-v2"))
        #expect(home.exists(".npm/_cacache"))
        #expect(home.exists(".npm/_logs/debug.log"), "Il resto di ~/.npm non viene toccato")
    }

    @Test("Le nuove categorie sono pulibili e dichiarano le sole regole della policy")
    func newCategoriesUsePolicyRules() throws {
        let categories = CategoryCatalog.categories(CatalogContext(policy: policy))
        for id in [CategoryID.deviceSupport, .developerCaches] {
            let category = try #require(categories.first { $0.id == id })
            #expect(category.action == .removeContents)
            #expect(Set(category.cleanableLocations.compactMap(\.kind.ruleID)) == Set(policy.rules(for: id).map(\.id)))
        }
    }

    // MARK: Versioni superate degli IDE (solo analisi)

    @Test("IDE: individua le versioni superate per prodotto")
    func outdatedIDEDirectories() {
        let names = [
            "WebStorm2026.1", "WebStorm2026.2", "WebStorm2026.3",
            "AndroidStudio2025.2.2", "AndroidStudio2026.3.1", "AndroidStudio2026.2.3",
            "AndroidStudioPreview2024.2", "AndroidStudioPreview2025.1",
            "IntelliJIdea2025.3",
            "Chrome", "GoogleUpdater", "Daemon", "Toolbox", "consentOptions",
        ]
        #expect(SystemDataInspector.outdatedIDEDirectories(names) == [
            "WebStorm2026.1", "WebStorm2026.2",
            "AndroidStudio2025.2.2", "AndroidStudio2026.2.3",
            "AndroidStudioPreview2024.2",
        ])
        #expect(SystemDataInspector.ideLeftoverSummary(["WebStorm2026.1", "WebStorm2026.2", "AndroidStudio2025.2.2"]) == "WebStorm (2 versioni), Android Studio (1 versione)")
    }

    @Test("IDE: le cartelle misurate restano protette o di sola analisi")
    func ideLocationsAreNeverCleanable() {
        let locations = CategoryCatalog.categories(CatalogContext(policy: policy)).flatMap(\.locations).filter { $0.id.contains(".ide.") }
        #expect(locations.count == 4)
        #expect(locations.allSatisfy { $0.kind.ruleID == nil })
        #expect(policy.classify(home.path("Library/Application Support/JetBrains/WebStorm2026.1")) == .protected(reason: "dati delle applicazioni"))
    }

    // MARK: Cartella temporanea dell'utente

    @Test("Cartella temporanea dell'utente: struttura /private/var/folders/xx/yyy")
    func userTemporaryRoot() throws {
        let root = try #require(SystemDataInspector.userTemporaryRoot())
        let parts = StorageMath.components(root.path)
        #expect(parts.count == 5)
        #expect(Array(parts.prefix(3)) == ["private", "var", "folders"])
        guard case .protected = policy.classify(root) else {
            Issue.record("La cartella temporanea è fuori dalla home e deve risultare protetta")
            return
        }
    }
}
