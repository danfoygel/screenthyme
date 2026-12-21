import Foundation
import Testing
@testable import ThymeCore

struct DayRecordFileTests {
    struct Record: Codable, Sendable, Identifiable, Equatable {
        var id: UUID
        var value: Int
    }

    let directory = FileManager.default.temporaryDirectory.appending(path: "DayRecordFileTests-\(UUID().uuidString)")

    var file: DayRecordFile<Record> { DayRecordFile(base: directory.appending(path: "kid/2026-12-14")) }

    func lineCount() throws -> Int {
        try String(contentsOf: file.linesURL, encoding: .utf8).split(separator: "\n").count
    }

    @Test func aMissingDayIsEmpty() {
        #expect(file.load().isEmpty)
    }

    @Test func appendsAddWithoutReadingAndTheLastCopyWins() throws {
        let a = Record(id: UUID(), value: 1), b = Record(id: UUID(), value: 2)
        try file.append([a, b])
        try file.append([Record(id: a.id, value: 10)])
        let loaded = file.load()
        #expect(loaded.count == 2)
        #expect(loaded[a.id]?.value == 10)
        #expect(loaded[b.id] == b)
        #expect(try lineCount() == 3)  // a few copies aren't worth a rewrite
    }

    @Test func anOlderBuildsArrayIsConvertedAndLaterLinesWin() throws {
        let a = Record(id: UUID(), value: 1), b = Record(id: UUID(), value: 2)
        try FileManager.default.createDirectory(at: file.base.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.thyme.encode([a, b]).write(to: file.arrayURL)
        try file.append([Record(id: b.id, value: 20)])
        let loaded = file.load()
        #expect(loaded[a.id] == a)
        #expect(loaded[b.id]?.value == 20)
        #expect(!FileManager.default.fileExists(atPath: file.arrayURL.path))
        #expect(try lineCount() == 2)
        #expect(file.load() == loaded)
    }

    @Test func anUnreadableArrayIsLeftAlone() throws {
        try FileManager.default.createDirectory(at: file.base.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file.arrayURL)
        let a = Record(id: UUID(), value: 1)
        try file.append([a])
        #expect(file.load() == [a.id: a])
        #expect(FileManager.default.fileExists(atPath: file.arrayURL.path))
    }

    @Test func appendsWriteOneLineEachWithNoBlankLines() throws {
        let a = Record(id: UUID(), value: 1), b = Record(id: UUID(), value: 2)
        try file.append([a])
        try file.append([b])
        let expected = try [a, b].map { String(decoding: try JSONEncoder.thyme.encode($0), as: UTF8.self) + "\n" }.joined()
        #expect(try String(contentsOf: file.linesURL, encoding: .utf8) == expected)
    }

    @Test func aTornLastLineLosesOnlyItself() throws {
        let a = Record(id: UUID(), value: 1), b = Record(id: UUID(), value: 2)
        try file.append([a])
        let handle = try FileHandle(forWritingTo: file.linesURL)
        handle.seekToEndOfFile()
        handle.write(Data("{\"id\":\"0B5".utf8))  // the app ended mid-append
        try handle.close()
        try file.append([b])
        #expect(file.load() == [a.id: a, b.id: b])
    }

    @Test func piledUpCopiesAreRewrittenAtLoad() throws {
        let records = (0..<50).map { Record(id: UUID(), value: $0) }
        for _ in 0..<5 { try file.append(records) }  // a zone re-fetched four more times
        #expect(try lineCount() == 250)
        #expect(file.load().count == 50)
        #expect(try lineCount() == 50)
    }

    /// Read off the thread that appends, so it never rewrites: piled-up copies and an older build's array stay.
    @Test func readGivesWhatLoadDoesWithoutRewriting() throws {
        let a = Record(id: UUID(), value: 1), b = Record(id: UUID(), value: 2)
        try FileManager.default.createDirectory(at: file.base.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.thyme.encode([a]).write(to: file.arrayURL)
        let records = (0..<50).map { Record(id: UUID(), value: $0) }
        for _ in 0..<5 { try file.append(records) }
        try file.append([b, Record(id: a.id, value: 10)])
        let read = file.read()
        #expect(read.count == 52)
        #expect(read[a.id]?.value == 10)
        #expect(read[b.id] == b)
        #expect(FileManager.default.fileExists(atPath: file.arrayURL.path))
        #expect(try lineCount() == 252)
        #expect(file.load() == read)
        #expect(!FileManager.default.fileExists(atPath: file.arrayURL.path))
    }

    @Test func fileNamesGiveTheirDayInEitherFormat() {
        #expect(DayRecordFile<Record>.day(fromFileName: "2026-12-14.jsonl") == DayKey(string: "2026-12-14"))
        #expect(DayRecordFile<Record>.day(fromFileName: "2026-12-14.json") == DayKey(string: "2026-12-14"))
        #expect(DayRecordFile<Record>.day(fromFileName: ".DS_Store") == nil)
    }
}
