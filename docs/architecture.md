# Architecture

One process, `Ithildin.app`, without a Dock icon until a window is open, and one small helper, `ithildin-hook`, which Claude Code runs. Logic is in modules without UI; the app target holds the windows and everything that touches the system.

## Modules

| Module | What is in it |
| --- | --- |
| `IthildinKit` | shared value types: colours, languages, motion, the home folder |
| `LightCore` | the light around the notch: geometry, 18 bursts, 9 work effects, 12 hover effects |
| `SoundCore` | 24 tunes and eight instruments, turned into samples without any files; the settings of the sounds |
| `PixelCore` | pixel icons, marks and flags |
| `HintCore` | live hints without windows and processes: what is a question, the index of the notes, the prompts and answers, the cards |
| `NotchCore` | states and their order, opening and closing, sizes, settings, texts in two languages |
| `CalendarCore` | a day of meetings, overlaps, links, the numbers behind the eight views |
| `ClaudeCore` | hook events, sessions, permission replies, changes to `settings.json` |
| `RecorderCore` | noticing calls, the files of a recording, transcripts, summaries, retention |
| `SpeechCore` | what GigaAM needs besides ONNX Runtime: cutting speech, decoding, telling a question from the marks of TinyASR, the lines its program tells the app |
| `SyncCore` | what to add, change and remove to keep two calendars in step |
| `CountryCore` | reading the answers about the IP address, what to ask next, noticing a new country |
| `Ithildin` | windows, panel, settings, services, demo, pictures and measurements |
| `ithildin-hook` | hands one hook event to the app; no Foundation, so that it starts quickly |
| `ithildin-speech` | GigaAM on ONNX Runtime, one process for each recording, and one that listens while hints need it, with TinyASR beside it |

Each core module depends only on `IthildinKit`, except `NotchCore`, which also uses `LightCore`, `PixelCore`, `SoundCore` and `HintCore`.

## From an event to the screen

1. A service (`Services/`) changes and calls `onChange`. The services answer to the protocols in `Providers.swift`; `DemoWorld` answers to the same ones with an invented day, and `NoServices` stands in for a part that is missing.
2. `LiveStates` gathers what is on, the newest first, and lets good news go after its time (`Lifetimes`): done 30 s, summary 60 s, "another one started" 10 s, country 8 s, calendars in sync 4 s.
3. `IslandModel` puts the states into words with `ContentBuilder`.
4. `NotchMachine` decides what is open. It is a pure state machine: an input goes in, effects come out.
5. `NotchController` carries the effects out: it moves the windows, starts the light and the clock.

`StateSpec` in `StateID.swift` lists for each of the 20 states its importance, colour, icon, motion and whether it opens the card by itself. The place of a part in the bar never changes.

## Windows

- `LightWindow` spans the screen, never changes its size and lets every click through. It holds the shade, the glow, the black shape and the moving light.
- `IslandWindow` holds the bar and the panel. It takes the keyboard only when the panel was opened by a click, so hovering never takes the focus away.

- `GlassWindow` is the base of the settings (`SettingsWindow`) and of the window with the texts of a recording (`ReaderWindow`). Both may be open together. It fills the screen on a double click on its header and remembers the frame it came from.
- `DockPresence` counts these windows. The app is in the Dock and in Cmd+Tab from the first one to the last, also while one is minimised; then the keyboard goes back to the program that had it, or to the next one if that has quit. The window about the app (`AboutWindow`, with the frame of the system, so no `GlassWindow`) counts too. The demo, the pictures and the measurements never get there.

The panel begins with three recordings, `PanelHost` counts how many are asked for and forgets it when the panel closes. While the notch grows or shrinks because of the list, `IslandView` tells the panel where the edge is on every tick, and `RecordingsScroll` moves the arrow and the bottom line along with it: one clock for both. A panel that would be higher than the screen shortens the list (`SizeRules.listHeight`), which then scrolls by itself; under three rows it does not go, from there on the whole panel is scrolled. The recorder reads all recordings away from the main thread, at the start, after another folder is chosen and once a day.

`ScreenTracker` finds the screen with a notch. Without one there is only `HintWindow` with the cards of the hints, on the screen with the menu bar.

## Light

