![Ithildin in the notch: Claude Code, meetings, recorder, calendar sync, country, flashes and calendar views](docs/screenshots/hero.gif)

<a href="https://4yvi.ru/videos/ithildin-en.mp4"><img src="docs/watch.svg" width="222" height="76" alt="Watch the video"></a>

<img src="docs/icon.png" width="128" alt="">

# Ithildin

[![CI](https://github.com/4yvi/ithildin/actions/workflows/ci.yml/badge.svg)](https://github.com/4yvi/ithildin/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A macOS app that lives in the notch and lights up when something needs you: Claude Code, the next meeting, a recording, calendar sync and the country of your IP address. Written in Swift; the interface uses no third-party packages. English | [Русский](README.ru.md)

> Early development. Version 0.2.7 works only on a MacBook with a notch, on its built-in screen.

![Claude Code asks for permission in the notch](docs/screenshots/claude.png)

## Features

- **Claude Code**: see whether it works, waits, is done or has stopped, and answer permission requests with Allow, Always or Deny. The open sessions are listed by name, with the time they were last at work. A finished one keeps a green tick until you open it or give it a new task.
- **Calendar**: minutes to the next meeting, a button to join it, a light that goes on for three minutes after the start until you are in, and the days ahead in one of eight views.
- **Meeting recorder**: notices a call, offers to record it, then writes a transcript and a summary on your Mac.
- **Live hints**: hears a question in a call and shows a short answer on a card, from your notes or from general knowledge. See [Live hints](#live-hints).
- **Calendar sync**: personal events become "Busy" blocks in the work calendar, work events are copied to the personal one.
- **Country**: the flag of the country your IP address belongs to, and a signal when it changes. The flag also waves in the menu bar; a new country makes it burst into pixels.
- **Light**: 18 flashes for events, 10 lights for what lasts, such as work or a recording, and 12 answers to the pointer. Settings > Effects has a choice for every single state. *Reduce motion* in macOS is respected.
- **Sounds**: 24 short ones in eight sets for ten actions, chosen or switched off in Settings > Sounds. Silent during calls and recordings, as far as Meeting Recorder is on to notice them.
- Every part can be switched off. English and Russian.

The closed notch shows icons on the left and their values on the right. Click it to open the panel, or let it open on hover in Settings > Notch; Esc or a click elsewhere closes it. Right-click it for Settings and Quit. Almost everything has a [keyboard shortcut](#keyboard-shortcuts). The menu bar has the flag of the country, with the address and Settings in its menu; it can be switched off in Settings > Country. The Dock shows an icon only while the settings or the texts of a recording are open.

![Five things at once in the closed notch](docs/screenshots/bar.png)

| The day | A recording |
| --- | --- |
| ![The open panel](docs/screenshots/day.png) | ![A recording with the Road calendar](docs/screenshots/recording.png) |

| Agenda | Road | Board | Timeline |
| --- | --- | --- | --- |
| ![Agenda](docs/screenshots/calendar-list.png) | ![Road](docs/screenshots/calendar-road.png) | ![Board](docs/screenshots/calendar-board.png) | ![Timeline](docs/screenshots/calendar-tape.png) |
| **Radio** | **Waveform** | **City** | **Space** |
| ![Radio](docs/screenshots/calendar-radio.png) | ![Waveform](docs/screenshots/calendar-sound.png) | ![City](docs/screenshots/calendar-city.png) | ![Space](docs/screenshots/calendar-space.png) |

![Settings](docs/screenshots/settings.png)

The pictures show invented data and are made by `scripts/snapshots.sh --readme`.

## Install

Requires a MacBook with a notch, Apple silicon and macOS 26 or later. Download the `.dmg` from [Releases](https://github.com/4yvi/ithildin/releases/latest) and drag Ithildin to Applications, or [build it](#build).

The app is ad-hoc signed (no paid Apple Developer ID). If macOS blocks a downloaded build, run:

```sh
xattr -dr com.apple.quarantine /Applications/Ithildin.app
```

## First start

1. Open Ithildin. The first time it shows its settings; later click the notch and press **Settings**, or open Ithildin again.
2. **General**: allow the calendars and, if you want to record, the microphone and call audio. When it is opened from Applications for the first time, Ithildin adds itself to the programs that start at login; switch that off here or in System Settings. From another folder it does not start at login.
3. **Claude Code**: press **Connect**, see below.
4. **Calendar Sync** is off at first. If you want it, switch it on, choose the personal and the work calendar, press **Turn on**, look at what the first sync would do, and confirm. Until then nothing is written.
5. If you use Meeting Reporter, CalMirror or FlagSentry, read [Moving from the older apps](#moving-from-the-older-apps) first.

## Claude Code

Nothing is written before you press **Connect**. Then Ithildin

- copies `~/.claude/settings.json` to `settings.json.before-ithildin-<date>-<time>` next to it and shows where the copy is;
- puts a small helper into `~/Library/Application Support/Ithildin/bin/ithildin-hook`;
- adds one hook to each of `SessionStart`, `SessionEnd`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop` and `StopFailure`:

```json
{
  "matcher": "*",
  "hooks": [
    {
      "type": "command",
      "command": "h=\"$HOME/Library/Application Support/Ithildin/bin/ithildin-hook\"; [ -x \"$h\" ] && exec \"$h\" || cat > /dev/null",
      "timeout": 5
    }
  ]
}
```

For `PermissionRequest` the timeout is 86400 seconds, so that you can take your time. Your other settings and hooks stay. If the file is not valid JSON, it is left alone.

The helper passes each event to the app through a socket on your Mac. If Ithildin is closed or does not answer, the helper leaves without a word and Claude Code asks in the terminal as usual. **Always** appears only when Claude Code itself suggests a rule, and keeps that rule. Questions with several choices and plans are answered in the terminal, the notch only opens it.

Once connected, Ithildin also reads the small files Claude Code keeps about its running sessions, `~/.claude/sessions/<pid>.json`: the name of a session, its folder, whether it is busy and since when. That is how the list knows names and sessions opened before Ithildin. Nothing is written there, no other file of that folder is opened, and nothing of it leaves the Mac. The names are hidden during a call and a recording, when others may see your screen. The form of these files is not documented: if it changes, you see the name of the folder instead. **Open** brings the program with the session to the front; in Narsil 0.7.0 and later it opens the tab of the session.

To undo it, press **Disconnect**: only Ithildin's hooks are taken out. The copies of the settings file stay, delete them when you no longer need them.

## Permissions

macOS asks when you press **Allow access** in Settings > General, and for the microphone and the sound of calls also when you first record. After a refusal the button opens System Settings. Without a permission only its own part does not work.

| Permission | What for |
| --- | --- |
| Calendars, full access | shows meetings; calendar sync also writes |
| Microphone | your side of a recorded meeting, a question you ask by voice, and with hints on your side of a work call and whatever is said near the Mac outside a call |
| Screen & System Audio Recording | the other side of the call, for recordings and hints. macOS hands over the sound together with the screen; no picture is kept |

As the app is ad-hoc signed, macOS may ask again after an update.

## Meetings

Each recording is a folder with `me.m4a` (your microphone), `others.m4a` (everyone else), `transcript.md` and `summary.md`, and two small files of its own, `manifest.json` and `transcription.json`. Sound is deleted 30 days after the meeting, but only once it has a transcript; choose another time or *Always* in Settings. A recording that has become too old loses its sound a day later. Texts stay.

**Start recording** in the panel records a meeting that Ithildin has not noticed. Below it are the last three recordings, and the small arrow under them shows five more with every click; **Summary** and **Transcript** open a window with both texts. There you can search, copy a whole text as Markdown, listen to either side of the call in QuickTime Player and open the folder. Links in the texts cannot be clicked, and nothing is loaded from the network. The list is hidden during a call.

![The summary of a recording](docs/screenshots/reader.png)

The first transcript needs about 3 GB of models, which are downloaded once: Whisper large-v3-turbo, the Silero voice detector and Qwen3-4B-Instruct. GigaAM, 254 MB, is downloaded as soon as you choose it, a language for Apple's model by macOS. Every model is compared with a known checksum. Models that Meeting Reporter has downloaded are used where they are. The summary is written by a small model: check names, numbers and dates against the transcript.

**Transcribe again** in the window with the texts writes another transcript with another model, as long as the sound is there. It stands beside the first one, which stays as it is, and so does the summary.

> **Recording consent.** Many countries and companies require everyone on the call to agree to being recorded. Tell people you are recording. You are responsible for complying with the law.

## Live hints

Switch **Hints** on in the panel. It needs [Claude Code](https://code.claude.com) 2.1.248 or later, installed and logged in; there is no API key, and the hints use the limits of your Claude plan.

- **In a call** Ithildin answers every question of substance it hears, whoever is asked, at the right edge of the screen: the point first, up to four details, the source with its date. A recording is not needed. While you record, your own questions are answered too. Without a recording press the yellow microphone in the panel to ask, and again when you have finished.
- **In a work meeting** a card also comes up without a question, when the talk turns to something your notes know about or when a choice is being weighed. Its first line is the subject. There is one such card at a time, at most every 40 seconds, and questions always go first. For this Ithildin follows both sides, without a recording too: your microphone is open while the program of the call uses it. **Don’t listen to me** in the panel closes it for this call. In **Interview** there are no such cards, and without a recording the microphone is open only for your question.
- The summaries of your finished recordings are searched too, the transcripts are not.
- **Outside a call** the microphone listens by itself: just ask, or say "find", "show me", "remind me". The button in the panel or ⌃⌥M turns it off and on. While another program uses the microphone, for a dictation or a voice message, Ithildin lets go of it. With Bluetooth headphones it takes the microphone of the Mac, so that the headphones keep their sound. If the lid is shut or the Mac has no microphone, it does not listen until you press the button; then it uses the headphones until you switch hints off. It also hears people beside you and a video from the loudspeakers.
- You can always type the question.
- Hints begin with **Work meeting** every time: your notes come first, and only what has nothing to do with your work is answered from general knowledge. **Interview** answers from general knowledge first and holds until you switch hints off. If somebody goes on right after a question (“What is better for the catalogue? Postgres or Mongo?”), the same card answers the whole of it: the first answer comes at once and is replaced when the better one is ready, at most once. If the notes answer only a part, the card says what is missing. If they have no answer, it shows the closest thing found and says so.
- A card leaves after a minute. It waits while the pointer is on it, and it can be pinned.
- Hints switched on during a call switch themselves off after it, others stay on until you switch them off or quit Ithildin.

In Settings > Hints choose a main folder, other folders, or all folders where you have used Claude Code. Only `.md`, `.markdown` and `.txt` files are read. Hidden files, folders such as `private`, `secrets` and `keys`, and files whose names speak of passwords, keys or tokens are left out. This goes by names: a password inside an ordinary note is not noticed, so choose the folders with care.

Live speech is understood **only in Russian** for now, with GigaAM, which is downloaded when you first need it (254 MB). TinyASR (33 MB, downloaded too) listens beside it and notices the end of a question sooner. Names and abbreviations are sometimes misheard, and an answer may be wrong: check what matters.

> Ithildin asks macOS to leave the cards out when the screen is shared, recorded or photographed, so they are missing in your own screenshots too. Neither macOS nor the other programs guarantee it: do not rely on it, share a single window. The notch itself stays visible. Some companies do not allow such help in interviews or do not want the text of their calls sent to an outside service. Ask first; that is your responsibility.

## Keyboard shortcuts

They work in every program and are changed or removed in Settings > Keyboard Shortcuts. The letters are the first ones of the English words (V as in video call, Q as in quiet), X is the cross that closes, and ⇧ is for what is next to it. ⌃ is Control, ⌥ is Option, ⇧ is Shift.

| Shortcut | What it does |
| --- | --- |
| ⌃⌥H | **H**ints on or off |
| ⌃⌥M | **M**icrophone of the hints: in a call it begins and ends a question, at other times it turns the microphone off and on |
| ⌃⌥A | **A**sk: opens the panel with the cursor in the field, and switches the hints on |
| ⌃⌥W | **W**ork meeting or interview |
| ⌃⌥X | puts away all cards that are not pinned |
| ⌃⌥P | **P**ins or unpins the latest card |
| ⌃⌥R, ⌃⌥⇧R | starts or stops the **r**ecording; goes on with it when the notch asks whether to stop |
| ⌃⌥S, ⌃⌥⇧S | **s**ummary of the last meeting; its transcript |
| ⌃⌥N | opens or closes the panel of the **n**otch |
| ⌃⌥, | settings |
| ⌃⌥Q | **q**uiet: all sounds off or on |
| ⌃⌥V | joins the **v**ideo call that is on or begins within 15 minutes; of several the one whose beginning is nearest |
| ⌃⌥[, ⌃⌥] | a day back or forward in the panel |
| ⌃⌥Y | s**y**ncs the calendars now |
| ⌃⌥O | **o**pens the session of Claude that waits for an answer, otherwise the one that has finished last |
| ⌃⌥⇧A, ⌃⌥⇧D | **a**llows or **d**enies the request of Claude, only when its buttons have been on the screen for a second. There is none for *Always* |

Rest the pointer on a button of the panel, and its shortcut appears beside it. More actions, such as switching a part on or off, have no shortcut until you choose one. If a part is off or there is nothing to do, a shortcut does nothing.

The page says when a shortcut is used by another action or by macOS. Of other programs it can only find those that keep a shortcut to themselves: if one shares it, both react, so choose another one. VoiceOver uses ⌃⌥ for its own commands; if you work with it, choose others here or set VoiceOver to Caps Lock.

## Which speech model to choose

Ithildin turns the sound of a meeting into text on your Mac, with a model you choose in Settings > Meeting Recorder: **Whisper** (the default), **GigaAM** or **Apple**. **If your calls are in Russian, switch to GigaAM**: of the four models we ran on the same Russian recordings it did best.

> **Calls in English?** We have not tested them. GigaAM knows English too, but its lead here is measured on Russian only. For calls mostly in English or another language we suggest Whisper, which is why it is the default.

![Russian speech: GigaAM disagrees with the majority least, TinyASR is the fastest, Whisper the slowest, Apple disagrees most](docs/speech.svg)

| | GigaAM v4 | TinyASR | Whisper large-v3-turbo | Apple dictation |
| --- | --- | --- | --- | --- |
| Disagrees with the majority, 5 calls | **6.5%** | 10.8% | 12.9% | 25.1% |
| Disagrees with the majority, a whole call of 68 minutes | **5.6%** | 11.7% | 13.8% | 22.7% |
| Time for 50 minutes of sound | 40 s | **34 s** | 2 min 15 s | 1 min 47 s |
| Time for the whole call, both tracks | 1 min 57 s | **1 min 24 s** | 4 min 13 s | 4 min 33 s |
| Size of the model | 254 MB | **38 MB** | 574 MB | part of macOS |
| Languages | Russian, English | 75, in packs | about 100 | over 30, one at a time |
| Licence | MIT | GPL-3.0 | MIT | part of macOS |
| In Ithildin | yes, for Russian | no | default | yes |

**What we saw**

- **GigaAM** (Sber) loses the fewest words and is over twice as fast as Whisper. It sometimes adds an "Mm-hmm" nobody said, breaks sentences at pauses and spells out web addresses.
- **TinyASR** (Telegram) is the fastest and gives the cleanest text. We left it out for two reasons: its GPL-3.0 licence would extend to the whole app we hand out, while Ithildin is MIT, and it drops short replies.
- **Whisper** writes English terms and abbreviations well and knows the most languages, so it is our suggestion for calls that are not in Russian. It loses words when the other side is hard to hear.
- **Apple** needs no download. In Russian it often puts a similar-sounding word and no punctuation.

<details>
<summary>How we compared</summary>

- **Recordings.** Five real work calls in Russian with English terms: five minutes of each, microphone and call audio as separate tracks, 50 minutes in all. Then one whole call of 68 minutes, 136 minutes of sound. The calls are confidential, so neither the sound nor the texts are published.
- **Where.** A MacBook Pro with M1 Pro and 16 GB, one model at a time. No sound and no text was sent to any service. Whisper ran on the GPU, GigaAM and TinyASR on six processor threads; Apple's model decides for itself.
- **Versions.** GigaAM v4 e2e RNN-T int8 through ONNX Runtime 1.32, as in Ithildin; TinyASR, the `en-ru-uk` pack, beam 4; Whisper large-v3-turbo q5_0 through whisper.cpp with the Silero voice detector, set up as in Ithildin; Apple's `DictationTranscriber` for ru-RU on macOS 27.3, as in Ithildin, which plays it pauses so that the times of the words are right; that costs it some time. Apple's newer `SpeechTranscriber` does not know Russian.
- **Score.** Nobody has typed these calls by hand, so there is no true error rate. We lined the four texts up word by word. Where at least two of the other three models heard the same word, we counted how often this one had another word or none. Case, punctuation, fillers such as "um" and a few tiny words such as "well" and "and" do not count.
- **Limits.** The score shows agreement, not truth: one model can be right against three. Five calls are few. GigaAM's lead over the others is larger than chance would explain, the gap between TinyASR and Whisper is not. Other languages, voices and microphones may give another order.

</details>

## Privacy

No accounts, no analytics, no server of ours. Ithildin itself goes online for two things only:

- **Country**: [api.ipify.org](https://www.ipify.org) is asked for your IP address over HTTPS every second and when the network changes; not while the screen is asleep. It sees the address, as any site does. [ip-api.com](https://ip-api.com) is told the address only when it is a new one, to name its country, or is asked instead when ipify does not answer. Its free plan has no HTTPS, so the network you are on can see that request and forge the answer, and it is for non-commercial use. Switch off *Show country* and no requests are made.
- **Models**: downloaded from huggingface.co before the first transcript, GigaAM when you choose it, TinyASR when you switch hints on. A language for Apple's model comes from Apple.

**While hints are on**, text leaves your Mac through your own Claude Code and goes to Anthropic: what sounds like a question with the lines before it, as recognized text (of the others in a call, your own too if a recording runs, and outside a call of whoever speaks near the Mac), the question you ask yourself, the matching pieces of your notes, the names and headings of the files in the chosen folders and the beginning of the `CLAUDE.md` of the main folder, or of all of them if you have not chosen one. **In a work meeting** the last two minutes of the conversation, both sides, go there as text as well, several times a minute at most, whether or not anybody has asked something, together with matching pieces of your notes and of the summaries of old recordings. If you mute yourself in a program that keeps the microphone open for itself, Ithildin still hears you; press **Don’t listen to me** then. Outside a call everything said near the Mac is recognized on the Mac for this, all the time until you turn the microphone or the hints off. The sound stays on the Mac and is not kept. This Claude Code runs without tools, hooks and connections, so it cannot open or change anything; its sessions are not kept. With hints off nothing of this happens.

GigaAM runs on ONNX Runtime, a library by Microsoft whose official build reports how it is used. Ithildin switches that off and runs GigaAM in a program of its own that has no access to the network; without that protection it does not start.

Apart from the hints, recordings, transcripts, summaries, calendar events and what Claude Code does are handled on this Mac. Calendar sync writes through the macOS calendar, which passes the changes on to your calendar accounts as usual: the work calendar gets blocks without titles, places or people, the personal one gets full copies of work events. The recordings folder is yours to choose; a folder in a cloud drive goes to that cloud.

Files are kept in `~/Library/Application Support/Ithildin`, recordings in `~/Movies/MeetingReporter` unless you choose another folder.

## Moving from the older apps

Ithildin replaces [Meeting Reporter](https://github.com/4yvi/MeetingReporter), CalMirror and FlagSentry. It copies the settings of the first two and only reads them: those of CalMirror at the first start, those of Meeting Reporter when you take over. Two programs must not write to the same calendars or process the same recordings, so sync and recording wait until you press **Take over**.

1. **CalMirror.** In Settings > Calendar Sync press **Dry run**. The events CalMirror has made are recognised, so little or nothing should be left to add or remove. Quit CalMirror and switch off its start at login. Press **Take over**, look at the dry run it shows, and confirm.
2. **Meeting Reporter.** Let it finish recording and transcribing, quit it and switch off its start at login. Press **Take over** in Settings > Meeting Recorder: it shows for how long sound will be kept and how many recordings are older, then press again. The old recordings stay where they are and appear in the list. Old sound is cleaned up only from then on, by the time you have set.
3. **FlagSentry.** Quit it and switch off its start at login. There is nothing to move.

**Going back:** quit Ithildin, switch off its start at login and open the older apps again. They keep their own settings, and events and recordings are kept in the same form.

## Uninstall

1. Press **Disconnect** in Settings > Claude Code.
2. If you do not want to keep the mirrored events, press **Remove all mirrored events** in Settings > Calendar Sync.
3. Quit Ithildin and delete it from Applications.
4. Delete `~/Library/Application Support/Ithildin` and run `defaults delete io.github.4yvi.Ithildin`. Recordings stay.

## Limits of 0.2.7

- Only a Mac with a notch. On an external screen, or with the lid closed, only the cards of the hints are shown.
- Another app that draws in the notch lies over Ithildin or under it. Use one at a time.
- Everyone else on a call is one speaker in the transcript.
- Calendar sync works only while Ithildin runs.
- Two seconds after the program of a call has let go of the microphone, Ithildin asks whether to stop the recording. If the program plays nothing either, the call is over, and without an answer the recording stops after 30 seconds. If it still plays, you may only be muted: the recording goes on, and after two hours of that (four in a recording without a call) it asks again, unless the call can still be heard. What is recorded is kept.
- It cannot tell a call from other sound of the same program: with music playing in another tab after a call in the browser, the recording does not stop by itself.
- A call is noticed after 3 seconds when its program uses the microphone and plays sound, and after 10 seconds with the microphone alone. A voice message or a dictation that takes longer is offered for recording too.

## Build

Requires Xcode 26 or later, and CMake (`brew install cmake`) for the speech and language engines.

```sh
git clone https://github.com/4yvi/ithildin.git
cd ithildin
scripts/build-native.sh        # whisper.cpp, llama.cpp, ONNX Runtime and TinyASR into Vendor/, once; needs cmake and cargo
swift test
scripts/package.sh --install   # /Applications/Ithildin.app, quit a running one first
```

Look around without touching anything real:

```sh
swift run Ithildin --demo --mix 22
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), [docs/architecture.md](docs/architecture.md) and [SECURITY.md](SECURITY.md).

## Author

<img src="docs/author.gif" width="113" align="left" alt="">

Ithildin is made by **Alexey Trofimov**.

[4yvi.ru](https://4yvi.ru) · [Other projects](https://github.com/4yvi?tab=repositories) · [Report a bug](https://github.com/4yvi/ithildin/issues)

<br clear="left">

## License

[MIT](LICENSE). Third-party components: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Claude and Claude Code are marks of Anthropic; Ithildin is not affiliated with it.
