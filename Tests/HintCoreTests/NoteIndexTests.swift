import Foundation
@testable import HintCore
import Testing

private let now = Date(timeIntervalSince1970: 1_790_000_000)

private func file(_ path: String, daysAgo: Double = 1, isMain: Bool = false) -> NoteFile {
    NoteFile(path: path, root: "/notes", isMain: isMain, modified: now - daysAgo * 86_400)
}

struct NoteIndexTests {
    @Test func aWordIsFoundInItsOtherForms() {
        var index = NoteIndex()
        let text = "# Склад\n\n## Приёмка\nНакладная Марса подписана, отгрузка в среду.\n"
        index.replace(file: file("/notes/a.md"), chunks: NoteChunker.chunks(text, isMarkdown: true))
        index.replace(file: file("/notes/b.md"), chunks: NoteChunker.chunks("Совсем о другом: телескоп и купол.", isMarkdown: true))
        let found = index.search(["накладных", "отгрузки"], now: now)
        #expect(found.hits.map(\.file.name) == ["a.md"] && found.isHit)
        #expect(found.hits.first?.chunk.headings == ["Склад", "Приёмка"])
        // One word of three is not an answer.
        #expect(!index.search(["накладная", "венера", "бюджет"], now: now).isHit)
    }

    @Test func theLaterOfTwoEqualNotesComesFirstAndAGoneOneNotAtAll() {
        var index = NoteIndex()
        let chunks = [NoteChunk(headings: [], line: 1, text: "The dome of the moon base is late")]
        index.replace(file: file("/notes/old.md", daysAgo: 200), chunks: chunks)
        index.replace(file: file("/notes/new.md", daysAgo: 2), chunks: chunks)
        // Its name is newer than the file.
        index.replace(file: file("/notes/2020-01-02-plan.md", daysAgo: 0), chunks: chunks)
        #expect(index.search(["dome"], now: now).hits.map(\.file.name) == ["new.md", "old.md", "2020-01-02-plan.md"])
        index.replace(file: file("/notes/new.md", daysAgo: 1), chunks: [NoteChunk(headings: [], line: 1, text: "Nothing")])
        index.remove(path: "/notes/old.md")
        #expect(index.search(["dome"], now: now).hits.map(\.file.name) == ["2020-01-02-plan.md"])
    }

    @Test func aNameWrittenByEarIsFoundInLatinLetters() {
        #expect(LatinLetters.spellings(of: "кафка").first == "kafka" && LatinLetters.spellings(of: "абсде").contains("abcde") && LatinLetters.spellings(of: "dome").isEmpty)
        var index = NoteIndex()
        index.replace(file: file("/notes/a.md"), chunks: [NoteChunk(headings: [], line: 1, text: "ABCDE-123: the glass of the dome")])
        index.replace(file: file("/notes/b.md"), chunks: [NoteChunk(headings: [], line: 1, text: "Склад и телескоп 123")])
        #expect(index.search(["АБСДЕ", "123"], now: now).hits.first?.file.name == "a.md" && index.search(["склад"], now: now).hits.map(\.file.name) == ["b.md"])
        // Neither a short word nor the beginning of another one.
        index.replace(file: file("/notes/c.md"), chunks: [NoteChunk(headings: [], line: 1, text: "The api of mongodb")])
        #expect(index.search(["апи"], now: now).hits.isEmpty && index.search(["монго"], now: now).hits.isEmpty)
        // Unless somebody has said that it may be one.
        #expect(index.search(["монго"], now: now, guessesNames: true).hits.map(\.file.name) == ["c.md"] && index.search(["апи"], now: now, guessesNames: true).hits.isEmpty)
    }