Effects are pure functions from geometry, time and seeds to a list of `Primitive`s. `LightRenderer` paints the list with Core Graphics. The outline is painted again only when it changes; blinking and breathing are layer opacity, animated by the system. While the notch is idle there is no display link and no timer.

What the owner chooses for single states is in `EffectSettings` (`fx_states` in the settings), nil means as in `StateSpec`. `Settings.shine(of:content:)` turns it into the motion, the work effect and the colours of the scene, and it is the place where other settings win: the last minute and the beginning of a meeting keep their even light while they have to be calm. States that leave by themselves (`Lifetimes`) have only a flash to choose. `lightColor` and `burstColor` (`"#rrggbb"` in the file) take the place of the colours of the state, whichever effect is chosen; `Settings.burstColors(of:content:)` gives those of a flash. States with only a flash take `burstColor` for their outline too. Settings up to 0.1.2 kept a flash per part (`fx_claude`…) and one light for work (`wk`); they are read once when `fx_states` is missing and stay in the file.

A chosen light is painted ahead by `LightFilm` like that of work, so a recording with crabs costs as much as work with crabs. A state takes the place of the notch at rest by `LightScene.presence`; on its way out it keeps its movement and colour.

The list of primitives, the pixel frames and the calendar numbers are compared in the tests with values exported from the mock-up, see [Tools/golden](../Tools/golden).

## Sounds

After every change `LiveServices.occasions` lists what is on and has a sound: a request of a session, a state with its moment, an error. `SoundRules` in `NotchCore` compares it with what has been there and names at most one action: only news, one event once even if its state goes and comes back, nothing for 5 seconds after the start and after sleep, one action at most once in 5 seconds, the more important of two, and silence during a call. Only a question that is still open is made up for after a pause or another sound, with a timer for that one moment. A browser that still plays 5 minutes after the microphone is in a call only while the meeting of the call goes on. `SoundAction.ofStates` ties the states to their sounds.

`SoundPlayer` counts the samples on its own queue when a sound is first wanted, keeps them as a WAV file in memory and lets the `AVAudioPlayer` go at the end, so nothing runs at rest. The sound of the app is left out of the track of the call by ScreenCaptureKit, and `CallSignals` passes over its process. The microphone would hear the loudspeakers, so `RecorderService` waits for the end of "recording started", about 0.3 seconds with the usual one. A longer one fades away at 0.5, and after 0.8 nothing is waited for. Only the app itself has a real player; the demo, the pictures, the measurements and the tests get `NoSound`.

## Claude Code

`HooksInstaller` edits `~/.claude/settings.json` only on Connect and Disconnect: it copies the file, writes a new one beside it, checks that nobody else has changed the original meanwhile, and renames. Links and access rights stay. Our entries are recognised by `ithildin-hook` in the command.

The helper connects to `hook.sock` in `~/Library/Application Support/Ithildin`. The folder is open to its owner only, and both sides check that the other belongs to the same user. The talk is made of lines:

```
helper → app   {"v":1,"pid":…,"hostBundleID":…,"event":{…}}
app → helper   +              the request is taken (permissions only)
app → helper   <text>         what the helper prints for Claude Code
```

- Every event but a permission is sent and forgotten, within 300 ms at most.
- A request is held only while it can be seen in the notch. Otherwise the connection is closed at once.
- A closed connection means no answer. The helper then prints nothing and exits with 0, and Claude Code asks in the terminal. It never exits with 2, which would block the tool.
- An answer is sent only from a click. When the session moves on or Claude Code quits, the request is dropped without a decision.

Claude Code also keeps `sessions/<pid>.json` beside its settings. Its form is not documented, so `SessionFile` takes what it understands and leaves out the rest. `SessionFolder` reads the files away from the main thread, only those of living processes of the same user, and compares the start of the process with what the file says, because process numbers are used again. `SessionTracker` puts both together: the events are right about what a session does, the file knows its name and when it worked before we came. A session known only from its file (`isSilent`) stands in the list and nowhere else: no state, no light, no card. Its program is looked for among the parents of the process. The files are read at the start, when the notch opens, after the events of a session, and every 10 seconds while the open panel shows a silent session. At rest nothing is read.

