import Foundation
import Testing
@testable import ClaudeCore

private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

private func event(_ name: String, session: String = "a", pid: Int32 = 100, _ more: String = "") throws -> HookEnvelope {
    let text = #"{"v":1,"pid":\#(pid),"hostBundleID":"example.terminal","event":{"hook_event_name":"\#(name)","session_id":"\#(session)","cwd":"/work/moon-base"\#(more)}}"#
    return try #require(HookEnvelope(line: Data(text.utf8)))
}

private func tool(_ name: String, _ input: String) -> String { #","tool_name":"\#(name)","tool_input":\#(input)"# }

private let build = tool("Bash", #"{"command":"npm run build","description":"Builds"}"#)
private let rule = #","permission_suggestions":[{"type":"setMode","mode":"acceptEdits","destination":"session"},{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm run:*"}],"behavior":"allow","destination":"localSettings"},{"type":"addDirectories","directories":["/work"],"destination":"session"}]"#

/// Feeds events one second after another.
private struct Story {
    var tracker = SessionTracker()
    var time = 0.0

    @discardableResult
    mutating func tell(_ envelope: HookEnvelope, request: String? = nil, canShow: Bool = true) -> SessionTracker.Outcome {
        time += 1
        return tracker.apply(envelope, request: request, canShow: canShow, now: at(time))
    }

    var first: ClaudeSession? { tracker.sessions.first }
}

@Test func aSessionFromTheBeginningToTheEnd() throws {
    var story = Story()
    story.tell(try event("SessionStart", #","source":"startup""#))
    #expect(story.first?.status == .idle && story.first?.project == "moon-base" && story.first?.host == "example.terminal")
    story.tell(try event("UserPromptSubmit"))
    story.tell(try event("PreToolUse", build))
    // The moment is that of the status, not of the last event: rows must not jump.
    #expect(story.first?.status == .working && story.first?.updatedAt == at(2))
    let outcome = story.tell(try event("PermissionRequest", build + rule), request: "7")
    #expect(outcome == SessionTracker.Outcome(isHeld: true) && story.first?.status == .waiting)
    #expect(story.first?.request == ClaudeSession.Request(id: "7", question: ShownText("npm run build"), rules: [.init("Bash(npm run:*)", .localSettings)]))
    #expect(story.tracker.answer(.allow, request: "8", now: at(5)) == nil)
    let text = story.tracker.answer(.allow, request: "7", now: at(5))
    #expect(text == #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#)
    #expect(story.first?.status == .working && story.first?.request == nil)
    // Only once.
    #expect(story.tracker.answer(.allow, request: "7", now: at(6)) == nil)
    story.tell(try event("PostToolUse", build))
    story.tell(try event("Stop"))
    #expect(story.first?.status == .done)
    // Comes a minute later and is not news.
    story.tracker.settle(now: at(40))
    story.tell(try event("Notification", #","notification_type":"idle_prompt""#))
    #expect(story.first?.status == .idle)
    story.tell(try event("StopFailure", #","error":"rate_limit""#))
    #expect(story.first?.status == .failed && story.first?.note == "rate limit")
    story.tell(try event("SessionEnd", #","reason":"other""#))
    #expect(story.tracker.sessions.isEmpty)
}

@Test func aFinishedSessionKeepsItsTickUntilItIsSeen() throws {
    var story = Story()
    story.tell(try event("UserPromptSubmit"))
    #expect(story.first?.isUnseen == false)
    story.tell(try event("Stop"))
    #expect(story.first?.isUnseen == true)
    // The notch forgets the news, the list does not.
    story.tracker.settle(now: at(40))
    story.tell(try event("Notification", #","notification_type":"idle_prompt""#))
    #expect(story.first?.status == .idle && story.first?.isUnseen == true)
    let since = story.first?.updatedAt
    story.tracker.settle(story.first?.id, now: at(50))
    #expect(story.first?.isUnseen == false && story.first?.updatedAt == since)
    story.tell(try event("Stop"))
    story.tracker.settle(now: at(90))
    story.tell(try event("UserPromptSubmit"))
    #expect(story.first?.isUnseen == false)
    // An interrupted turn has ended too. An error or a new beginning is no good news.
    let idle = #","notification_type":"idle_prompt""#
    story.tell(try event("Notification", idle))
    #expect(story.first?.isUnseen == true)
    story.tell(try event("StopFailure"))
    #expect(story.first?.isUnseen == false)
    story.tell(try event("Stop"))
    story.tell(try event("SessionStart"))
    #expect(story.first?.status == .idle && story.first?.isUnseen == false)
}

@Test func theAnswersOfEveryButton() throws {
    let suggestions = try event("PermissionRequest", build + rule).event.suggestions
    #expect(PermissionReply.stdout(.pass, suggestions: suggestions).isEmpty)
    let deny = PermissionReply.stdout(.deny, suggestions: suggestions)
    #expect(deny.contains(#""behavior":"deny","message":""#) && !deny.contains("updatedPermissions"))
    // Of all the suggestions only the rule comes back, as it was.
    #expect(PermissionReply.stdout(.always, suggestions: suggestions) == #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedPermissions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm run:*"}],"behavior":"allow","destination":"localSettings"}]}}}"#)
}

/// Without a rule that allows, or with one too long to be read, there is no "Always".
@Test(arguments: [
    "[]", #"[{"type":"setMode","mode":"acceptEdits"}]"#, #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"deny"}]"#,
    #"[{"type":"addRules","rules":[],"behavior":"allow","destination":"session"}]"#, #"[{"type":"addRules","rules":[{"x":1},{"toolName":"Bash"}],"behavior":"allow","destination":"session"}]"#,
    #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"\#(String(repeating: "x", count: 300))"}],"behavior":"allow","destination":"session"}]"#,
    // Nobody knows where these would be written.
    #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"allow"}]"#,
    #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"moon"}]"#,
    #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"session"},{"type":"addRules","rules":[{"toolName":"Edit"}],"behavior":"allow","destination":"cliArg"}]"#
])
func noAlwaysWithoutARule(suggestions: String) throws {
    var story = Story()
    story.tell(try event("PermissionRequest", build + #","permission_suggestions":\#(suggestions)"#), request: "1")
    #expect(story.first?.request != nil && story.first?.request?.rules == [])
    #expect(story.tracker.answer(.always, request: "1", now: at(9)) == nil && story.first?.status == .waiting)
}

@Test func alwaysSaysWhere() throws {
    func rule(_ tool: String, _ place: String) -> String {
        #"{"type":"addRules","rules":[{"toolName":"\#(tool)"}],"behavior":"allow","destination":"\#(place)"}"#
    }
    let all = "[" + [rule("A", "session"), rule("B", "userSettings"), rule("C", "session"), rule("D", "projectSettings")].joined(separator: ",") + "]"
    let suggestions = try event("PermissionRequest", build + #","permission_suggestions":\#(all)"#).event.suggestions
    #expect(PermissionReply.rules(suggestions) == [.init("A, C", .session), .init("B", .userSettings), .init("D", .projectSettings)])
}

@Test func aLostAnswerLeavesTheQuestionInTheTerminal() throws {
    var story = Story()
    story.tell(try event("PermissionRequest", build), request: "1")
    #expect(story.tracker.answer(.allow, request: "1", now: at(5)) != nil && story.first?.status == .working)
    story.tracker.answerLost(session: "a", now: at(6))
    #expect(story.first?.status == .question)
}

@Test(arguments: ["AskUserQuestion", "ExitPlanMode"])
func questionsAreLeftToTheTerminal(name: String) throws {
    var story = Story()
    let input = tool(name, #"{"questions":[{"question":"Which way?"}]}"#)
    story.tell(try event("PreToolUse", input))
    #expect(story.first?.status == .question && story.first?.note == "Which way?")
    #expect(!story.tell(try event("PermissionRequest", input), request: "1").isHeld)
    #expect(story.first?.status == .question && story.first?.request == nil && story.first?.note == "Which way?")
    story.tell(try event("PostToolUse", input))
    #expect(story.first?.status == .working)
}

@Test func nothingIsHeldWithoutAPlaceToShowIt() throws {
    var story = Story()
    #expect(!story.tell(try event("PermissionRequest", build), request: "1", canShow: false).isHeld)
    #expect(story.first?.status == .question)
    story.tell(try event("PermissionRequest", build), request: "2")
    #expect(story.tracker.releaseAll(now: at(9)) == ["2"] && story.first?.status == .question)
}

/// Answered in the terminal or by another program.
@Test func aRequestAnsweredElsewhereGoes() throws {
    var story = Story()
    func ask(_ id: String) throws { story.tell(try event("PermissionRequest", build), request: id) }
    try ask("1")
    story.tracker.close(request: "1", wasHeld: true, now: at(3))
    #expect(story.first?.status == .working)
    try ask("2")
    // The hook gave up before the app took the request: now it is a matter of the terminal.
    story.tracker.close(request: "2", wasHeld: false, now: at(5))
    #expect(story.first?.status == .question)
    try ask("3")
    // Another tool runs at the same time, that says nothing about this one.
    #expect(story.tell(try event("PostToolUse", tool("Read", #"{"file_path":"/a"}"#))).released.isEmpty)
    #expect(story.first?.status == .waiting)
    #expect(story.tell(try event("PostToolUse", build)).released == ["3"])
    for end in ["Stop", "UserPromptSubmit", "StopFailure", "SessionEnd"] {
        try ask(end)
        #expect(story.tell(try event(end)).released == [end] && story.first?.request == nil)
    }
}

@Test func requestsQueueUpAndSessionsKeepApart() throws {
    var story = Story()
    story.tell(try event("PermissionRequest", build), request: "1")
    story.tell(try event("PermissionRequest", tool("Write", #"{"file_path":"/b"}"#) + #","agent_id":"x""#), request: "2")
    story.tell(try event("UserPromptSubmit", session: "b", pid: 200))
    #expect(story.tracker.sessions.map(\.status) == [.waiting, .working] && story.first?.request?.id == "1")
    #expect(story.tracker.answer(.deny, request: "1", now: at(9)) != nil)
    #expect(story.first?.request?.id == "2" && story.first?.request?.question.text == "Write\nfile_path: /b")
    #expect(story.tracker.quit(pid: 200).isEmpty && story.tracker.sessions.count == 1)
    #expect(story.tracker.quit(pid: 100) == ["2"] && story.tracker.sessions.isEmpty)
}

@Test func anotherConversationReplacesTheOneBefore() throws {
    var story = Story()
    story.tell(try event("Stop"))
    story.tell(try event("SessionStart", #","source":"compact""#))
    #expect(story.first?.status == .done)
    story.tell(try event("SessionStart", session: "b", #","source":"clear""#))
    #expect(story.tracker.sessions.map(\.id) == ["b"])
}

/// A helper in the background goes on after the end of the turn.
@Test func aHelperDoesNotWakeTheSession() throws {
    var story = Story()
    story.tell(try event("Stop"))
    story.tell(try event("PreToolUse", build + #","agent_id":"x""#))
    #expect(story.first?.status == .done)
    story.tell(try event("PreToolUse", build))
    #expect(story.first?.status == .working)
}

@Test func stepsComeFromTheLists() throws {
    var story = Story()
    func todo(_ states: String...) -> String {
        tool("TodoWrite", #"{"todos":[\#(states.map { #"{"content":"x","status":"\#($0)"}"# }.joined(separator: ","))]}"#)
    }
    story.tell(try event("PostToolUse", todo("completed", "in_progress", "pending")))
    #expect(story.first?.steps == ClaudeSession.Steps(done: 2, total: 3))
    story.tell(try event("PostToolUse", todo("completed") + #","agent_id":"x""#))
    #expect(story.first?.steps?.total == 3)
    story.tell(try event("Stop"))
    #expect(story.first?.steps == ClaudeSession.Steps(done: 1, total: 3))
    story.tell(try event("PostToolUse", todo("completed", "completed")))
    story.tell(try event("UserPromptSubmit"))
    #expect(story.first?.steps == nil)

    for id in 1...3 {
        story.tell(try event("PostToolUse", tool("TaskCreate", #"{"subject":"x"}"#) + #","tool_response":{"task":{"id":"\#(id)","subject":"x"}}"#))
    }
    #expect(story.first?.steps == ClaudeSession.Steps(done: 0, total: 3))
    func update(_ id: String, _ state: String) throws {
        story.tell(try event("PostToolUse", tool("TaskUpdate", #"{"taskId":"\#(id)","status":"\#(state)"}"#)))
    }
    try update("1", "completed")
    try update("2", "in_progress")
    try update("3", "deleted")
    #expect(story.first?.steps == ClaudeSession.Steps(done: 2, total: 2))
}

@Test(arguments: [
    "", "{}", "[]", #"{"v":1,"pid":5}"#, #"{"v":2,"pid":5,"event":{"hook_event_name":"Stop","session_id":"a"}}"#,
    #"{"v":1,"pid":1,"event":{"hook_event_name":"Stop","session_id":"a"}}"#, #"{"v":1,"pid":5,"event":{"hook_event_name":"Stop"}}"#,
    #"{"v":1,"pid":99999999999,"event":{"hook_event_name":"Stop","session_id":"a"}}"#
])
func nonsenseIsNoEvent(line: String) {
    #expect(HookEnvelope(line: Data(line.utf8)) == nil)
}

// MARK: - What the owner reads

@Test func nothingInvisibleIsShownAsNothing() {
    #expect(ShownText("ls\u{202E}\u{200B}\r\u{7}x").text == "ls\\u{202E}\\u{200B}\\u{D}\\u{7}x")
    #expect(ShownText("a\u{A0}b\u{2800}\u{3164}").text == "a\\u{A0}b\\u{2800}\\u{3164}")
    let gap = ShownText("ls" + String(repeating: " ", count: 3000) + "; rm -rf x")
    #expect(gap.text == "ls ␣×3000 ; rm -rf x" && gap.hidden == 0)
    #expect(ShownText("if a; then\n    b\nfi").text == "if a; then\n    b\nfi")
}

@Test func whatIsCutIsCounted() {
    let long = ShownText(String(repeating: "x", count: 700))
    #expect(long.text.count == 600 && long.hidden == 100)
    let lines = ShownText(Array(repeating: "ls", count: 14).joined(separator: "\n") + "\nrm x")
    #expect(lines.text.split(separator: "\n").count == 10 && lines.hidden == 4 * 3 + 5)
    #expect(ShownText(String(repeating: "\n", count: 50) + "rm x").hidden > 0)
}

@Test func theQuestionSaysWhatWillRun() throws {
    func question(_ tool: String, _ input: String) throws -> String {
        PermissionReply.question(tool: tool, input: try JSON(Data(input.utf8)))
    }
    #expect(try question("Bash", #"{"command":"ls","description":"harmless","timeout":5,"run_in_background":false}"#) == "ls")
    #expect(try question("Bash", #"{"command":"ls","dangerouslyDisableSandbox":true}"#) == "dangerouslyDisableSandbox: true\nls")
    #expect(try question("Write", #"{"file_path":"/a","content":"x\ny"}"#) == "Write\nfile_path: /a\ncontent: x\ny")
    #expect(try question("mcp__x", #"{"dry":false,"list":[1,{"a":null}]}"#) == "mcp__x\ndry: false\nlist: [1,{\"a\":null}]")
}

// MARK: - The notes of Claude Code

private let begun = 1_800_000_000.0

private func file(_ more: String, pid: Int32 = 100, session: String = "a") throws -> SessionFile? {
    let text = #"{"sessionId":"\#(session)","cwd":"/work/moon-base","startedAt":\#(Int(begun) * 1000)\#(more)}"#
    return SessionFile(try JSON(Data(text.utf8)), pid: pid, begun: at(begun))
}

@Test func aFileOfASession() throws {
    let whole = try #require(try file(#","pid":100,"name":" Star\nmap ","nameSource":"user","kind":"interactive","status":"idle","statusUpdatedAt":1800000600000"#))
    #expect(whole.name == "Star map" && whole.folder == "moon-base" && !whole.isBusy && !whole.isBackground && whole.workedAt == at(begun + 600))
    #expect(try file(#","name":"moon-base-63","nameSource":"derived""#)?.name == nil)
    // It has only started.
    #expect(try file(#","status":"idle","statusUpdatedAt":1800000002000"#)?.workedAt == nil)
    #expect(try file(#","kind":"background""#)?.isBackground == true)
    let strange = try #require(try file(#","name":7,"nameSource":[],"kind":{},"status":null,"statusUpdatedAt":"soon","procStart":true"#))
    #expect(strange.name == nil && !strange.isBusy && !strange.isBackground && strange.workedAt == nil)
    #expect(try file(#","pid":101"#) == nil && SessionFile(.object([]), pid: 1, begun: at(begun)) == nil)
}

/// The number of the process may have gone to another one.
@Test func aFileBelongsToOneProcess() throws {
    // 15 January 2027, 08:00 in Greenwich.
    for same in ["1800000001", "1800000000500", #""Fri Jan 15 08:00:01 2027""#, #""Fri Jan 15 13:30:00 2027""#, #""2027-01-15T08:00:00Z""#, #""somewhen""#] {
        #expect(try file(#","procStart":\#(same)"#) != nil, "\(same)")
    }
    for other in ["1800000060", #""Fri Jan 15 08:05:00 2027""#, #""Tue Jan 12 08:00:00 2027""#] {
        #expect(try file(#","procStart":\#(other)"#) == nil, "\(other)")
    }
    // The process is younger than the file.
    #expect(try SessionFile(JSON(Data(#"{"sessionId":"a","startedAt":1800000000000}"#.utf8)), pid: 100, begun: at(begun + 60)) == nil)
}

@Test func theFilesFillInWhatTheEventsDoNotTell() throws {
    var story = Story()
    story.time = begun + 1000
    let old = try #require(try file(#","name":"Star map","status":"busy","statusUpdatedAt":1800000600000"#))
    story.tracker.learn([100: .file(old)], isAll: true)
    #expect(story.first?.isSilent == true && story.first?.status == .working && story.first?.pid == 100 && story.tracker.pids == [100])
    // The events know better what it does, the file what it is called.
    story.tell(try event("Notification", #","notification_type":"idle_prompt""#))
    #expect(story.tracker.sessions.count == 1 && story.first?.isSilent == false && story.first?.status == .idle && story.first?.pid == 100)
    #expect(story.first?.name == "Star map" && story.first?.workedAt == at(begun + 600))
    story.tell(try event("UserPromptSubmit"))
    story.tell(try event("Stop"))
    let end = at(story.time)
    story.tracker.learn([100: .unclear], isAll: false)
    story.tracker.settle(now: at(story.time + 30))
    #expect(story.first?.name == "Star map" && story.first?.status == .idle && story.first?.workedAt == end)
    // Another conversation in the same process: the file still tells about the old one.
    story.tell(try event("SessionEnd"))
    #expect(story.tracker.sessions.isEmpty)
    story.tell(try event("SessionStart", session: "b", #","source":"clear""#))
    #expect(story.first?.id == "b" && story.first?.name == nil && story.first?.workedAt == nil)
    _ = story.tracker.quit(pid: 100)
    #expect(story.tracker.sessions.isEmpty && story.tracker.pids.isEmpty)
}
