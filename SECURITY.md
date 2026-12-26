# Security Policy

## Supported versions

Only the latest release receives fixes.

## Reporting a vulnerability

Please do not open a public issue. Use GitHub's **Report a vulnerability** (private security advisory) on the repository's Security tab. Include steps to reproduce and the impact.

## What to know

- Hooks run `~/Library/Application Support/Ithildin/bin/ithildin-hook` with the rights of your user. It talks only to a socket in that folder, which other users cannot open. A program that already runs as you can reach it, as it can reach `~/.claude/settings.json` itself.
- A permission is given only by a click in the notch. When the app is closed, busy or not visible, Claude Code asks in the terminal.
- The country comes from `ip-api.com` over plain HTTP: the network can read the request and forge the answer. The answer is only shown, nothing else depends on it. The part can be switched off.
- Models are downloaded from huggingface.co over HTTPS, redirects lead only to its own hosts, and a file is used only when its SHA-256 matches the one in the source. Summaries are written by a local `llama-server` that listens on 127.0.0.1 only while it works, on a random port and with a random key, and ends together with the app.
- Releases are signed ad hoc and not notarized.

## Of particular interest

Answering a Claude Code permission request without the person's click, what the installed hooks run, the local socket they talk to, and any way for recordings, transcripts or calendar events to leave the Mac.