**Open** looks for the program among the parents of the process too, so that of copies in different folders the right one comes to the front; under tmux it is found by its bundle identifier. Narsil gets a link, `narsil://tab?pid=<Claude Code>`, addressed to that copy, and finds the tab itself (0.7.0 and later; an older one only comes to the front). `HostTarget` makes the choice.

The list has those that ask first, then errors, work, and the finished ones by the time of their last work. Whoever has done nothing since its start is left out. In the open panel "done" is told by the list alone. During a call and a recording `ContentBuilder.name(of:)` gives the folder instead of the name.

## Calendar and sync

One service reads events through EventKit and sets a single timer for the next moment that matters. `Agenda.beginning` decides whether a meeting that has just begun is told about, brightly or calmly, from the clicks of the owner and the calls that are on. `RecorderService.call` gives the real beginning of a call: a microphone that is switched off does not change it, eight seconds without any sound do. Mirrored events carry a marker at the end of their notes, in the form CalMirror used: `[calmirror:…]`. The marker tells a mirror from a real event, links it to its source, and only events with it are ever changed or deleted.

The mark alone proves nothing: people copy events together with their notes, and change the copies themselves. `mirrors.v1.json` in the folder of the app is a journal of our mirrors: mark, calendar, identifiers, start and a fingerprint of the contents, no titles. A copy is updated or deleted only when it is at the time of its source, has no people, does not repeat, and holds what we have put there, apart from what servers do to it (white space, HTML, a dropped link). Copies of CalMirror have no fingerprint, they are taken over when they agree with their source.

A copy its owner has changed stays as it is, also when the source changes or goes away, and no second one is made. Such copies, and those without a source that nothing proves to be ours, are listed in the settings with title and time and go only with a click. A click removes what was on the page and has not changed since. "Remove all mirrored events" takes only untouched copies and tells how many stay. Without a journal nothing is deleted by itself, and when it cannot be saved nothing is written. Before every write the event is read anew and checked once more (`MirrorCheck`).

Dates of a series that has only been moved count neither as lost nor as changes. A pass waits for a click (`HoldReason`) when it would add and change, or delete, more than 25 events; when more than 5 events ahead have gone from the source and that is more than are left; when copies have vanished before they were read back; and when copies have lost their marks: then the answer leaves them as they are and nothing is made in their place. Such a copy is known by its time together with its identifier or its contents, and does not go back to the work calendar as a block, also when its meeting is gone. Moved to another time it is an event of its owner. Every reason is a question of its own, and the answer is good for the very plan that was on the screen, not for its numbers. The first pass after the takeover does nothing but what was shown.

## Recorder

Core Audio says which processes use a microphone and which play something, without a permission: `CallSignals` listens for changes, `CallWatch` makes calls of them. Not every change is told, so while a call begins and while one is recorded there is also a look every 2 seconds; otherwise nothing is polled. A program that uses the microphone and plays is in a call after 3 seconds, one that only uses the microphone after 10: until then it is a voice message or a dictation. An offer that was declined is not repeated when the call comes back within 5 minutes, but only if the microphone was in use for a minute at a stretch: a voice message says nothing about the next call.

Two seconds after the program has let go of the microphone the owner is asked. While it still plays he may only be muted, and no answer means to go on. When it plays nothing either (`letGo`), no answer means to stop after 30 seconds; a question that is open already begins its time anew. Sound that comes back takes this back at once. With the question switched off the same 30 seconds pass without a word. "Keep recording" settles one end: it is not asked about again, also when the program quits. If the call returns after a recording that has stopped without an answer, it is offered again.

While something is recorded, its program keeps its place as long as it can be seen: a browser that takes the microphone for a moment changes nothing. A program that has quit or has had nothing to do with sound for a minute is gone: when it comes back, that is another call. Whatever goes on after its call is asked about every two hours, a recording without a call every four. The two hours begin when a call falls silent. These questions stop the recording after 30 seconds without an answer, so they never come in the middle of a call: somebody may listen for hours with his microphone off. The call counts as going on while its program plays (`CallWatch.plays`) and something louder than an empty line has come from the Mac in the last 30 minutes (`silentFor`, kept in memory only); then it is looked at again after 15 minutes. Without a notch the question stands in the menu bar.

