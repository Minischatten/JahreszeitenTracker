import Foundation
import CryptoKit
import zlib

@main
struct TrackerCoreTests {
    static var checks = 0
    static func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { fatalError(message) }
    }
    static func rejects(_ message: String, _ operation: () throws -> Void) {
        do { try operation(); fatalError("Should reject: \(message)") }
        catch { checks += 1 }
    }
    static func integer(_ value: Int64) -> [UInt8] {
        [0xd3] + (0..<8).reversed().map { UInt8(truncatingIfNeeded: UInt64(bitPattern: value) >> ($0 * 8)) }
    }
    static func document(g: Int64 = 75_695_793, ticks: Int64 = 639_263_913_480_000_000,
                         b: Int64 = 75_696_750, s: Int64 = 0, version: Int64 = 347) -> [UInt8] {
        [0xc1, 21] + integer(s) + [16] + integer(ticks) + [0] + integer(version)
            + [18] + integer(b) + [15] + integer(g) + [0xc8]
    }
    static func gzip(_ bytes: [UInt8]) -> Data {
        var stream = z_stream()
        precondition(deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY,
                                  ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK)
        defer { deflateEnd(&stream) }
        return bytes.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress!)
            stream.avail_in = uInt(input.count)
            var out = [UInt8](repeating: 0, count: Int(deflateBound(&stream, uLong(input.count))))
            out.withUnsafeMutableBytes { buffer in
                stream.next_out = buffer.bindMemory(to: Bytef.self).baseAddress!
                stream.avail_out = uInt(buffer.count)
                precondition(deflate(&stream, Z_FINISH) == Z_STREAM_END)
            }
            return Data(out.prefix(Int(stream.total_out)))
        }
    }
    static func main() throws {
        try real350RegressionTests()
        try real352RegressionTests()
        try real354RegressionTests()
        try real357RegressionTests()
        for index in [0, 5, 6, 8, 9, 42, Int.max] {
            check(FT2SaveAccess.isAreaFilename("farm_16_\(index).data", slot: 16), "dynamic plot index \(index)")
        }
        for name in ["farm_16.data", "farm_160_8.data", "farm_16_-1.data", "farm_16_08.data",
                     "farm_16_+8.data", "farm_16_8.data.bak", "farm_16_8_extra.data",
                     "farm_16_999999999999999999999999.data", "farm_16_８.data"] {
            check(!FT2SaveAccess.isAreaFilename(name, slot: 16), "reject noncanonical area filename")
        }
        try versionCompatibilityTests()
        let reference = try FT2SaveParser.parse(gzip(document()), sourceName: "fixture")
        check(reference.state(at: reference.savedAt) == SeasonState(seasonIndex: 0, remaining: 957), "initial state")
        check(reference.state(at: reference.savedAt.addingTimeInterval(957)) == SeasonState(seasonIndex: 1, remaining: 1020), "exact boundary")
        check(reference.state(at: reference.savedAt.addingTimeInterval(3576)) == SeasonState(seasonIndex: 3, remaining: 441), "offline measured result")
        for cycles in [0, 1, 100, 100_000] {
            check(reference.state(at: reference.savedAt.addingTimeInterval(Double(cycles) * 4080)) == SeasonState(seasonIndex: 0, remaining: 957), "long intervals")
        }
        check(reference.state(at: reference.savedAt.addingTimeInterval(-64)) == SeasonState(seasonIndex: 3, remaining: 1), "negative elapsed")
        for seconds in [-1020.0, -1, 0, 1, 957, 1020, 1_000_000] {
            let state = reference.state(at: reference.savedAt.addingTimeInterval(seconds))
            check((0..<4).contains(state.seasonIndex) && state.remaining > 0 && state.remaining <= 1020, "bounds")
        }
        check(ReferenceUpdate.decision(candidate: reference, previous: nil) == .accept, "first import")
        check(ReferenceUpdate.decision(candidate: reference, previous: reference) == .unchanged, "equal import")
        let old = SaveReference(gameTime: reference.gameTime, savedTicks: reference.savedTicks - 10_000_000,
                                nextBoundary: reference.nextBoundary, seasonIndex: 0, sourceName: "old")
        check(ReferenceUpdate.decision(candidate: old, previous: reference) == .older, "rollback refused")
        check(ReferenceUpdate.decision(candidate: reference, previous: old) == .accept, "newer accepted")
        let conflict = SaveReference(gameTime: reference.gameTime + 1, savedTicks: reference.savedTicks,
                                     nextBoundary: reference.nextBoundary, seasonIndex: 0, sourceName: "conflict")
        check(ReferenceUpdate.decision(candidate: conflict, previous: reference) == .conflict, "conflict refused")
        let encoded = try JSONEncoder().encode(reference)
        check(try JSONDecoder().decode(SaveReference.self, from: encoded) == reference, "reference persistence")
        for (label, bytes) in [
            ("older unknown version", document(version: 346)), ("season", document(s: 4)),
            ("past boundary", document(b: 75_695_793)), ("far boundary", document(b: 75_696_814)),
            ("missing field", [0xc1, 0] + integer(347) + [0xc8]),
            ("truncated structure", Array(document().dropLast())),
            ("duplicate field", Array(document().dropLast()) + [15] + integer(0) + [0xc8]),
            ("unsupported type", Array(document().dropLast()) + [40, 0xd9, 0, 0xc8]),
            ("trailing document", document() + [0]),
            ("depth", Array(document().dropLast()) + [40] + Array(repeating: 0xc7, count: 65) + Array(repeating: 0xc8, count: 66))
        ] { rejects(label) { _ = try FT2SaveParser.parse(gzip(bytes), sourceName: label) } }
        let good = gzip(document())
        rejects("truncated gzip") { _ = try FT2SaveParser.parse(good.dropLast(), sourceName: "bad") }
        var corrupt = good; corrupt[corrupt.count - 8] ^= 1
        rejects("CRC") { _ = try FT2SaveParser.parse(corrupt, sourceName: "bad") }
        rejects("gzip trailing") { _ = try FT2SaveParser.parse(good + Data([0]), sourceName: "bad") }
        rejects("compressed limit") { _ = try FT2SaveParser.parse(Data(repeating: 0, count: FT2SaveParser.maximumCompressedSize + 1), sourceName: "bad") }
        rejects("future date") { _ = try FT2SaveParser.parse(good, sourceName: "bad", now: reference.savedAt.addingTimeInterval(-301)) }

        // Fixtures below are synthetic and written ONLY under a fresh temporary directory.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("FT2TrackerTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        try good.write(to: temp.appendingPathComponent("farm_0_0.data"))
        try gzip(document(ticks: reference.savedTicks + 10_000_000)).write(to: temp.appendingPathComponent("farm_0_5.data"))
        try gzip(document(ticks: reference.savedTicks + 20_000_000)).write(to: temp.appendingPathComponent("farm_0_4.data.bak"))
        let newest = try FT2SaveAccess.newest(in: temp, slot: 0, now: Date())
        check(newest?.savedTicks == reference.savedTicks + 10_000_000, "embedded timestamp ordering / .bak excluded")
        check(try FT2SaveAccess.newest(in: temp, slot: 1, now: Date()) == nil, "slot isolation")
        try Data([0, 1]).write(to: temp.appendingPathComponent("farm_0_5.data"))
        check(try FT2SaveAccess.newest(in: temp, slot: 0, now: Date())?.savedTicks == reference.savedTicks, "invalid candidate fallback")
        try gzip(document(g: reference.gameTime + 1)).write(to: temp.appendingPathComponent("farm_0_1.data"))
        rejects("equal timestamp conflict") { _ = try FT2SaveAccess.newest(in: temp, slot: 0, now: Date()) }
        try FileManager.default.createSymbolicLink(at: temp.appendingPathComponent("farm_1_0.data"),
                                                  withDestinationURL: temp.appendingPathComponent("farm_0_0.data"))
        rejects("symlink") { _ = try FT2SaveAccess.readOnlySnapshot(temp.appendingPathComponent("farm_1_0.data")) }

        // Optional read-only verification against all supplied historical measurement files.
        if CommandLine.arguments.count > 1 {
            let folder = URL(fileURLWithPath: CommandLine.arguments[1])
            let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)!
            var measured = 0
            for case let file as URL in enumerator where file.lastPathComponent.hasPrefix("farm_0_") && file.pathExtension == "data" {
                let before = SHA256.hash(data: try FT2SaveAccess.readOnlySnapshot(file))
                let parsed = try FT2SaveParser.parse(FT2SaveAccess.readOnlySnapshot(file), sourceName: file.lastPathComponent)
                check(parsed.nextBoundary % 1020 == 510, "measured season lattice")
                check(parsed.state(at: parsed.savedAt).remaining == Double(parsed.nextBoundary - parsed.gameTime), "measured rest time")
                let after = SHA256.hash(data: try FT2SaveAccess.readOnlySnapshot(file))
                check(before == after, "original save unchanged")
                measured += 1
            }
            print("Read-only measurement files checked: \(measured)")
        }
        try catalogTests(reference: reference)
        if CommandLine.arguments.count > 2 {
            let root = URL(fileURLWithPath: CommandLine.arguments[2])
            let files = [root.appendingPathComponent("farms.mlk")] + (try FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent("farms"), includingPropertiesForKeys: nil)).filter { $0.pathExtension == "data" }
            let hashes = try files.map { SHA256.hash(data: try FT2SaveAccess.readOnlySnapshot($0)) }
            let readings = try FT2SaveAccess.catalog(in: root, now: Date())
            let liveMetadata = try FT2MetadataParser.parse(FT2SaveAccess.readOnlySnapshot(root.appendingPathComponent("farms.mlk")))
            check(readings.map(\.metadata) == liveMetadata, "live catalog matches current registry rather than historical slot assumptions")
            check(readings.allSatisfy { reading in
                guard let reference = reading.reference else { return true }
                return reference.savedTicks >= reading.metadata.creationTime
            }, "live references do not predate farm creation")
            for (file, hash) in zip(files, hashes) {
                check(try SHA256.hash(data: FT2SaveAccess.readOnlySnapshot(file)) == hash, "live files unchanged")
            }
            print("Read-only live catalog: \(readings.map { "\($0.metadata.slotIndex): \($0.metadata.name)" })")
        }
        print("Passed \(checks) checks")
    }

    static func real350RegressionTests() throws {
        check(FT2VersionPolicy.confirmed == [347, 350, 352, 354, 357], "only empirically approved versions confirmed")
        check(!FT2VersionPolicy.isConfirmed(348) && !FT2VersionPolicy.isConfirmed(349)
              && FT2VersionPolicy.mayRead(348) && FT2VersionPolicy.mayRead(349), "intermediate versions remain unconfirmed probes")
        // Anonymized projections of original 350 snapshots analysed on 2026-10-10.
        // Preserve real timing values and actual UInt16/UInt32/Int64 wire types.
        let values: [(Int64, Int64, Int64, UInt8)] = [
            (76_561_036, 639_272_566_090_000_000, 76_561_710, 0),
            (76_562_422, 639_272_579_750_000_000, 76_562_730, 1),
            (76_562_732, 639_272_582_810_000_000, 76_563_750, 2),
            (76_563_152, 639_272_587_020_000_000, 76_563_750, 2)]
        func uint32(_ value: Int64) -> [UInt8] {
            [0xce] + (0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        let bytes = values.map { g, ticks, boundary, season in
            gzip([0xc1, 0, 0xcd, 1, 94, 15] + uint32(g) + [16] + integer(ticks)
                 + [18] + uint32(boundary) + [21, season, 0xc8])
        }
        let now = try TrackerClock.date(ticks: values.last!.1).addingTimeInterval(60)
        let references = try bytes.enumerated().map { try FT2SaveParser.parse($0.element, sourceName: "real-350-\($0.offset)", now: now) }
        for (index, reference) in references.enumerated() {
            let expected = values[index]
            check(reference.version == 350 && reference.gameTime == expected.0 && reference.savedTicks == expected.1
                  && reference.nextBoundary == expected.2 && reference.seasonIndex == Int(expected.3), "real 350 scalar values preserved")
            check(reference.state(at: reference.savedAt) == SeasonState(seasonIndex: Int(expected.3), remaining: Double(expected.2 - expected.0)), "real 350 saved season and rest reproduced")
            check(reference.state(at: reference.savedAt.addingTimeInterval(Double(expected.2 - expected.0)))
                  == SeasonState(seasonIndex: (Int(expected.3) + 1) % 4, remaining: 1020), "real 350 reference changes at exact boundary")
        }
        check(references[1].nextBoundary - references[0].nextBoundary == 1020
              && references[2].nextBoundary - references[1].nextBoundary == 1020, "real internal boundaries retain 1020-second season")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FT2Real350-" + UUID().uuidString)
        let areas = root.appendingPathComponent("farms")
        try FileManager.default.createDirectory(at: areas, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let created: Int64 = 638_506_947_420_000_000
        let old347 = gzip(document(g: 76_304_449, ticks: 639_269_999_980_000_000, b: 76_304_670, s: 0))
        try old347.write(to: areas.appendingPathComponent("farm_0_5.data"))
        try bytes[3].write(to: areas.appendingPathComponent("farm_0_0.data"))
        try bytes[2].write(to: areas.appendingPathComponent("farm_0_1.data"))
        try bytes[1].write(to: areas.appendingPathComponent("farm_0_2.data"))
        try gzip(document(g: 1027, ticks: 639_267_291_120_000_000, b: 1530, s: 1)).write(to: areas.appendingPathComponent("farm_1_0.data"))
        let mlk = root.appendingPathComponent("farms.mlk")
        // Retain the named timing fields and mixed cached header versions from
        // the real catalog, without committing personal full save contents.
        let plotHeaders = (0..<6).map { "{chunks:1,pName:\"Plot \($0)\",sort:\($0)}" }.joined(separator: ",")
        let realMetadataProjection = """
        {version:350,farms:[
          {slotIndex:0,farm:{version:350,name:"Known",creation_time:638506947420000000,
            ticks:76563152,last_save:639272587020000000,nextSeason:76563750,season:2,activePlot:0,Plots:[\(plotHeaders)]}},
          {slotIndex:1,farm:{version:347,name:"Cached347",creation_time:639267280840000000,
            ticks:1027,last_save:639267291120000000,nextSeason:1530,season:1,activePlot:0,Plots:[{chunks:1,pName:"Main",sort:0}]}}
        ]}
        """
        try gzip(Array(realMetadataProjection.utf8)).mapData { ($0 &- 31) ^ 255 }.write(to: mlk)
        let scan = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        check(scan.metadataVersion == 350 && scan.readings?.map { $0.reference?.version } == [350, 347], "real mixed 347/350 directory parsed")
        check(scan.readings?[0].reference?.sourceName == "farm_0_0.data", "embedded save time wins over plot index")
        var catalog = FarmCatalog(); catalog.selectSource(path: root.path, bookmark: Data([1]))
        let source = catalog.activeSourceID!
        catalog.apply(scan, sourceID: source, confirmedVersions: [347])
        check(catalog.farms.isEmpty && catalog.sources[0].metadataNotice?.deferredFarms == 2, "pre-release 350 cannot create identities")
        var existing = FarmCatalog(); existing.selectSource(path: root.path, bookmark: Data([2]))
        let existingSource = existing.activeSourceID!
        existing.merge([scan.readings![0]], sourceID: existingSource, metadataVersion: 347, confirmedVersions: [347])
        let knownIdentity = existing.farms[0].identity
        existing.farms[0].hidden = true
        existing.apply(scan, sourceID: existingSource, confirmedVersions: [347])
        check(existing.farms.count == 1 && FarmSyncState.forFarm(existing.farms[0], confirmedVersions: [347]) == .unconfirmedVersion,
              "known farm remains warned and new farm deferred before confirmation")
        existing.apply(scan, sourceID: existingSource)
        check(existing.farms.count == 2 && existing.farms[0].identity == knownIdentity && existing.farms[0].hidden
              && existing.sources[0].metadataNotice == nil && FarmSyncState.forFarm(existing.farms[0]) == .synchronized,
              "confirmation upgrades existing reference without replacing identity or hidden state")
        catalog.apply(scan, sourceID: source)
        check(catalog.farms.count == 2 && catalog.sources[0].metadataNotice == nil
              && catalog.farms.allSatisfy { FarmSyncState.forFarm($0) == .synchronized }, "confirmed 350 authoritatively admits real metadata and cached 347 farm")
        let identity = catalog.farms[0].identity!
        catalog.farms[0].hidden = true
        try metadataDocument([(0, created, "Renamed")], version: 350).write(to: mlk)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[0].identity == identity && catalog.farms[0].hidden && catalog.farms[0].name == "Renamed", "confirmed rename preserves full identity and hidden flag")
        check(catalog.farms[1].isInactive && catalog.farms[1].automaticReference?.version == 347, "confirmed removal retains old reference")
        let restored = FarmCatalog.restored(current: try JSONEncoder().encode(catalog), now: now)
        check(restored.farms[0].automaticReference?.version == 350 && restored.farms[0].identity == identity, "350 provenance and identity persist")
        let previous = catalog.farms[0].automaticReference
        try gzip(document(g: 76_563_160, ticks: values[3].1 + 10_000_000, b: 76_563_750, s: 4, version: 350))
            .write(to: areas.appendingPathComponent("farm_0_8.data"))
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[0].automaticReference == previous && catalog.farms[0].registered == true
              && FarmSyncState.forFarm(catalog.farms[0]) == .lastStandNewVersion,
              "confirmed version still rejects malformed ninth plot and retains valid reference")
    }

    static func real352RegressionTests() throws {
        check(FT2VersionPolicy.confirmed == [347, 350, 352, 354, 357], "only explicitly approved versions confirmed")
        for version in [348, 349, 351, 353, 355, 356, 358] {
            check(!FT2VersionPolicy.isConfirmed(version) && FT2VersionPolicy.mayRead(version),
                  "unconfirmed version \(version) remains a structural probe")
        }
        // Anonymized projections of original 352 plot snapshots analysed on
        // 2026-10-22: retain their real values and UInt16/UInt32/Int64 wire types.
        let values: [(Int64, Int64, Int64, UInt8)] = [
            (77_520_347, 639_282_158_990_000_000, 77_520_510, 0),
            (77_520_484, 639_282_160_350_000_000, 77_520_510, 0),
            (77_561_036, 639_282_565_870_000_000, 77_561_310, 0)]
        func uint32(_ value: Int64) -> [UInt8] {
            [0xce] + (0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        let bytes = values.map { g, ticks, boundary, season in
            gzip([0xc1, 0, 0xcd, 1, 96, 15] + uint32(g) + [16] + integer(ticks)
                 + [18] + uint32(boundary) + [21, season, 0xc8])
        }
        let now = try TrackerClock.date(ticks: values[2].1).addingTimeInterval(60)
        let references = try bytes.enumerated().map {
            try FT2SaveParser.parse($0.element, sourceName: "real-352-\($0.offset)", now: now)
        }
        for (index, reference) in references.enumerated() {
            let expected = values[index]
            check(reference.version == 352 && reference.gameTime == expected.0 && reference.savedTicks == expected.1
                  && reference.nextBoundary == expected.2 && reference.seasonIndex == Int(expected.3),
                  "real 352 scalar values preserved")
            check(reference.state(at: reference.savedAt) == SeasonState(seasonIndex: Int(expected.3), remaining: Double(expected.2 - expected.0)),
                  "real 352 saved season and remaining time reproduced")
            check(reference.state(at: reference.savedAt.addingTimeInterval(Double(expected.2 - expected.0)))
                  == SeasonState(seasonIndex: 1, remaining: 1020), "real 352 reference changes at exact boundary")
        }
        check(references[2].savedAt.timeIntervalSince(references[1].savedAt) == 40_552
              && references[2].gameTime - references[1].gameTime == 40_552,
              "real 352 elapsed save time and internal time agree")
        check(references[2].nextBoundary - references[1].nextBoundary == 40 * 1020
              && references[1].state(at: references[2].savedAt) == references[2].state(at: references[2].savedAt),
              "real 352 reference predicts forty skipped season transitions exactly")
        // Original 350 backup, also retained for mixed-version selection below.
        let old350 = gzip(document(g: 76_734_771, ticks: 639_274_303_210_000_000, b: 76_735_110, s: 2, version: 350))
        let reference350 = try FT2SaveParser.parse(old350, sourceName: "real-350-backup", now: now)
        check(references[2].nextBoundary - reference350.nextBoundary == 810 * 1020
              && reference350.state(at: references[2].savedAt).seasonIndex == references[2].seasonIndex
              && abs(reference350.state(at: references[2].savedAt).remaining - 274) == 1,
              "real 350 to 352 continuity retains season and observed one-second difference")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FT2Real352-" + UUID().uuidString)
        let areas = root.appendingPathComponent("farms")
        try FileManager.default.createDirectory(at: areas, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let mlk = root.appendingPathComponent("farms.mlk")
        let created: Int64 = 638_506_947_420_000_000
        let cachedCreated: Int64 = 639_267_280_840_000_000
        try bytes[2].write(to: areas.appendingPathComponent("farm_0_0.data"))
        try bytes[1].write(to: areas.appendingPathComponent("farm_0_1.data"))
        try bytes[0].write(to: areas.appendingPathComponent("farm_0_2.data"))
        try old350.write(to: areas.appendingPathComponent("farm_0_5.data"))
        try gzip(document(g: 1027, ticks: 639_267_291_120_000_000, b: 1530, s: 1)).write(to: areas.appendingPathComponent("farm_1_0.data"))
        // Named fields and cached 347 header mirror the real 352 registry.
        // Personal names and irrelevant gameplay contents are omitted/redacted.
        let plotHeaders = (0..<6).map { "{chunks:1,pName:\"Plot \($0)\",sort:\($0)}" }.joined(separator: ",")
        let metadata = """
        {version:352,farms:[
          {slotIndex:0,farm:{version:352,name:"Known352",creation_time:638506947420000000,
            ticks:77561036,last_save:639282565870000000,nextSeason:77561310,season:0,activePlot:0,Plots:[\(plotHeaders)]}},
          {slotIndex:1,farm:{version:347,name:"Cached347",creation_time:639267280840000000,
            ticks:1027,last_save:639267291120000000,nextSeason:1530,season:1,activePlot:0,Plots:[{chunks:1,pName:"Main",sort:0}]}}
        ]}
        """
        try gzip(Array(metadata.utf8)).mapData { ($0 &- 31) ^ 255 }.write(to: mlk)
        let scan = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        check(scan.metadataVersion == 352 && scan.readings?.map { $0.reference?.version } == [352, 347],
              "real mixed 347/350/352 directory parses under 352 metadata")
        check(scan.readings?[0].reference?.sourceName == "farm_0_0.data", "embedded save time selects latest plot across versions and indices")
        check(scan.readings?[0].metadata.creationTime == created && scan.readings?[1].metadata.creationTime == cachedCreated,
              "352 metadata retains real creation-time identity components")
        var catalog = FarmCatalog(); catalog.selectSource(path: root.path, bookmark: Data([1]))
        let source = catalog.activeSourceID!
        catalog.apply(scan, sourceID: source, confirmedVersions: [347, 350])
        check(catalog.farms.isEmpty && catalog.sources[0].metadataNotice?.deferredFarms == 2,
              "352 before approval defers new farm identities")
        catalog.merge([FarmReading(metadata: FT2FarmMetadata(slotIndex: 0, creationTime: created, name: "BeforeApproval"),
                                   reference: reference350, message: "")], sourceID: source, metadataVersion: 350)
        let identity = catalog.farms[0].identity!
        let trackerID = catalog.farms[0].id
        catalog.farms[0].hidden = true
        catalog.apply(scan, sourceID: source, confirmedVersions: [347, 350])
        check(catalog.farms.count == 1 && catalog.farms[0].name == "BeforeApproval"
              && FarmSyncState.forFarm(catalog.farms[0], confirmedVersions: [347, 350]) == .unconfirmedVersion,
              "pre-approval merge preserves name, warns existing farm and defers new farm")
        catalog.apply(scan, sourceID: source)
        check(catalog.farms.count == 2 && catalog.farms[0].identity == identity && catalog.farms[0].id == trackerID
              && catalog.farms[0].hidden && catalog.farms[0].name == "Known352"
              && catalog.sources[0].metadataNotice == nil && catalog.farms.allSatisfy { FarmSyncState.forFarm($0) == .synchronized },
              "authoritative 352 upgrades metadata and trust while preserving identity and hidden state")
        let restored = FarmCatalog.restored(current: try JSONEncoder().encode(catalog), now: now)
        check(restored.farms[0].automaticReference?.version == 352 && restored.farms[0].identity == identity && restored.farms[0].hidden,
              "352 reference provenance and preferences survive persistence")
        let cachedReference = catalog.farms[1].automaticReference
        try metadataDocument([(0, created, "Renamed352")], version: 352).write(to: mlk)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[1].isInactive && catalog.farms[1].automaticReference == cachedReference
              && catalog.farms[0].identity == identity && catalog.farms[0].name == "Renamed352",
              "confirmed complete 352 registry can rename and unregister without erasing references")
        let newCreation = values[2].1 - 10_000_000
        try metadataDocument([(0, created, "Renamed352"), (1, newCreation, "ReusedSlot")], version: 352).write(to: mlk)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms.count == 3 && catalog.farms[1].isInactive && catalog.farms[2].identity?.creationTime == newCreation
              && catalog.farms[2].automaticReference == nil, "352 slot reuse cannot consume old 347 plot or reactivate prior identity")
        let previous = catalog.farms[0].automaticReference
        let bad = areas.appendingPathComponent("farm_0_8.data")
        try gzip(document(g: values[2].0, ticks: values[2].1 + 10_000_000, b: values[2].2, s: 4, version: 352)).write(to: bad)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[0].automaticReference == previous && catalog.farms[0].registered == true
              && FarmSyncState.forFarm(catalog.farms[0]) == .lastStandNewVersion,
              "confirmed 352 still rejects invalid season data and preserves last valid reference")
        try FileManager.default.removeItem(at: bad)
        try gzip(document(g: values[2].0, ticks: values[2].1 + 20_000_000, b: values[2].2, s: 4, version: 358)).write(to: bad)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[0].automaticReference == previous && catalog.farms[0].compatibility?.rejectedVersions == [358]
              && FarmSyncState.forFarm(catalog.farms[0]) == .lastStandNewVersion,
              "confirmed 352 cannot mask an incompatible future 358 plot")
        let records = catalog.farms
        catalog.merge([], sourceID: source, metadataVersion: 358)
        check(catalog.farms.map(\.identity) == records.map(\.identity) && catalog.farms.map(\.registered) == records.map(\.registered)
              && catalog.farms.map(\.automaticReference) == records.map(\.automaticReference),
              "future 358 missing metadata cannot unregister farms or erase references")
    }

    static func real354RegressionTests() throws {
        // Timing scalars only, projected from local 352, 354 and 357 snapshots.
        let now = try TrackerClock.date(ticks: 639_310_605_120_000_000)
        let previous = try FT2SaveParser.parse(
            gzip(document(g: 77_821_529, ticks: 639_285_170_810_000_000,
                          b: 77_822_430, s: 0, version: 352)), sourceName: "farm_0_1.data", now: now)
        let latest = try FT2SaveParser.parse(
            gzip(document(g: 80_364_953, ticks: 639_310_605_120_000_000,
                          b: 80_365_290, s: 1, version: 354)), sourceName: "farm_0_0.data", now: now)
        check(latest.version == 354 && latest.state(at: now) == SeasonState(seasonIndex: 1, remaining: 337),
              "354 timing projection reproduces the saved state")
        check(latest.state(at: now.addingTimeInterval(337)) == SeasonState(seasonIndex: 2, remaining: 1020),
              "354 uses the existing season boundary")
        check(latest.nextBoundary - previous.nextBoundary == 2493 * 1020
              && previous.state(at: now) == SeasonState(seasonIndex: 1, remaining: 330),
              "352 to 354 continuity preserves season and observed seven-second offset")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let areas = root.appendingPathComponent("farms")
        try FileManager.default.createDirectory(at: areas, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let created = previous.savedTicks - 10_000_000
        try metadataDocument([(0, created, "Test Farm")], version: 354).write(to: root.appendingPathComponent("farms.mlk"))
        for ref in [previous, latest] {
            try gzip(document(g: ref.gameTime, ticks: ref.savedTicks, b: ref.nextBoundary,
                              s: Int64(ref.seasonIndex), version: Int64(ref.version)))
                .write(to: areas.appendingPathComponent(ref.sourceName))
        }
        let scan = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        check(scan.metadataVersion == 354 && scan.readings?.first?.reference == latest,
              "354 registry selects latest plot by embedded timestamp among mixed versions")
        var catalog = FarmCatalog()
        catalog.selectSource(path: root.path, bookmark: Data([1]))
        let source = catalog.activeSourceID!
        catalog.apply(scan, sourceID: source, confirmedVersions: [347, 350, 352])
        check(catalog.farms.isEmpty, "354 registry is non-authoritative before approval")
        catalog.apply(scan, sourceID: source)
        check(catalog.farms.count == 1 && catalog.farms[0].identity == FarmIdentity(sourceID: source, slotIndex: 0, creationTime: created)
              && FarmSyncState.forFarm(catalog.farms[0]) == .synchronized,
              "confirmed 354 registry establishes the expected identity and synchronized state")
    }

    static func real357RegressionTests() throws {
        // Only timing scalars from the newest local 354 and 357 plots.
        let now = try TrackerClock.date(ticks: 639_331_429_020_000_000)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let areas = root.appendingPathComponent("farms")
        try FileManager.default.createDirectory(at: areas, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let created: Int64 = 639_318_116_000_000_000
        try metadataDocument([(0, created, "Test Farm")], version: 357).write(to: root.appendingPathComponent("farms.mlk"))
        let old = gzip(document(g: 81_116_147, ticks: 639_318_117_000_000_000,
                                b: 81_117_030, s: 2, version: 354))
        let new = gzip(document(g: 82_447_349, ticks: 639_331_429_020_000_000,
                                b: 82_448_130, s: 3, version: 357))
        try new.write(to: areas.appendingPathComponent("farm_0_0.data"))
        try old.write(to: areas.appendingPathComponent("farm_0_2.data"))
        let previous = try FT2SaveParser.parse(old, sourceName: "farm_0_2.data", now: now)
        let scan = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        guard let latest = scan.readings?.first?.reference else {
            return check(false, "357 reference missing")
        }
        check(scan.metadataVersion == 357 && latest.version == 357 && latest.sourceName == "farm_0_0.data",
              "357 beats a later-written 354 plot by embedded time")
        check(latest.nextBoundary - previous.nextBoundary == 1305 * 1020
              && latest.state(at: now) == SeasonState(seasonIndex: 3, remaining: 781)
              && previous.state(at: now) == latest.state(at: now), "354 to 357 continuity")
        check(latest.state(at: now.addingTimeInterval(781)) == SeasonState(seasonIndex: 0, remaining: 1020),
              "357 winter to spring")
        var catalog = FarmCatalog()
        catalog.selectSource(path: root.path, bookmark: Data([1]))
        let source = catalog.activeSourceID!
        catalog.apply(scan, sourceID: source, confirmedVersions: [347, 350, 352, 354])
        check(catalog.farms.isEmpty, "357 metadata cannot create farms before approval")
        catalog.apply(scan, sourceID: source)
        check(catalog.farms.count == 1 && catalog.farms[0].identity == FarmIdentity(sourceID: source, slotIndex: 0, creationTime: created)
              && FarmSyncState.forFarm(catalog.farms[0]) == .synchronized, "confirmed 357 registry and plot")
    }

    static func versionCompatibilityTests() throws {
        let now = Date()
        let base = try FT2SaveParser.parse(gzip(document()), sourceName: "farm_0_0.data", now: now)
        let future = try FT2SaveParser.parse(gzip(document(version: 348)), sourceName: "farm_0_0.data", now: now)
        check(base.version == 347 && future.version == 348, "version provenance")
        check(base.state(at: now) == future.state(at: now), "version does not change timing")
        let extra = Array(document(version: 348).dropLast()) + [40, 0xc7, 1, 0xa1, 65, 0xc8, 0xc8]
        check(try FT2SaveParser.parse(gzip(extra), sourceName: "extra").version == 348, "unknown fields with supported types skipped")
        for bytes in [[0xc1, 0] + integer(348) + [15, 0xca, 0, 0, 0, 0, 0xc8], document(s: 4, version: 348),
                      Array(document(version: 348).dropLast()) + [40, 0xd9, 0, 0xc8],
                      [0xc1, 0] + integer(348) + [0xc8]] {
            rejects("future structural validation") { _ = try FT2SaveParser.parse(gzip(bytes), sourceName: "bad") }
        }
        let wrongTypeBeforeVersion: [UInt8] = [0xc1, 21, 0xca, 0, 0, 0, 0, 0] + integer(348) + [0xc8]
        do { _ = try FT2SaveParser.parse(gzip(wrongTypeBeforeVersion), sourceName: "wrong type"); fatalError("wrong type accepted") }
        catch { check((error as? FT2VersionError)?.version == 348, "version still recognized after earlier scalar type error") }
        let legacy = SaveReference(gameTime: base.gameTime, savedTicks: base.savedTicks, nextBoundary: base.nextBoundary,
                                   seasonIndex: base.seasonIndex, sourceName: "legacy")
        let legacyData = try JSONEncoder().encode(legacy)
        check(try JSONDecoder().decode(SaveReference.self, from: legacyData).version == 347, "legacy reference defaults to confirmed 347")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FT2VersionTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = root.appendingPathComponent("farms")
        try FileManager.default.createDirectory(at: areas, withIntermediateDirectories: false)
        let created = base.savedTicks - 10_000_000
        let mlk = root.appendingPathComponent("farms.mlk")
        let oldFile = areas.appendingPathComponent("farm_0_0.data")
        let newFile = areas.appendingPathComponent("farm_0_1.data")
        try metadataDocument([(0, created, "Original")]).write(to: mlk)
        try gzip(document()).write(to: oldFile)
        var catalog = FarmCatalog()
        catalog.selectSource(path: root.path, bookmark: Data([1]))
        let source = catalog.activeSourceID!
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        let original = catalog.farms[0]
        check(FarmSyncState.forFarm(original) == .synchronized, "347 behavior unchanged")
        // A newer incompatible candidate cannot be hidden by an old valid area.
        let badBytes = gzip(document(ticks: base.savedTicks + 10_000_000, s: 4, version: 348))
        try badBytes.write(to: newFile)
        let beforeHash = SHA256.hash(data: try Data(contentsOf: newFile))
        let rejected = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        catalog.apply(rejected, sourceID: source)
        check(catalog.farms[0].registered == true && catalog.farms[0].automaticReference == original.automaticReference, "mixed invalid preserves reference and registration")
        check(FarmSyncState.forFarm(catalog.farms[0]) == .lastStandNewVersion, "old valid area cannot hide future failure")
        check(SHA256.hash(data: try Data(contentsOf: newFile)) == beforeHash, "scan never writes source")
        let rejectedFarm = catalog.farms[0]
        var missingWithWarning = catalog
        missingWithWarning.merge([], sourceID: source, metadataVersion: 348)
        check(missingWithWarning.farms[0].compatibility?.rejectedVersions == rejectedFarm.compatibility?.rejectedVersions
              && FarmSyncState.forFarm(missingWithWarning.farms[0]) == .lastStandNewVersion,
              "non-authoritative missing entry cannot clear prior plot failure")
        var changedDuringRead = catalog
        changedDuringRead.apply(FT2SaveAccess.failedScan(FT2Error.invalid("Metadaten während Scan verändert")), sourceID: source)
        check(changedDuringRead.farms[0].registered == true && changedDuringRead.farms[0].automaticReference == rejectedFarm.automaticReference,
              "changed metadata snapshot cannot delete registration or reference")
        var fresh = FarmCatalog(); fresh.selectSource(path: root.path, bookmark: Data([2]))
        try Data([0]).write(to: oldFile)
        fresh.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: fresh.activeSourceID!)
        check(fresh.farms[0].automaticReference == nil && FarmSyncState.forFarm(fresh.farms[0]) == .waitingNewVersion, "all invalid without reference has no countdown")
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[0].automaticReference == original.automaticReference && !catalog.farms[0].isInactive, "all invalid keeps existing state")
        try gzip(document(ticks: base.savedTicks + 20_000_000, version: 348)).write(to: newFile)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[0].automaticReference?.version == 348 && FarmSyncState.forFarm(catalog.farms[0]) == .unconfirmedVersion, "newest valid future reference accepted with warning")
        let acceptedFuture = catalog.farms[0].automaticReference
        check(FarmSyncState.forFarm(catalog.farms[0], confirmedVersions: [347, 348]) == .synchronized, "central confirmation reclassifies trust")
        check(catalog.farms[0].versionExplanation()?.contains("348") == true, "detail includes dynamic version")
        // Exact known identity can use a new plot; new identities and renames cannot merge.
        try metadataDocument([(0, created, "Changed"), (16, created, "New")], version: 348).write(to: mlk)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms.count == 1 && catalog.farms[0].id == original.id && catalog.farms[0].name == "Original", "unconfirmed metadata cannot create or rename")
        check(catalog.sources[0].metadataNotice?.deferredFarms == 1, "new identities deferred centrally")
        try metadataDocument([], version: 348).write(to: mlk)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms[0].registered == true && catalog.farms[0].automaticReference == acceptedFuture, "empty unconfirmed registry never deletes")
        var inactive = catalog; inactive.farms[0].registered = false
        try metadataDocument([(0, created, "Changed")], version: 348).write(to: mlk)
        inactive.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(inactive.farms[0].isInactive, "unconfirmed registry cannot reactivate")
        try metadataDocument([(0, created + 100_000_000, "Reused")], version: 348).write(to: mlk)
        catalog.apply(try FT2SaveAccess.catalogSnapshot(in: root, now: now), sourceID: source)
        check(catalog.farms.count == 1 && catalog.farms[0].identity == original.identity, "unconfirmed reused slot cannot replace identity")
        // A complete higher-version JSON with malformed farm fields retains its version in the error.
        let badMetadata = gzip(Array("{version:348,farms:[{slotIndex:0,farm:{name:123,creation_time:\(created)}}]}".utf8)).mapData { ($0 &- 31) ^ 255 }
        try badMetadata.write(to: mlk)
        do { _ = try FT2SaveAccess.catalogSnapshot(in: root, now: now); fatalError("invalid metadata accepted") }
        catch { catalog.apply(FT2SaveAccess.failedScan(error), sourceID: source) }
        check(catalog.farms[0].registered == true && catalog.farms[0].automaticReference == acceptedFuture, "bad metadata retains all identity and reference data")
        check(FarmSyncState.forFarm(catalog.farms[0]) == .lastStandNewVersion, "bad metadata version warning")
        var confirmedButStillInvalid = catalog.farms[0]
        confirmedButStillInvalid.compatibility = FarmCompatibility(metadataVersion: 347, metadataRejected: true)
        confirmedButStillInvalid.automaticReference = base
        check(confirmedButStillInvalid.versionExplanation()?.contains("347") == true,
              "confirmation cannot hide version number of a retained invalid metadata report")
        let encoded = try JSONEncoder().encode(catalog)
        let restored = FarmCatalog.restored(current: encoded, now: now)
        check(restored.farms[0].automaticReference == acceptedFuture && restored.farms[0].compatibility == catalog.farms[0].compatibility, "trust and reference persist")
        check(FarmSyncState.forFarm(restored.farms[0]) == .lastStandNewVersion, "restart cannot turn warning green")
        // Release confirmation alone does not mutate registration; a fresh complete scan does.
        try metadataDocument([(16, created, "New")], version: 348).write(to: mlk)
        let confirmedScan = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        catalog.apply(confirmedScan, sourceID: source, confirmedVersions: [347, 348])
        check(catalog.farms.count == 2 && catalog.farms[0].isInactive && catalog.farms[1].registered == true, "fresh confirmed registry authoritatively merges")
        check(catalog.sources[0].metadataNotice == nil, "confirmed fresh scan clears catalog notice")
        var empty = FarmCatalog(); empty.selectSource(path: root.path, bookmark: Data([3]))
        empty.apply(confirmedScan, sourceID: empty.activeSourceID!)
        check(empty.farms.isEmpty, "entirely new unconfirmed catalog creates no persistent identity or countdown")
        // Unknown version when gzip is corrupt must not manufacture a version number.
        let unknown = FT2SaveAccess.failedScan(FT2Error.invalid("Gzip"))
        check(unknown.metadataVersion == nil && !unknown.metadataRejected, "unknown format never guesses a version")
        catalog.apply(unknown, sourceID: source)
        check(catalog.farms.count == 2, "unknown parse failure is not empty registry")
        try metadataDocument([(0, created, "Original")]).write(to: mlk)
        try gzip(document()).write(to: oldFile)
        try gzip(document(g: base.gameTime + 1, version: 348)).write(to: newFile)
        let conflicting = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        check(conflicting.readings?[0].reference == nil && conflicting.readings?[0].rejectedVersions == [348], "mixed equal-time conflict retains future warning")
        let conflictingFuture = SaveReference(gameTime: base.gameTime + 1, savedTicks: base.savedTicks, nextBoundary: base.nextBoundary,
            seasonIndex: base.seasonIndex, sourceName: "conflict", saveVersion: 348)
        var directConflict = FarmCatalog(); directConflict.selectSource(path: root.path, bookmark: Data([4]))
        let directSource = directConflict.activeSourceID!
        let directMetadata = FT2FarmMetadata(slotIndex: 0, creationTime: created, name: "Original")
        directConflict.merge([FarmReading(metadata: directMetadata, reference: base, message: "")], sourceID: directSource)
        directConflict.merge([FarmReading(metadata: directMetadata, reference: conflictingFuture, message: "")], sourceID: directSource)
        check(directConflict.farms[0].automaticReference == base && FarmSyncState.forFarm(directConflict.farms[0]) == .lastStandNewVersion,
              "future reference conflicts with persisted state must warn rather than overwrite")
        let extraMetadata = gzip(Array("{version:348,farms:[],newFeature:{value:[true,1,\"text\"]}}".utf8)).mapData { ($0 &- 31) ^ 255 }
        check(try FT2MetadataParser.parseDocument(extraMetadata).version == 348, "unknown valid metadata properties skipped")
        // A confirmed newest save may supersede a definitively older valid probe.
        try gzip(document(ticks: base.savedTicks + 30_000_000)).write(to: oldFile)
        try gzip(document(version: 348)).write(to: newFile)
        let newerConfirmed = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        check(newerConfirmed.readings?[0].reference?.version == 347 && newerConfirmed.readings?[0].observedPlotVersion == 347,
              "newest validated timestamp wins over version number")
        // Equal-time equivalent data carry the higher-version observation.
        try gzip(document(ticks: base.savedTicks + 30_000_000, version: 348)).write(to: newFile)
        let equalEquivalent = try FT2SaveAccess.catalogSnapshot(in: root, now: now)
        check(equalEquivalent.readings?[0].observedPlotVersion == 348 && equalEquivalent.readings?[0].reference?.version == 348,
              "equivalent mixed saves cannot silently lose unconfirmed provenance")
        // Date plausibility, creation-time ownership, duplicates and mutation safety stay mandatory.
        rejects("future save time") { _ = try FT2SaveParser.parse(gzip(document(version: 348)), sourceName: "future", now: base.savedAt.addingTimeInterval(-301)) }
        rejects("future metadata duplicate") { _ = try FT2MetadataParser.parse(metadataDocument([(0, created, "A"), (0, created, "B")], version: 348)) }
        check(try FT2SaveAccess.newest(in: areas, slot: 0, now: now, createdAt: base.savedTicks + 100_000_000) == nil, "new identity refuses leftovers")
    }

    static func metadataDocument(_ farms: [(Int, Int64, String)], version: Int = 347) throws -> Data {
        let entries = try farms.map { slot, created, name in
            let escaped = String(decoding: try JSONEncoder().encode(name), as: UTF8.self)
            return "{slotIndex:\(slot),farm:{name:\(escaped),creation_time:\(created)}}"
        }.joined(separator: ",")
        return gzip(Array("{version:\(version),farms:[\(entries)]}".utf8)).mapData { ($0 &- 31) ^ 255 }
    }

    static func catalogTests(reference: SaveReference) throws {
        let created = reference.savedTicks - 100_000_000
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("FT2CatalogTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp.appendingPathComponent("farms"), withIntermediateDirectories: true)
        let areas = temp.appendingPathComponent("farms")
        let mlk = temp.appendingPathComponent("farms.mlk")
        let originalName = "  Farm mit {name: \\\"Text\\\"} und 🌱  "
        let fixture = try metadataDocument([(0, created, originalName), (16, created, "Testfarm")])
        try fixture.write(to: mlk)
        let metadata = try FT2MetadataParser.parse(fixture)
        check(metadata.map(\.slotIndex) == [0, 16], "metadata IDs")
        check(metadata[0].creationTime == created && metadata[0].name == originalName, "exact ticks and untouched strings")
        rejects("older metadata version") { _ = try FT2MetadataParser.parse(metadataDocument([], version: 346)) }
        rejects("metadata duplicate slot") { _ = try FT2MetadataParser.parse(metadataDocument([(0, created, "A"), (0, created, "B")])) }
        rejects("metadata truncation") { _ = try FT2MetadataParser.parse(fixture.dropLast()) }
        let duplicate = gzip(Array("{version:347,farms:[],farms:[]}".utf8)).mapData { ($0 &- 31) ^ 255 }
        rejects("metadata duplicate property") { _ = try FT2MetadataParser.parse(duplicate) }
        let fakeNameKey = try metadataDocument([(0, created, "a,b:name \" \\ \n")])
        check(try FT2MetadataParser.parse(fakeNameKey)[0].name == "a,b:name \" \\ \n", "quoted strings preserved")
        for plot in 0..<6 {
            try gzip(document(ticks: reference.savedTicks + Int64(plot) * 10_000_000)).write(to: areas.appendingPathComponent("farm_0_\(plot).data"))
        }
        try gzip(document(g: 260, b: 510, s: 0)).write(to: areas.appendingPathComponent("farm_16_0.data"))
        var readings = try FT2SaveAccess.catalog(in: temp, now: Date())
        check(readings.count == 2 && readings[0].reference?.sourceName == "farm_0_5.data", "six areas newest")
        check(readings[1].reference?.gameTime == 260, "one area independent")
        try gzip(document(g: 380, ticks: reference.savedTicks + 120_000_000, b: 510)).write(to: areas.appendingPathComponent("farm_16_1.data"))
        readings = try FT2SaveAccess.catalog(in: temp, now: Date())
        check(readings[1].reference?.sourceName == "farm_16_1.data", "new area automatically discovered")
        try gzip(document(g: 390, ticks: reference.savedTicks + 130_000_000, b: 510)).write(to: areas.appendingPathComponent("farm_16_8.data"))
        check(try FT2SaveAccess.newest(in: areas, slot: 16, now: Date())?.sourceName == "farm_16_8.data", "ninth plot participates in newest selection")
        try gzip(document(g: 400, ticks: reference.savedTicks + 140_000_000, b: 510)).write(to: areas.appendingPathComponent("farm_16_42.data"))
        check(try FT2SaveAccess.newest(in: areas, slot: 16, now: Date())?.sourceName == "farm_16_42.data", "sparse future plot requires no fixed upper bound")
        try FileManager.default.removeItem(at: areas.appendingPathComponent("farm_16_8.data"))
        try FileManager.default.removeItem(at: areas.appendingPathComponent("farm_16_42.data"))
        var catalog = FarmCatalog()
        catalog.selectSource(path: temp.path, bookmark: Data([1]))
        let source = catalog.activeSourceID!
        catalog.merge(readings, sourceID: source)
        check(catalog.farms.count == 2 && catalog.farms[0].automaticReference?.gameTime != catalog.farms[1].automaticReference?.gameTime, "independent references")
        check(catalog.farms[0].name == originalName && catalog.farms[0].displayName == originalName.trimmingCharacters(in: .whitespacesAndNewlines), "display-only trimming")
        let firstReference = catalog.farms[0].automaticReference
        try metadataDocument([(0, created, "Gleicher Name"), (16, created, "Gleicher Name")]).write(to: mlk)
        catalog.merge(try FT2SaveAccess.catalog(in: temp, now: Date()), sourceID: source)
        check(catalog.farms.count == 2 && catalog.farms[0].automaticReference == firstReference, "rename preserves reference")
        check(catalog.farms[0].name == catalog.farms[1].name && catalog.farms[0].identity != catalog.farms[1].identity, "duplicate names")
        try Data([0]).write(to: areas.appendingPathComponent("farm_16_1.data"))
        readings = try FT2SaveAccess.catalog(in: temp, now: Date())
        check(readings[1].reference?.sourceName == "farm_16_0.data", "damaged newest falls back")
        catalog.merge(readings, sourceID: source)
        check(catalog.farms[1].automaticReference?.sourceName == "farm_16_1.data", "older fallback never rolls reference back")
        try metadataDocument([(0, created, "Gleicher Name"), (16, reference.savedTicks + 200_000_000, "Neue Farm")]).write(to: mlk)
        catalog.merge(try FT2SaveAccess.catalog(in: temp, now: Date()), sourceID: source)
        check(catalog.farms.count == 3 && catalog.farms[1].available == false, "reused slot creates new identity retains old")
        check(catalog.farms[2].automaticReference == nil, "reused slot rejects leftover areas")
        try metadataDocument([]).write(to: mlk)
        catalog.merge(try FT2SaveAccess.catalog(in: temp, now: Date()), sourceID: source)
        check(catalog.farms.count == 3 && catalog.farms.allSatisfy { $0.available == false }, "missing registry retains all")
        let retained = catalog.farms[0].automaticReference
        try Data([0]).write(to: mlk)
        rejects("unreadable metadata") { _ = try FT2SaveAccess.catalog(in: temp, now: Date()) }
        check(catalog.farms[0].automaticReference == retained, "metadata failure cannot destroy reference")
        let missing = temp.appendingPathComponent("missing")
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: false)
        rejects("missing metadata") { _ = try FT2SaveAccess.catalog(in: missing, now: Date()) }
        try metadataDocument([(7, created, "Ohne Bereich")]).write(to: missing.appendingPathComponent("farms.mlk"))
        check(try FT2SaveAccess.catalog(in: missing, now: Date())[0].reference == nil, "registered without areas")
        try FileManager.default.createDirectory(at: missing.appendingPathComponent("farms"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: missing.appendingPathComponent("farms/farm_7_0.data"), withDestinationURL: areas.appendingPathComponent("farm_0_0.data"))
        check(try FT2SaveAccess.catalog(in: missing, now: Date())[0].reference == nil, "catalog refuses symlink area")
        check(FarmCatalog.restored(current: nil, now: Date()).farms.isEmpty, "fresh catalog has no placeholders")
        check(FarmCatalog.restored(current: Data([0]), now: Date()).farms.isEmpty, "invalid catalog safe")
        let encoded = try JSONEncoder().encode(catalog)
        let restored = FarmCatalog.restored(current: encoded, now: Date())
        check(restored.farms.count == 3 && restored.farms[0].automaticReference == retained && restored.sources == catalog.sources, "catalog persistence")
        var archivedJSON = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        archivedJSON["legacyFarms"] = [["name": "obsolete archive"]]
        let oldCatalog = try JSONSerialization.data(withJSONObject: archivedJSON)
        let withoutArchive = FarmCatalog.restored(current: oldCatalog, now: Date())
        check(withoutArchive.farms == restored.farms && withoutArchive.sources == restored.sources
              && withoutArchive.activeSourceID == restored.activeSourceID, "existing catalog ignores legacy archive without losing active data")
        let cleanedJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(withoutArchive)) as! [String: Any]
        check(cleanedJSON["legacyFarms"] == nil, "legacy archive not serialized")
        check(catalog.visibleFarms.count == 3 && catalog.visibleFarms.allSatisfy(\.isInactive), "removed farms stay visible in catalog order")
        let previousIdentity = catalog.farms[0].identity
        catalog.selectSource(path: temp.path, bookmark: Data([2]))
        check(catalog.activeSourceID == source && catalog.farms[0].identity == previousIdentity, "source reselect keeps identity")
        catalog.selectSource(path: missing.path, bookmark: Data([3]))
        catalog.merge([FarmReading(metadata: metadata[0], reference: reference, message: "")], sourceID: catalog.activeSourceID!)
        check(catalog.farms.count == 4, "different source keeps same slot separate")
        check(catalog.visibleFarms.count == 1 && FarmNavigation().detail(in: catalog.visibleFarms) != nil, "one farm forces single mode")
        let originalID = catalog.activeSourceID!
        catalog.merge([
            FarmReading(metadata: metadata[0], reference: reference, message: ""),
            FarmReading(metadata: metadata[1], reference: reference, message: "")
        ], sourceID: originalID)
        check(catalog.visibleFarms.count == 2 && FarmNavigation().detail(in: catalog.visibleFarms) == nil, "multiple farms start in overview")
        var navigation = FarmNavigation()
        navigation.open(catalog.visibleFarms[1].identity!)
        check(navigation.detail(in: catalog.visibleFarms)?.identity == catalog.visibleFarms[1].identity, "card opens exact identity")
        navigation.back()
        check(navigation.detail(in: catalog.visibleFarms) == nil, "back restores overview")
        navigation.open(FarmIdentity(sourceID: UUID(), slotIndex: 0, creationTime: 0))
        check(navigation.detail(in: catalog.visibleFarms) == nil, "missing identity safely shows overview")
        check(FarmSyncState.forFarm(catalog.visibleFarms[0]) == .synchronized, "verified reference synced")
        catalog.merge([FarmReading(metadata: metadata[0], reference: nil, message: "read error")], sourceID: originalID)
        check(catalog.visibleFarms.count == 2 && FarmSyncState.forFarm(catalog.visibleFarms[0]) == .lastStand
              && FarmSyncState.forFarm(catalog.visibleFarms[1]) == .notFound, "plot failure remains registered while missing farm stays visible")
        check(catalog.farms.contains { $0.identity?.slotIndex == 16 && $0.automaticReference != nil }, "inactive farm reference retained")
        let inactiveIdentity = catalog.visibleFarms[1].identity!
        let inactiveRecord = catalog.visibleFarms[1]
        check(FarmNavigation(openedIdentity: inactiveIdentity).detail(in: catalog.visibleFarms) == inactiveRecord,
              "inactive card opens normal detail by identity")
        check(inactiveRecord.automaticReference?.state(at: reference.savedAt.addingTimeInterval(2040)) != nil,
              "inactive countdown continues across seasons")
        let orderBeforeReturn = catalog.visibleFarms.map(\.identity)
        catalog.merge([
            FarmReading(metadata: metadata[0], reference: reference, message: ""),
            FarmReading(metadata: metadata[1], reference: reference, message: "")
        ], sourceID: originalID)
        check(catalog.visibleFarms.map(\.identity) == orderBeforeReturn
              && !catalog.visibleFarms[1].isInactive, "returning exact identity reactivates in original position")
        check(!catalog.removeInactiveFarm(identity: inactiveIdentity), "reactivated farm protected from stale delete confirmation")
        var inactiveWithoutReference = FarmData(id: 998, name: "Removed", registered: false)
        check(FarmSyncState.forFarm(inactiveWithoutReference) == .notFound, "inactive status takes priority over missing reference")
        inactiveWithoutReference.registered = nil
        check(!inactiveWithoutReference.isInactive, "unknown registration is not removal")
        var noReference = FarmData(id: 999, name: "Waiting")
        noReference.available = true
        check(FarmSyncState.forFarm(noReference) == .waiting, "registration alone not synchronization")
        for remaining in [0.1, 1, 59.9, 1018, 1019, 1020] {
            check(CountdownDisplay.seconds(remaining: remaining) == Int(min(remaining + 2, 1020)), "display compensation unchanged")
        }
        check(CountdownDisplay.text(remaining: 1020) == "17:00", "display clamp")
        check(CountdownDisplay.text(remaining: 57.9) == "00:59", "display truncation unchanged")
    }
}

extension Data {
    func mapData(_ transform: (UInt8) -> UInt8) -> Data { Data(map(transform)) }
}
