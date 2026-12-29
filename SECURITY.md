# Security Policy

## Supported versions

Only the latest release receives fixes.

## Reporting a vulnerability

Please do not open a public issue. Use GitHub's **Report a vulnerability** (private security advisory) on the repository's Security tab. Include steps to reproduce and the impact.

## What to know

- Hooks run `~/Library/Application Support/Ithildin/bin/ithildin-hook` with the rights of your user. It talks only to a socket in that folder, which other users cannot open. A program that already runs as you can reach it, as it can reach `~/.claude/settings.json` itself.
- A permission is given only by a click in the notch. When the app is closed, busy or not visible, Claude Code asks in the terminal.
- Once the hooks are connected, and only while the part is switched on, the app reads `~/.claude/sessions/<pid>.json` of processes that run as you: at its start, when the notch opens, with the events of a session, and every 10 seconds while the open panel shows a session without hooks. Only plain files of up to 64 KB are read, no links and no files of other users. The `.key` files beside them are never opened, nothing is written there, and nothing read there is saved or sent anywhere. The text is only shown: it cannot give a permission.
- The IP address comes from `api.ipify.org` over HTTPS, every second. Its country comes from `ip-api.com` over plain HTTP, asked only when the address has changed or ipify does not answer: the network can read that request, with the address in it, and forge the answer. The answers are only shown, nothing else depends on them. The part can be switched off.
- Models are downloaded from huggingface.co over HTTPS, redirects lead only to its own hosts, and a file is used only when its SHA-256 matches the one in the source. Summaries are written by a local `llama-server` that listens on 127.0.0.1 only while it works, on a random port and with a random key, and ends together with the app. GigaAM runs in `ithildin-speech`, which puts itself into a sandbox without a network before it loads ONNX Runtime, does not work when that fails, and ends together with the app too.
- Releases are signed ad hoc and not notarized.

## Of particular interest

Answering a Claude Code permission request without the person's click, what the installed hooks run, the local socket they talk to, and any way for recordings, transcripts or calendar events to leave the Mac.