The microphone and the sound of the Mac are recorded into two files. One of them is enough to go on: a lost microphone is looked for with growing pauses for as long as the recording runs, the sound of the calls is begun anew three times and once more after every change of the screens, and the notch says what is missing. A file that cannot be written, or less than 150 MB of free space, ends the recording, keeps what is there and opens a card; its mark stays until the owner closes it. The button of the system ends the whole recording too. They are written in fragments: a crash costs the last seconds, and the next start gives the recording its end. A long pause is written as silence when the file has time for it, so closing a file may take up to two minutes, in the background; when the app quits it gets two seconds. After the call the chosen speech model writes the transcript, by default `whisper.cpp`, linked into the app (GigaAM has a program of its own, see below), and `llama-server` from llama.cpp, a separate program inside the app that listens on 127.0.0.1 only, writes the summary. The app checks that whoever answers on the port knows the key before it sends anything. The server ends with the app even after a crash, because it waits on a pipe from it. They are apart because both contain their own copy of ggml. `scripts/build-native.sh` builds them into `Vendor/` and puts ONNX Runtime there. Without that folder the package builds too, but without Whisper, GigaAM and summaries; after adding it run `swift package clean`. The models are named with their SHA-256 in `ModelCatalog`: a download is compared before it gets its place, a file that is there already once, until its size or date changes.

Old sound is looked for 20 seconds after the start, a minute after the setting has changed or the work has been taken over, and once a day. It goes only when an earlier look, at least 20 hours before, has found it too old as well (`DueLog`), so that a clock that jumps deletes nothing. Only `me.m4a` and `others.m4a` named by our own manifest in a folder named by a date can go, only with a transcript next to them, and never through a link.

### Speech models

`SpeechEngine` is one way to turn sound into text: `WhisperSpeech`, `AppleSpeech` and `GigaSpeech`. `LocalEngines` picks one by `SpeechChoice`, that is `asr` and `asrlang` in the settings. `Transcriber` asks for the choice once, when the turn of a recording has come, so a change in the middle is for the next one. The engine says in `Speech` which model has written the text and whether it makes up phrases in silence; only then `TranscriptMerger` takes the known ones out. A recording whose model is not here (`isAvailable`) does not fail: it goes back to waiting without counting as an attempt, and is taken up 20 seconds after a model that is here has been chosen. A recording that has its transcript needs no speech model for the summary.

`AppleSpeech` gives each track to `DictationTranscriber`. That knows one language at a time and does not hear which one, so an unknown language is an error and never replaced by another. An app may hold only a few languages: when there is no room, one of the others is let go. The words come with their times, but in dense speech those run up to twice too fast until the next long pause. So `SoundParts` cuts the track at its quietest moments, at least every 8 seconds, two seconds of silence are played at each cut, and the times are counted back; nothing of the track is left out, and no part is shorter than 3 seconds. The system is asked once per recording which sound it takes for the language. `SpokenPieces` takes a pause out of the word it was counted to and makes phrases of the words. With `ITHILDIN_HOME` nothing is downloaded. A download is not waited for once the transcript is cancelled, whether the system listens or not (`Background.whileWanted`). Chinese, Cantonese, Japanese and Thai get no spaces between results, and a phrase may end after any piece there. The language of the calls is always in the settings, whichever model is chosen: another transcript by Apple needs it too.

### GigaAM

`GigaSpeech` starts `ithildin-speech` (`Sources/IthildinSpeech`) for every recording: ONNX Runtime with its models takes about half a gigabyte, and only the end of a process gives all of it back. What needs no ONNX Runtime is in `SpeechCore`, so CI, which has no `Vendor/`, builds and tests it: `SpeechSegmenter` finds speech between pauses, `SpeechCutter` cuts it out of the track, `TransducerDecoder` makes tokens of sound, `Vocabulary` makes text of tokens. The program is only built when `Vendor/onnxruntime.xcframework` is there. It lies in `Contents/MacOS`, its library in `Contents/Frameworks`, and `gigaam_v4.onnx`, a small graph from onnx-asr that turns sound into features, in `Contents/Resources`.

All paths come as arguments (`SpeechArguments`). On its standard output it says one line of JSON at a time (`SpeechReport`): `{"progress":{"percent":12}}` over all tracks, `{"phrase":{"track":0,"start":1.2,"end":3.4,"text":"…"}}`, and last `{"done":{}}`. Only that line together with exit code 0 makes a transcript; everything else is an error with the last line of the standard error as its reason. What the libraries print on the standard output goes to the standard error, so nothing gets between the lines. Its standard input is a pipe from the app: when that closes, however the app ends, it leaves at once. `SpeechHelper` ends a cancelled run with SIGTERM and after a second with SIGKILL, and the app waits up to 3 seconds for that when it quits, for all models together.

