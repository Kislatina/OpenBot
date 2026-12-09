import Foundation
import Testing
@testable import OpenBotCore

@Suite("Memory Structure & Card Discipline")
struct MemoryStructureTests {
    private func makeVault() throws -> (URL, ObsidianVaultPlugin) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenBotStructure-\(UUID().uuidString)", isDirectory: true)
        let plugin = ObsidianVaultPlugin()
        _ = try plugin.initializeVault(at: tmp.path)
        return (tmp, plugin)
    }

    @Test("Folder aliases map onto the canonical English layout")
    func folderAliases() {
        #expect(ObsidianVaultPlugin.canonicalFolder("Люди") == "People")
        #expect(ObsidianVaultPlugin.canonicalFolder("проекты/OpenBot") == "Projects/OpenBot")
        #expect(ObsidianVaultPlugin.canonicalFolder("Звонки") == "Preferences")
        #expect(ObsidianVaultPlugin.canonicalFolder("../../etc") == "etc")
        #expect(ObsidianVaultPlugin.validatedFolder("Notes").isValid == false)
        #expect(ObsidianVaultPlugin.validatedFolder("people").folder == "People")
        #expect(ObsidianVaultPlugin.validatedFolder(nil).isValid)
    }

    @Test("Titles never gain a double .md extension")
    func titleSanitizing() {
        #expect(ObsidianVaultPlugin.sanitizedNoteTitle("USER.md") == "USER")
        #expect(ObsidianVaultPlugin.sanitizedNoteTitle("  a/b.md ") == "a-b")
    }

    @Test("Saving an existing title overwrites in place instead of duplicating in another folder")
    func noDuplicatesAcrossFolders() throws {
        let (tmp, plugin) = try makeVault()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let first = try plugin.saveNote(title: "Мама", folder: "Люди", body: "- v1", inVaultAt: tmp.path)
        #expect(first.path.contains("/People/"))
        let second = try plugin.saveNote(title: "Мама", folder: "Preferences", body: "- v2", inVaultAt: tmp.path)
        #expect(second.resolvingSymlinksInPath() == first.resolvingSymlinksInPath())
        let graph = try plugin.loadGraph(at: tmp.path)
        #expect(graph.notes.filter { $0.title == "Мама" }.count == 1)
    }

    @Test("Append never lands in a note matched only by partial title")
    func appendIsExactMatch() throws {
        let (tmp, plugin) = try makeVault()
        defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try plugin.saveNote(title: "Writer — карточка проекта", folder: "Projects/Writer", body: "- card", inVaultAt: tmp.path)
        let url = try plugin.appendToNote(title: "Writer", folder: "Projects/Writer", addition: "- other", inVaultAt: tmp.path)
        #expect(url.lastPathComponent == "Writer.md")
        let card = try plugin.readNote(titleOrPath: "Writer — карточка проекта", inVaultAt: tmp.path)
        #expect(card?.content.contains("- other") == false)
    }

    @Test("Pasted header lines in the body are not duplicated")
    func duplicatedHeaderStripped() throws {
        let (tmp, plugin) = try makeVault()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let url = try plugin.saveNote(title: "Тест", folder: "People", body: "kind: durable\ntags: [x]\n\n# Тест\n\n- факт", inVaultAt: tmp.path)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.components(separatedBy: "# Тест").count == 2)
        #expect(text.contains("type: person"))
    }

    @Test("Memory structure skill is registered")
    func structureSkill() {
        #expect(SystemSkillsCatalog.skill(withID: "system-memory-structure") != nil)
    }
}