    @Test func theRegistersOfAllFoldersAreNamedFirst() {
        var index = NoteIndex()
        func add(_ path: String, _ root: String, _ title: String, age: Double) {
            let file = NoteFile(path: path, root: root, isAtTop: true, modified: now - age, title: title)
            index.replace(file: file, chunks: [NoteChunk(headings: [title], line: 1, text: "In progress: \(title)")])
        }
        add("/a/moon/TASKS.md", "/a/moon", "Tasks of the base", age: 9000)
        add("/a/home/KANBAN.md", "/a/home", "Things to do at home", age: 9000)
        for number in 0..<20 { for root in ["/a/moon", "/a/home"] { add("\(root)/note\(number).md", root, "Note \(number)", age: Double(number)) } }
        // Without a main folder all are equal, and each is told by its folder and its heading.
        let names = index.topNotes(longest: 120)
        #expect(names.contains("moon/TASKS.md: Tasks of the base\n") && names.contains("home/KANBAN.md: Things to do at home\n"))
        let found = index.search(["moon/TASKS.md", "home/KANBAN.md", "progress"], now: now)
        #expect(Set(found.hits.prefix(2).map(\.file.name)) == ["TASKS.md", "KANBAN.md"])
    }

    @Test func aFileThatIsAskedForByItsNameComesFirst() {
        var index = NoteIndex()
        let tasks = NoteFile(path: "/notes/moon/TASKS.md", root: "/notes/moon", isAtTop: true, modified: now, title: "Register of tasks")
        index.replace(file: tasks, chunks: [NoteChunk(headings: ["Register of tasks"], line: 1, text: "Done: the glass"), NoteChunk(headings: [], line: 9, text: "In progress: the dome")])
        index.replace(file: file("/notes/a.md"), chunks: [NoteChunk(headings: [], line: 1, text: "What is in progress, progress of all and progress alone")])
        let found = index.search(["TASKS.md", "progress"], now: now)
        #expect(found.isHit && found.hits.map(\.file.name) == ["TASKS.md", "TASKS.md", "a.md"] && found.hits[0].chunk.line == 9)
        #expect(index.topNotes(longest: 100) == "moon/TASKS.md: Register of tasks\n" && index.topNotes(longest: 10).isEmpty)
    }

    @Test func aLongPartIsCutAndAShortOneJoined() {
        let long = Array(repeating: "Ten words of nothing much about the moon and Mars.", count: 60).joined(separator: "\n")
        let text = "# Base\nShort.\n## Dome\nAlso short.\n```\n# no heading\n```\n## Long\n\(long)\n"
        let chunks = NoteChunker.chunks(text, isMarkdown: true)
        #expect(chunks.allSatisfy { $0.text.count <= NoteChunker.longest } && chunks.count >= 3)
        #expect(chunks[0].headings == ["Base"] && chunks[0].text.contains("## Dome\nAlso short.\n```\n# no heading"))
        #expect(chunks.last?.headings == ["Base", "Long"])
    }

    @Test func secretsAreNotRead() {
        for name in [".env", "id_rsa", "id_rsa.txt", "API-Tokens.md", "server.key.txt", "hints.md", "transcript.giga.md", "photo.png", "SSH.md", "api-key.md", "мои пароли.txt", "Доступы.md", "токены.md"] {
            #expect(!HintExclusions.isOpen(file: name), "\(name)")
        }
        #expect(["TASKS.md", "keyboard.md", "доступность.md"].allSatisfy(HintExclusions.isOpen(file:)) && HintExclusions.isOpen(file: "notes.TXT"))
        #expect(["private", "Secrets", ".git", "node_modules"].allSatisfy(HintExclusions.isClosed(folder:)))
    }

    @Test func aFolderThatHoldsTooMuchWaitsForItsOwner() {
        var settings = HintSettings()
        let home = "/Users/neil", projects = home + "/projects", moon = projects + "/moon", mars = projects + "/mars"
        func list(isProject: @escaping (String) -> Bool = { _ in false }) -> [String: Bool] {
            let all = ProjectFolder.list(
                ["/", home, home + "/Desktop", projects, moon, mars, "/private/tmp/x", home + "/private/x", home + "/data/log"],
                settings: settings, home: home, temporary: ["/private/tmp"], closed: [home + "/data"], isProject: isProject
            )
            return Dictionary(uniqueKeysWithValues: all.map { ($0.path, $0.isOn) })
        }
        #expect(list().filter(\.value).keys.sorted() == [mars, moon])
        #expect(list()[home + "/data/log"] == nil && list().count == 8)
        #expect(list { $0 == projects }[projects] == true)
        settings.includedProjects = [home + "/Desktop"]
        settings.excludedProjects = [moon]
        #expect(list().filter(\.value).keys.sorted() == [home + "/Desktop", mars])
    }
}
