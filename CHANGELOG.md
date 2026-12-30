# Changelog

All notable changes are documented here. Format: [Keep a Changelog](https://keepachangelog.com/), versioning: [SemVer](https://semver.org/).

## [Unreleased]

### Added

- **Live hints.** Switched on in the panel, Ithildin listens during a call, notices every question of substance, whoever asks it, and shows a short answer on a card at the right edge of the screen, usually a few seconds after the question, with its source and date. During a recording your own questions are answered too. Outside a call the microphone listens by itself until you turn it off: just ask, or type. It lets go of the microphone while another program uses it, and opens that of Bluetooth headphones only if you press the button. Hints always begin with **Work meeting**, which answers from your notes, and from general knowledge only what has nothing to do with your work. In a work meeting a card also comes up without a question, when your notes know something about the subject or a choice is being weighed; for that the last two minutes of both sides go to Claude as text, and your microphone is followed in a call without a recording too, until you press **Don’t listen to me**. Summaries of old recordings are searched along with the notes. When somebody explains his question right after asking it, the same card answers the whole of it, and an answer that is there already is replaced once. A card that knows only a part says what is missing, and “There is no answer in the notes” comes up only when the search is over and has found nothing close either. The answers are written by the Claude Code on your Mac, without an API key; it gets the recognized text and the matching pieces of your notes, never the sound. The microphone of the notch turns yellow while hints are on. Ithildin asks macOS to leave the cards out when the screen is captured, which neither macOS nor other programs guarantee.
- **Settings > Hints**: the folders to look in, how long the answer is and how long the card stays, the glow and the colour. The light of the notch for hints is chosen in Settings > Effects.
- **Keyboard shortcuts** for the actions of the notch, in every program: hints, recording, the panel, the calendar, sync, Claude Code, and every part on and off. Settings > Keyboard Shortcuts lists and changes them and says when one is taken. They are also shown in the menus and beside a button of the panel or of a card when the pointer rests on it. Requests of Claude are answered only when their buttons have been on the screen for a second.
- The questions and answers of a recorded meeting are kept in `hints.md` in its folder.

## [0.2.7]

### Added

- While a recording is being transcribed, pixels fly in and build the next block of the progress bar, on the card and in the open notch. With reduced motion the bar stands still as before.

### Changed

- The notch tells about **Transcribe again** as it does about a new recording: the percentage while the other model works, and a card when the transcript is ready, whose **Open** leads to that very transcript. When it fails, the recording says so in the panel and keeps its texts. If a recording and another transcript are ready at the same time, one card comes after the other.

## [0.2.6]

### Added

- **Settings > Meeting Recorder > Speech model**: Whisper, as before, or the dictation of macOS (Apple) writes the transcripts. Apple needs to be told the language of the calls, macOS downloads it when it is missing. Below is a chart of how the models did on the same Russian recordings.

- **GigaAM v4**, a model for Russian that hears English too, as the third choice. Its 254 MB are downloaded from huggingface.co as soon as it is chosen, not after the first meeting; the button shows how far that is, and without a connection there is "Try again" and recordings wait until the model is there. It runs in a program of its own inside the app, `ithildin-speech`, on ONNX Runtime, which makes the app about 48 MB larger. That program works only in a sandbox without a network, and the usage reports ONNX Runtime sends to Microsoft by default are switched off.

- **Transcribe again** in the window with the texts of a recording: another model writes one more transcript beside the first, and the window switches between them. The first transcript and its summary are never replaced. It needs all of the sound, and new meetings go first.

### Fixed

- "The sound has been deleted" stands in the window with the texts once, not twice.

- The first phrase after a long pause in a transcript has the time when it was said, not one from the middle of the pause.

## [0.2.5]

### Changed

- **Open** leads to the very tab of the session in Narsil 0.7.0 and later. When copies of a terminal run from different folders, the one with the session comes to the front, not just any.

### Fixed

- A call or a recording that begins up to 3 minutes before a meeting takes its name from that meeting, not from the program of the call.

## [0.2.4]

### Added

- The flag of the current country waves in the menu bar while Ithildin runs. When the country changes, the old flag flies apart in pixels and the new one gathers from them; after a lost connection the grey flag does. Its menu shows the country, the address and Settings. **Settings > Country > Flag in the menu bar** switches it off.

## [0.2.3]

### Added

- A window of its own for **About Ithildin**: the mascot, the version, who has made the app, and links to the source code and to the page for reporting bugs.

## [0.2.2]

### Changed

- A new country is noticed within a second or two instead of up to 30: the IP address is checked every second, and not while the screen is asleep. For that `api.ipify.org` is asked over HTTPS. `ip-api.com` is told the address over plain HTTP only when it has changed, or is asked when ipify does not answer. With **Show country** off no requests are made.
- One failed check no longer shows "no connection": it takes three in a row, or the system saying that there is no network.
- The code of the country on the right of the notch is written in pixel letters, like its flag.

## [0.2.1]

### Fixed

- A session of Claude Code that has finished keeps a green tick in the panel until it is opened or given a new task.

## [0.2.0]

The first public release.

### Removed

- `call-signals.log`, the notes on when the programs of calls take and let go of the sound. One left by an earlier version can be deleted.

## [0.1.6]

### Added

- **Settings > Effects**: a color of its own for the light and for the flash of everything the notch lights up for, one of twelve or any other by its HEX number. Icons and buttons keep theirs.

### Changed

- The day in the panel is drawn as **Timeline** unless another look is chosen in the settings.

## [0.1.5]

### Changed

- In the panel a lone button of the main card, such as **Stop recording**, stands on the right, and the percentage of a transcription stands after its progress bar.

## [0.1.4]

### Changed

- While a recording runs, the capsule of the microphone fills up as loud as you speak, and the columns on the right run with the voices of the others. In silence both stand still, and with **Reduce motion** always. The loudness is taken from the sound that is being recorded and is not kept.

## [0.1.3]

### Added

- Short sounds for ten actions: Claude asks or is done, an error, a meeting comes closer, a call can be recorded, a recording begins, a summary is ready, the country has changed. On by default, switched off all at once or one by one.
- **Settings > Sounds**: 24 sounds in eight sets (Wood by default), a sound and a set of its own for every action, the volume, and a preview that shows the shape of what is heard. During a call and a recording there are no sounds, except for the offer to record and the beginning of the recording, which is over before the microphone is on.
- **Settings > Effects** lists everything the notch lights up for. Each has a flash of its own, or none, and what lasts also has a light of its own: a spark, crabs or seven other movements instead of the breathing of a recording, or blinking. What was chosen for a part goes over to all it lights up for.
- The light of a state comes and goes softly, also under the pointer.
- The light of the last minute goes on for three minutes after a meeting has begun. It goes out as soon as you join: with **Join** or the link, with a call or a recording, or with **Already in**. While another call goes on, the beginning is told without the repeating effect.
- A **Join** button beside a meeting with a link to a call.
- Links in the panel light up under the pointer.
- Earlier meetings in the panel, five at a time.
- While the summary or the settings are open, Ithildin is in the Dock and among the programs of ⌘Tab.
- A double click on the top of a window fills the screen, another one brings the old size back.

### Fixed

- A recording that ended while the folder was being read could be missing from the list for a while.
- The calendar turns sideways over its whole height.

### Changed

- The last minute and the beginning of a meeting are seen over full-screen programs too.
- Joining early ends the light of the last minute.
- Of two meetings that begin together the notch shows the one with a link.
- Buttons of the windows light up clearly under the pointer.
- The answer to the pointer comes and goes softly: the light spreads from the middle of the notch and flows back.
- The rainbow goes on along the edge of the screen.
- Silk, three threads winding round each other, instead of the crabs on hover.

## [0.1.2]

### Added

- A window for the summary and the transcript of a recording, in the style of the settings: search, a button that copies the whole text as Markdown (⇧⌘C), both sides of the call in QuickTime Player, and the folder.
- The names of Claude Code sessions, as Claude Code or you have given them. During a call and a recording the name of the folder is shown instead.
- Sessions that were open before Ithildin started are listed too.
- Five more answers to the pointer: needles, two lights that meet, running dashes, a rainbow and crabs.

### Fixed

- The link of a meeting is found for Yandex Telemost and for any service whose address is in the place of the event.
- The link of a meeting is there also when something else comes first in the panel.

### Changed

- The list of sessions shows what needs you first, then the others with the time they were last at work, each with an **Open** button. Sessions that have done nothing yet are left out.
- **Open** of a session is grey everywhere, and a finished session is not told about twice in the open panel.
- **Summary**, **Transcript** and **Open** lead to the new window instead of the Finder.
- In the last minute before a meeting the outline shines evenly instead of blinking, only the effect repeats.
- Calendar sync is off until you switch it on. Whoever has it on keeps it.
- The panel opens with a click unless you choose hovering. Whoever has chosen already keeps the choice.
- The shade under the light is off unless you switch it on.

## [0.1.1]

### Added

- The last three recordings in the panel, with their summary and transcript.
- **Start recording** in the panel, for a meeting that has not been noticed as a call.

### Changed

- Summaries and transcripts are shown in the Finder instead of being opened in another program.
- The light of the last minute before a meeting goes on after a click on the notch.
- The page of effects says when the light of each tab is seen.
- A call is offered for recording after 3 seconds when its program uses the microphone and plays sound, after 10 with the microphone alone. It was 20.
- The question at the end of a call comes after 2 seconds instead of 10. When the program plays nothing either, the recording stops after 30 seconds without an answer, also in a browser that stays open.
- A declined voice message does not keep the next call from being offered.

### Temporary

- `call-signals.log` in the folder of the app notes when the programs of calls take and let go of the sound, up to 256 KB. It holds no titles and no other programs.

## [0.1.0]

The first version. Only for a Mac with a notch.

### Added

- The notch: icons and values of up to five parts, a card for what needs an answer, and a panel with the day, the sessions of Claude Code and the country.
- Light: 18 effects for events, 9 for work in progress, 7 answers to the pointer.
- Claude Code: the state of every session and answers to permission requests, through hooks that are added and removed by a button.
- Calendar in eight views, with the time left to the next meeting and its link.
- Meeting recorder: notices calls, writes a transcript and a summary on the Mac, asks before a forgotten recording runs on for hours, deletes old sound after 30 days or another time.
- Sync of a personal and a work calendar with a dry run.
- The country of the IP address and a signal when it changes.
- Settings in English and Russian. They open by themselves at the first start and show which permissions are given.
- Start at login, switched on at the first start from Applications. The switch shows what the system says.
- Only one Ithildin runs at a time: opening another copy shows the settings of the first.
- Taking over from Meeting Reporter and CalMirror: their settings, recordings, models and mirrored events are used as they are.
- `--demo`, `--snapshot` and `scripts/snapshots.sh` for looking at everything on invented data.