Speech must not leave the Mac, and the official build of ONNX Runtime reports to Microsoft how it is used. So the first thing the program does is to begin anew through `/usr/bin/sandbox-exec` with a profile that denies `network*`; that keeps the process, its number and its pipes. It then asks for a way to an address nobody has, which sends nothing, and goes on only when that is not permitted. Otherwise it leaves with 77 and says why, and the transcript fails. ONNX Runtime is not linked but loaded after that (`dlopen`), so no line of it runs while the network is open. Its reports are switched off besides, by `ORT_DISABLE_TELEMETRY`, set before it is loaded, and by the API. `sandbox_init` would be simpler, but it takes only profiles with a name, and macOS 27 ends a program built with its SDK that asks for one; `sandbox-exec -n` ends the same way, `-p` does not. Both are deprecated: should `sandbox-exec` go, GigaAM stops working rather than working with an open network. The app starts it with the quality of service `utility` and with `MallocLargeCache=0`, or the system would keep the memory of every length of speech. The threads of ONNX Runtime do not spin while they wait: that costs twice the processor time and saves none.

The model does not say which language it has heard. `NLLanguageRecognizer` tells it from the text, only Russian or English. It makes up no phrases in silence, so none are taken out.

### Files of the models

`SpeechFiles` brings what a model needs (`SpeechEngine.prepare`), once however many wait for it. For GigaAM that is a set of five files (`ModelCatalog.giga`), each with its size and SHA-256; `ModelFiles.present` knows the set only when all of it is right, and the progress counts the bytes of the whole set. Files that have come stay when a later one fails. The download begins when the model is chosen, goes on without anybody waiting for it, and ends when another model is chosen and no transcript needs it. A recording whose model could not be brought goes back to waiting without counting as an attempt (`SpeechProblem.notDownloaded`). A failure is remembered, so that a row of recordings does not try one after another. The next try comes with the button in the settings, the next recording, the start of the app and the daily look at the recordings; when the files are there, those that wait are taken up. Whisper has only one big file and still brings it with the first transcript.

The model of TinyASR (`ModelCatalog.quickEar`) belongs to none of these sets. It is brought in the background when the hints listen for the first time, and nobody is told when it does not come: they work without it. It comes packed; the sums of the packed and of the unpacked file are both compared. When it arrives, the helper is exchanged at the next pause. The library is linked into `ithildin-speech` when `Vendor/tinyasr.xcframework` is there, and runs only after the network is shut.

While something is transcribed, another transcript included, or downloaded, the recorder holds an activity (`ProcessInfo.beginActivity`), so that App Nap leaves the app alone. The Mac may still fall asleep.

### Another transcript

"Transcribe again" writes `transcript.<model>.md` (`whisper`, `giga`, `apple`) beside `transcript.md`. `transcript.md`, `summary.md`, `transcription.json` and the manifest are not touched, so for the list, the retention and older versions the recording stays done. The file takes its place whole; without any speech, or after a failure, the earlier one of the same model stays.

`transcript-request.json` (`AnotherRequest`: the model, and why it has failed) lies in the folder from the click until the text is there. How far it is is kept in memory only (`AnotherStatus`). After a quit, a crash or a change to standby nothing begins by itself: the window finds the request and offers to try again or to dismiss it. So a recording that brings the app down cannot do so at every start.

`Transcriber` has one worker. Another transcript begins only when no recording waits, and one that has begun is given up for a new recording and begins anew after it. It goes on during a recording like the usual ones. `SoundHold` keeps `RetentionCleaner` away from the sound from the click to the end. `SoundGap` says why there can be none: the sound is deleted, a track named in the manifest is missing, or nothing was recorded. A side that was never heard leaves an empty track and is no gap.

