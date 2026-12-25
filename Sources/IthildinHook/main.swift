import Foundation

// Claude Code runs this on every hook. Until the app listens, it takes the event and says nothing,
// which leaves the decision to Claude Code. The exit code is always 0: 2 would block the tool.
_ = try? FileHandle.standardInput.readToEnd()
exit(0)