The notch tells about it with the states of the usual ones. `trans` is on while anything is transcribed; `RecorderProviding.transcribedAgain` names the recording when it is another transcript, and is nil while a recording is written down for the first time: that one is shown. The percentage beside the camera is only that of the transcript, a download is told in words in the card. `ready` tells about the first of `RecorderService.news`: a recording that is done stands before other transcripts and takes the place of an earlier one, and the rest waits until the first is opened, put off or has had its time. `newTranscript` says when it is another transcript; when that changes while `ready` stays on, `IslandModel` opens the card again (`onRepeated`). Its button is `openVersion`, which opens the window on that transcript. A failure sounds like any other and stands in the line of the recording in the panel until the owner dismisses it in the window or tries again. That is kept in memory: after another start only the window knows it from the request. Stopping it by hand tells nothing.

The numbers of the chart in the settings are in `SpeechComparison`, those of the pictures in the README in `scripts/speech-chart.py`; a test compares them.

### Loudness

The threads of the sound leave the loudness of each buffer (root of the mean square) in an atomic number, `Loudest`, without a lock and apart from the files. `VoiceBeat` takes it 12 times a second, only while the notch shows a recording, the screen is awake and motion is not reduced. `VoiceMeter` in `PixelCore` is pure: decibels with a floor for the noise of a room, up within 60 ms and down within 300, a voice begins a little above the level where it ends. A microphone much quieter than the call counts as its echo, unless the sound comes out of headphones: `CallSignals` tells that from the output device, Bluetooth and USB count as such, a screen or an unknown one does not. With reduced motion the notch shows one still frame of the usual icon. It gives a `VoicePicture`, one of 19 frames of the microphone and five columns of six heights, so there are only so many pictures to keep. A picture like the last one is not told about: silence draws nothing. The loudness is never logged or stored. In the demo they talk in turns; `--my-voice` and `--their-voice` hold a loudness, for pictures too.

### Reading

`IslandModel.read` opens the one `ReaderWindow`, only after a click. `ReaderModel` asks `RecorderProviding` for facts and texts and knows no files. The recorder reads away from the main thread, only `summary.md`, `transcript.md` and `transcript.<model>.md` in a folder named by a date, and opens neither the folder nor the file through a link. It reads anew when the list of recordings says that there is another file, when the window comes to the front, and never on a clock. The model of the first transcript is read from the list below its title; what is not known there is just the first one. For pictures and the demo there are `--giga downloading|failed`, `--versions <model,model>` and `--another waiting|downloading|transcribing|failed|unfinished|done`, which shows in the notch too.

These are the words of other people. `ReadableText` takes out what cannot be seen or turns the direction of the text. `Markdown` knows only what the app writes itself and leaves everything else, links and HTML too, as plain text. The text view detects no links and puts only plain text on the pasteboard. Up to 8 MB are shown; the copy button reads the whole file again and copies the Markdown, not what is on the screen. Sound opens in QuickTime Player and not in the usual program, which is often Music and would add it to its library.

## Hints

`HintService` ties the parts together, `HintMachine` decides what listens and when, both on the main thread.

1. **Sound.** `SoundTap` hands on a copy of each buffer after `TrackWriter` has it, so nothing that goes wrong here reaches a recording. In a call without a recording `CallListener` takes the sound of the others; the microphone (`AskMicrophone`) is open only for a question of the owner. `LiveFeed` turns the sound into 16 kHz on a queue of its own and drops what is too late. The thread of the sound never waits.
2. **Speech.** `ithildin-speech --live` reads frames from its standard input (`LiveFrame`: kind, stream, count, time, samples) and says `ready`, `speech`, `quiet`, `phrase` and `lag`, one line of JSON each. A phrase ends after 0.3 seconds of silence, after 0.15 once it is two and a half seconds long, and is cut at five: a question in fast speech is known only when its phrase is over. Shorter pieces cut words and lose question marks. The report also says when the last question mark was heard. It has the same sandbox without a network. The end of its input is the end of it. When TinyASR is there (`--quick <file>`), it listens to the others at the same time, in a thread of its own: it writes words down while they are being said and hears a question sooner, but gets every fifth word wrong. So it only gives signals, and every text is GigaAM's. `QuestionWatch` tells a question from a mark that goes again: something follows it, the speaker sounds as if he had finished, or nothing new comes for 0.4 seconds and there is a pause of a tenth of a second. When a mark has come up and the speaker pauses, GigaAM writes down what there is of the phrase (a draft, at most one in a second). Without the pause it would mostly be the beginning of a question, because marks come up before the last word is over. Once the mark counts, `LiveTrack.cut` ends the phrase there and the draft is told as an ordinary `phrase`, or the piece is read anew when more was said after the draft. Without a word after the mark it cuts only in a pause that goes on right now: a shorter one before it may be in the middle of the question. A mark whose phrase has been told already goes to the app as `asked`, with its time; `UtteranceJoiner.asked` and `GateQueue.asked` find the phrase that ended there, unless somebody has been asked about it by then. `asked` at the very end of a phrase says that it was a question by its sound, even if the text has no mark. Sound that has waited for more than a second is left out for TinyASR, and a gap begins a new session. A helper with TinyASR that breaks goes on without it until the hints stop listening. `mark` says when a draft is taken back, and is written into the journal of the replay. When the helper breaks it is started again after 2 seconds, then after 30, then every 5 minutes; from the second failure on the panel says so until it works.
3. **Question or not.** `UtteranceJoiner` puts phrases together and ends an utterance at a question mark, also in the middle of a phrase, without waiting for more. `QuestionCue` drops what cannot be a question, and a small model decides about the rest with the last lines of both sides: any question of substance counts, whoever asks it and whoever is asked. During a recording those of the owner count too. Without headphones the microphone hears the others, so `GateQueue` holds his for 1.5 seconds, or up to 10 while the others have said something that has no words yet, and drops what is an echo.
   A question of the others that has ended as one goes to `ClaudeBinary.Role.direct` instead, if one of its three processes is free: one message decides and answers. `DirectParser` reads the first line: nothing, unfinished, `F:` to be looked for in the notes, or `Q:` with the card behind it, which comes up with the first words of the answer. Without notes a question about work is never answered from there. Any other first line, or none within 3 seconds, sends the question the usual way, and what comes later is dropped: every question goes exactly one of the two ways, at most 30 in a minute this one.
   With TinyASR it is asked still sooner. The helper tells the draft of a phrase (`draft`), and `HintService.foresee` asks with what the phrase would be. What comes back is kept in `DirectTurn` and touches neither the cards nor the memory of the gate. When the question is over and still the same words (`GateRequest.isAnswered`), it is shown, all at once; when the mark goes again or the words are others, it is dropped and the question is asked anew. Two may be for nothing in one utterance, then the end is waited for. The process keeps a dropped one in its context, so the prompt says that only `<previous>` has been answered.
4. **Notes.** `HintIndexer` keeps an index in memory only (BM25 over stems, newer notes first). `HintExclusions` says what is never read.
5. **Answer.** A second model writes the card from the question and the pieces found. The program itself adds the source and the date, by the numbers of the pieces. If there is no answer, `DeepSearch` lets the model name other words to look for, up to twice; it gets pieces of the index and never opens a file.

`ClaudePool` keeps Claude Code running while hints are on (`claude -p` with `stream-json` both ways) and renews it before its context grows. It is started with `--restricted`, no tools, no connections, no hooks, no kept session and none of the `ANTHROPIC*` variables; if it reports a tool all the same, it is ended. These processes are left out of the list of sessions.

`ChildProcess` starts them all. A child gets a process group and a lifeline, a pipe that closes however the app ends; then a small shell beside it ends the group.

`--hints-replay <others.m4a>` plays a file as if it were a call, in real time, and writes down when each step happened. It works only with `ITHILDIN_HOME`.

## Country

`CountryService` asks `api.ipify.org` for the address every second and after a change of the network. `ip-api.com` is asked for the country of that very address, only when it is a new one: a VPN may lead to the two services by different ways. `CountryPlan` in `CountryCore` decides without network or timers what to ask next. It remembers the countries of 16 addresses, asks `ip-api.com` at most 20 times in 60 seconds and not twice within half a second, questions given up at a change of the network included, and not at all until `X-Ttl` has passed when `X-Rl` is 0 or the answer is 429. The address is checked all the same; when it is a new one, the old country is not shown any more.

When ipify does not answer, `ip-api.com` is asked for both, at most every 3 seconds. Another country is believed only the third time in a row, because that way may be another one. Three checks without any answer mean that there is no network, or at once when the system says so. News is a new country, not a new address. Without a network the last country is kept.

A connection is used for at most 10 seconds and never after a change of the network or a failure: an old one may still go the old way and tell the old address. A handshake every second would cost hundreds of megabytes a day. While the screen is asleep or the part is off, nobody is asked.

`CountryItem` puts the flag into the menu bar, only in the app itself: not in the demo, the pictures, the measurements or with `ITHILDIN_HOME`. `CountrySign` chooses what stands there: a flag, two letters when there is no picture of it, or a grey flag. A lost country keeps its flag for 2.5 seconds; when another one comes after that, it is the grey flag that flies apart. `MenuFlag` is the flag of the notch, 16 by 12 pixels of one point, with black lightened for a dark menu bar. The system plays its eight frames as a layer: changing the image of the button with a timer would cost about 4% of a core. For another country `FlagBurst` in `PixelCore` counts the squares of the effect, `BurstFilm` paints them ahead away from the main thread, and `BurstWindow` shows them over the menu bar for 1.6 seconds. The first and the last pictures are the flag at rest to the pixel and in the same step of its wave, so the two can take over from each other unseen.

## Taking over from older apps

While CalMirror or Meeting Reporter still does the work of a part, that part is on standby: sync allows only a dry run, the recorder neither listens for calls nor touches recordings; only a recording that already runs goes on. "Take over" ends that and works only after the other program has quit. For the recorder it reads the settings of Meeting Reporter at that moment, shows for how long sound will be kept and how many recordings are older, and wants a second press.

## Start

`main.swift` reads the arguments and, when the real services are to run, claims `instance.lock` in the home folder (`SingleInstance`) before anything else is made. The lock is an `flock`, so the system frees it however the process ends. A second copy adds a byte to the file. The first one watches the file, empties it as its answer and shows its settings, and the second exits with 0. One that is quitting does not answer, so for up to 2 seconds the second tries to get the lock and starts in its place; after that it exits with 1. `--demo`, `--snapshot`, `--bench` and `--no-services` take no lock, `--bench-live` does, and a folder of its own in `ITHILDIN_HOME` has a lock of its own.

At the very first start (`first.start` in `ServiceMemory`) the settings open on General. At the first start from `/Applications` or `~/Applications` (`first.login`) `LoginService` registers the app with `SMAppService`; when that fails, the next start tries again, unless the owner has switched it off meanwhile. After that only a click changes it: the switch shows the state of the system, which is read again whenever the window comes to the front. With `ITHILDIN_HOME` there is no `LoginService` at all.

General shows the permissions as the system has them. Looking never asks, only the buttons do. `SystemSoundPermissions` is the only place that reads those of the microphone and of the sound of calls.

## Settings and files

Settings are one JSON value under `settings.v1` in the defaults of the app. Reading never fails: a broken value becomes the default one, and unknown keys are kept for the version that wrote them. The place of the window with the texts is under `reader.frame`, only in the defaults. `ITHILDIN_HOME=<folder>` moves settings, lock, socket, helper, the journal of the sync, models, recordings and the Claude Code settings into that folder, so a debug run stays away from the real ones. There the calendars come from `calendars.json` and the country from `country.json`, the sync makes dry runs only, no model is downloaded and nothing starts at login. The microphone is the real one.

## Checking the look

- `--demo` runs the app with an invented day, `--state`, `--mix`, `--mode` and others choose the moment. An unknown option prints the full list.
- `--snapshot <file.png>` paints the same into a file with the code that paints the screen, without any permission.
- `scripts/snapshots.sh` makes the whole set: 18 states, 22 combinations, 8 calendars, 9 pages of settings, three states on the page of effects, three chosen lights of a recording and 5 pictures of the window with the texts in both languages, 260 pictures in `dist/snapshots`, about 260 MB. `SCALE=1` makes it smaller. `--readme` renews `docs/screenshots`.
- `--bench`, `--bench-work` and `--bench-hover` measure processor time and late frames on the real screen; use a release build.

## Release

Pushing a tag `v1.2.3` starts `.github/workflows/release.yml`: engines, tests, `scripts/package.sh 1.2.3`, then a `.dmg` and a `.zip` in a GitHub release. `SIGN_IDENTITY` picks a certificate for `package.sh`; without it the signature is ad hoc and macOS forgets the permissions with every build.
