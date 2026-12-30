import IthildinKit

/// Every fixed text of the app. The ones with numbers and names inside are in `Formatters`.
public enum Phrase: String, CaseIterable, Sendable {
    case settings, idle, working, needsPermission, done, error, meetingSoon, recordTheMeeting, recording
    case meetingNotRecorded, anotherOneStarted, stopRecordingQuestion, transcript, summaryReady, calendarSync
    case calendarsInSync, countryChanged, claudeIsWorking, claudeNeedsPermission, allow, always, deny, claudeIsDone
    case alwaysInSession, alwaysInProject, alwaysForProject, alwaysEverywhere
    case claudeStopped, offerTitle, record, notNow, stopRecording, callTitle, stopTitle, stop, keepRecording
    case transcribing, open, later, syncingCalendars, today, tomorrow, calendarList, calendarRoad, calendarBoard
    case calendarTape, notch, effects, calendar, meetingRecorder, country, general, hoverGrow, hoverGlow, allEvents
    case recordingPart, allowed, generalNote, language, launchAtLogin, permissions, calendars
    case calendarAccessNote, microphoneAndCallAudio, recorderAccessNote, reset, restoreDefaultSettings, resetButton
    case notchNote, hover, click, openOn, openOnHoverNote, openOnClickNote, hoverHint, outline, thickness, glow
    case actual, larger, size, fullScreen, hideInFullScreen, fullScreenNote, allEffectNote
    case sameAsAll, reachContour, reachNearby, reachEdge, reach, differentEveryTime, randomEffectNote, shade
    case shadeNote, speed, calendarNote, showMeetingsInTheNotch, workCalendar, personalCalendar, remindBefore
    case recorderNote, offerToRecord, offerNote, askWhenCallEnds, askStopNote, writeSummary, keepAudio
    case keepAudioNote, recordingsFolder, choose, recentMeetings, callWithoutAnEvent, summary, transcribe
    case startRecording, syncNote, keepCalendarsInSync, pause, notSelected, rules, personalToWork
    case personalToWorkNote, workToPersonal, workToPersonalNote, skipAllDay, skipFree, blockTitle, blockTitleNote
    case busy, neverMirrorWords, separatedByCommas, doctorGift, syncNow, dryRun, confirmRemove, removeMirrored
    case mirroredEventsRemoved, countryNote, showCountry, showCountryNote, flagInMenuBar, flagInMenuBarNote, tellMeWhenItChanges
    case lightInTheColorsOfTheFlag, allFlags, searchCountries, noSuchCountry, claudeNote, showClaudeCode
    case openWhenAsked, askOpenNote, stayQuiet, quietNote, lightUpWhenDone, tryIt, tryAskWhileRecording, tryDone
    case burstRays, burstLine, burstPx, burstLed, burstWave, burstPulse, burstDrops, burstEq, burstSnake, burstBolt
    case burstEcho, burstCrabs, burstAurora, burstSalute, burstMorse, burstCheck, burstComet, burstTide, workSpark
    case workBreath, workDash, workWave, workDots, workFill, workMeter, workCrabs, workStill, meetingInAMinute, meetingHasBegun
    case hoverMagnet, hoverMeet, hoverDashes, hoverRainbow, hoverSilk
    case hoverSpring, hoverFollow, hoverRipple, hoverGlint, hoverStars, calendarRadio, calendarSound, calendarCity
    case calendarSpace, keepLastMinute, lastMinuteNote, now, inProgress, ended, endedShort, planned, free
    case nothingPlanned, noMoreMeetings, overlaps, openSummary, dismiss, joinMeeting, alreadyHere, syncPaused, syncRunning
    case syncDone, tapeHint, wholeDay, claudeHasQuestion, claudeNotConnected, noCalendarAccess
    case allowAccess, chooseCalendars, syncStandby, syncBlocked, syncFailed, syncNoAccess, noConnection
    case checkingCountry, openNotch, closeNotch, quit
    case claudeCode, connection, hooksInstalled, hooksPartial, hooksMissing, hooksNote
    case hooksInstalledNote, hooksPartialNote, connect, disconnect, demoNothingWritten
    case backupAt, notAllowed, notYet, partNotReady, loginNotReady
    case loginNeedsApproval, loginWrongFolder, loginFailed, systemSettings, notAsked, microphoneOnly, noNotch
    case takeOver, takeOverReady, takeOverConfirm, recentEmpty, moviesFolder
    case noSoundRecorded, noSpeechFound, writtenByModel, me, others, recorderNeedsAccess, cannotRecord, cannotTranscribe
    case switchRecorderOn, oldSettingsUnreadable
    case recordingStopped, recordAgain, recordingCutOff, diskIsFull, diskIsFullStopped, microphoneIsLost, callIsLost
    case callIsOverTitle, stillRecordingTitle, stopsWithoutAnswer
    case nothingIsHeard, transcriptReady, writeSummaryAgain
    case yesterday, todaySmall, transcribingNow, closeWindow, minimize
    case zoomWindow, notchAtRest, edit, window, undo
    case redo, cut, copy, paste, selectAll, untitled
    case hooksUnreadable, hooksChanged, resetNote, calendarUnavailable
    case largePassNote, allowOnce, syncIsOff, syncIsOffNote, turnOn, turnOnConfirm, chooseBothCalendars
    case sourcesGoneNote, copiesGoneNote, leftAloneNote, removeLeft, removalStopped
    case marksLostNote, leaveThem, notShownNote, journalNotSaved, nothingRemoved, nothingToRemove, changedByYou, noOriginal
    case removeInCalendar, removeOne
    case summarizingNow, waitsForItsTurn, failedSmall, showFewer
    // The window with the texts of a recording.
    case copyAll, find, findNext, findPrevious, copySummary, copyTranscript, copied, copyFailed, myVoice, openRecordingFolder, soundDeleted, noSound
    case openingText, textUnreadable, noSummaryYet, noTranscriptYet, noSummaryThere, noTranscriptThere, transcriptionFailed
    case recordingIsGone, onlyTheBeginning
    case firstTranscript, transcribeAgain, alreadyUsed, summaryOfTheFirst, againSoundDeleted, againSoundPartial, againNoSound
    case againNotNow, modelNotHere, tryAgain, transcripts
    case transcribingAgain, newTranscriptReady, newTranscriptFailed, downloadingNeeded
    // What turns speech into text.
    case speechHeading, byDefault, forRussian, partOfMacOS, notInThisBuild, notDownloaded, speechLanguage, speechLanguageNote
    case systemLanguage, shorterIsBetter, disagreesWithMajority, timeForFiftyMinutes, gradeBest, gradeFair, gradePoor
    case onlyForComparison, measuredOnRussian, howWeCompared, gigaNotReady, gigaNotDownloaded
    // The page of the effects.
    case effectsNote, whenItComes, whileItLasts, asDesigned, noFlash, lightBlink, forAllEffects, effectChanged
    case repeatsUntilAnswered, repeatsUntilJoined, calmLightNote, offInClaudeCode, offInCalendar
    case effectDone, effectAlso, effectRecording, effectCall, effectTranscribing, effectSync, effectSyncing
    case effectColor, colorByHex, wrongHex, darkColor, colorRed, colorCoral, colorOrange, colorYellow, colorLime, colorGreen
    case colorTeal, colorIce, colorBlue, colorViolet, colorPink, colorWhite
    // The page of the sounds.
    case sounds, soundsNote, soundsOn, soundVolume, playAllSounds, shuffleSounds, restoreSounds, allSounds
    case allSoundsNote, justListening, listen, whichSound, whichTheme, sameAsTheme, soundLimits, soundLimitsNote
    case soundAskNote, soundDoneNote, soundErrorNote, soundSoonNote, soundLast, soundLastNote, soundBegun
    case soundBegunNote, soundOffer, soundOfferNote, soundRecording, soundRecordingNote, soundReadyNote
    case soundCountryNote, themeGlass, themeGlassNote, themeWood, themeWoodNote, themePixel, themePixelNote, themeBox
    case themeBoxNote, themeString, themeStringNote, themeBubble, themeBubbleNote, themeBowl, themeBowlNote, themeAir
    case themeAirNote, tuneAsk, tuneRise, tuneLow, tuneBell, tuneEcho, tuneChord, tuneKnock, tuneDrop, tuneSpark
    case tuneTurn, tuneFall, tuneCuckoo, tuneDoor, tuneRun, tuneSky, tuneBreath, tuneAnswer, tuneStep, tuneThird
    case tuneDawn, tuneDusk, tuneWink, tuneClock, tuneFinale
    // The menu of the app.
    case about, hideApp, hideOthers, showAll, allToFront
    // The window about the app.
    case version, developmentBuild, aboutSummary, madeBy, sourceCode, reportBug, freeAndOpen, thirdParty
    // The hints: the panel, the cards, their page.
    case hints, hearingYou, hintsOff, hintsReady, hintsPaused, hintsHearOthers, hintsHearCall, hintsHearYou, interview
    case hintsChecking, hintsNeedHeadphones, hintsResting, hintsHearBoth, hearMe, doNotHearMe
    case listenToMe, doNotListen
    case workMeeting, askByVoice, finishQuestion, question, typeQuestion, pinCard, unpinCard, closeCard, startingClaude
    case thinking, searchingDeeper, noAnswerFound, foldersChecked, closestFound, claudeAtLimit, recordingGoesOn, questionKept
    case noClaudeCode, oldClaudeCode, claudeNeedsLogin, claudeIsSilent, noSpeechModel, noMicrophoneAccess
    case hintsSpeechBroken, hintsCallLost, hintsCallEnded
    case noCallAudioAccess, allowMicrophone, allowCallAudio, openSettings, hintsNote, showHints, whereClaudeLooks
    case mainFolder, mainFolderNote, remove, allProjects, allProjectsNote, otherFolder, otherFolderNote, add
    case lookDeeper, lookDeeperNote, hintsPrivacy, hintsInRussian, hintCard, answerLength, answerShort, answerNormal
    case answerDetailed, cardLife, cardLifeNote, timerGlow, glowNone, glowWeak, glowNormal, glowBright, colorAndLight
    case hintColorNote, lightOfTheNotch, openEffects, hotKey, hotKeyNote, hotKeyNone, hotKeyPress, hotKeyTooCommon, hotKeyTaken
    case hintLightNote
    // The shortcuts.
    case shortcuts, shortcutsNote, openShortcuts, usualShortcuts, hotKeyUsed, hotKeyOfSystem, partsOnAndOff, turnHintsOn, turnHintsOff
    case keyPart, keyPartNote, keyHints, keyHintsNote, keyMicrophone, keyAsk, keyAskNote, keyMode
    case keyModeNote, keyClear, keyClearNote, keyPin, keyPinNote, keyRecord, keyRecordNote, keyKeep
    case keyKeepNote, keyDecline, keyDeclineNote, keySummary, keySummaryNote, keyTranscript
    case keyTranscriptNote, keyTranscribe, keyTranscribeNote, keyLater, keyLaterNote, keyCutOff
    case keyCutOffNote, keyPanel, keyPanelNote, keySettingsNote, keySounds, keySoundsNote, keyQuit
    case keyQuitNote, keyJoin, keyJoinNote, keyHere, keyHereNote, keyDayBack, keyDayForward, keyDayNote, keyTodayNote
    case keySyncNote, keySession, keySessionNote, keyAllow, keyDeny, keyAnswerNote

    public func callAsFunction(_ lang: Lang) -> String {
        guard let pair = Self.table[rawValue] else { return rawValue }
        return lang == .en ? pair.en : pair.ru
    }

    /// Read once: a dictionary literal of this size is slow to compile.
    static let table: [String: (en: String, ru: String)] = {
        var table: [String: (en: String, ru: String)] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 3 { table[parts[0]] = (parts[1], parts[2]) }
        }
        return table
    }()

    static let text = """
    settings|Settings|Настройки
    idle|Idle|Покой
    working|Working|Работает
    needsPermission|Needs permission|Просит разрешение
    done|Done|Готово
    error|Error|Ошибка
    meetingSoon|Meeting soon|Скоро встреча
    recordTheMeeting|Record the meeting?|Записать встречу?
    recording|Recording|Встреча и запись
    meetingNotRecorded|Meeting, not recorded|Встреча без записи
    anotherOneStarted|Another one started|Началась ещё одна
    stopRecordingQuestion|Stop recording?|Остановить запись?
    transcript|Transcript|Расшифровка
    summaryReady|Summary ready|Конспект готов
    calendarSync|Calendar Sync|Синхронизация календарей
    calendarsInSync|Calendars in sync|Календари совпали
    countryChanged|Country changed|Сменилась страна
    claudeIsWorking|Claude is working|Claude работает
    claudeNeedsPermission|Claude needs permission|Claude просит разрешение
    allow|Allow|Разрешить
    always|Always|Всегда
    deny|Deny|Нет
    alwaysInSession|“Always” in this session:|«Всегда» в этой сессии:
    alwaysInProject|“Always” in this project:|«Всегда» в этом проекте:
    alwaysForProject|“Always” in this project, for everybody in it:|«Всегда» в этом проекте, для всех его участников:
    alwaysEverywhere|“Always” everywhere, in all projects:|«Всегда» везде, во всех проектах:
    claudeIsDone|Claude is done|Claude закончил
    claudeStopped|Claude stopped|Claude остановился
    offerTitle|Meeting started. Record it?|Встреча началась. Записать?
    record|Record|Записать
    notNow|Not now|Не сейчас
    stopRecording|Stop recording|Остановить запись
    callTitle|In a meeting, not recording|Идёт встреча, запись выключена
    stopTitle|Meeting ended. Stop recording?|Встреча закончилась. Остановить запись?
    stop|Stop|Остановить
    keepRecording|Keep recording|Продолжить
    transcribing|Transcribing|Расшифровываю запись
    open|Open|Открыть
    later|Later|Позже
    syncingCalendars|Syncing calendars|Сверяю календари
    today|Today|Сегодня
    tomorrow|Tomorrow|Завтра
    calendarList|Agenda|Друг за другом
    calendarRoad|Road|Дорога
    calendarBoard|Board|Табло
    calendarTape|Timeline|Лента
    notch|Notch|Вырез
    effects|Effects|Эффекты
    calendar|Calendar|Календарь
    meetingRecorder|Meeting Recorder|Запись встреч
    country|Country|Страна
    general|General|Общее
    hoverGrow|Grows|Подрастает
    hoverGlow|Lights up|Загорается
    allEvents|All events|Все события
    recordingPart|Recording|Запись
    allowed|Allowed|Разрешено
    generalNote|Meeting recording, calendar sync and country are parts of this app. Nothing else to install.|Запись встреч, синхронизация и страна это части одной программы, отдельно их ставить не нужно.
    language|Language|Язык
    launchAtLogin|Launch at login|Запускать при входе
    permissions|Permissions|Доступы
    calendars|Calendars|Календари
    calendarAccessNote|For the calendar and sync|Для календаря и синхронизации
    microphoneAndCallAudio|Microphone and call audio|Микрофон и звук звонка
    recorderAccessNote|For recording meetings|Для записи встреч
    reset|Reset|Сброс
    restoreDefaultSettings|Restore default settings|Вернуть настройки по умолчанию
    resetButton|Reset|Сбросить
    resetNote|Only the look and the behaviour. Recordings, calendars with their rules and the start at login stay as they are.|Только вид и поведение. Записи, календари с их правилами и автозапуск останутся как есть.
    calendarUnavailable|Unavailable|Недоступен
    notchNote|Move the pointer over the notch to try it.|Наведи мышь на вырез, чтобы попробовать.
    hover|Hover|Наведение
    click|Click|Нажатие
    openOn|Open on|Как открывать
    openOnHoverNote|The panel opens when the pointer is over the notch|Панель раскрывается сама, когда мышь на вырезе
    openOnClickNote|Hovering only shows a hint, a click opens the panel|При наведении только отклик, панель открывается нажатием
    hoverHint|Hover hint|Отклик на наведение
    outline|Outline|Контур
    thickness|Thickness|Толщина
    glow|Glow|Свечение
    actual|Actual|Как на Mac
    larger|Larger|Крупнее
    size|Size|Размер
    fullScreen|Full screen|Полный экран
    hideInFullScreen|Hide in full screen|Прятаться в полном экране
    fullScreenNote|Light effects and important questions still show|Останутся лучи и важные вопросы
    allEffectNote|A flash for any event that has none of its own.|Вспышка на любое событие, у которого нет своей.
    sameAsAll|Same as All events|Как во всех событиях
    reachContour|Notch only|Только вырез
    reachNearby|Nearby|Рядом
    reachEdge|Screen edge|До края экрана
    reach|How far the light goes|Докуда идёт свет
    differentEveryTime|Different every time|Каждый раз разные
    randomEffectNote|Picks an effect at random|Эффект выбирается случайно
    shade|Shade under the light|Тень под лучами
    shadeNote|Keeps it visible on light wallpapers|Чтобы свет было видно на светлых обоях
    speed|Speed|Скорость
    calendarNote|Click a meeting to see its time, link and people.|Нажми на встречу, и ниже появятся время, ссылка и участники.
    showMeetingsInTheNotch|Show meetings in the notch|Показывать встречи в вырезе
    workCalendar|Work calendar|Рабочий календарь
    personalCalendar|Personal calendar|Личный календарь
    remindBefore|Remind before a meeting|Напоминать до встречи
    recorderNote|Recording, transcript and summary are made on this Mac.|Запись, расшифровка и конспект делаются на этом Mac.
    offerToRecord|Offer to record when a call starts|Предлагать запись, когда начался звонок
    offerNote|The notch opens by itself for 30 seconds|Вырез раскроется сам на 30 секунд
    askWhenCallEnds|Ask when the call ends|Спрашивать, когда звонок закончился
    askStopNote|Otherwise recording stops by itself|Иначе запись остановится сама
    writeSummary|Write a summary after the transcript|Делать конспект после расшифровки
    keepAudio|Keep audio|Хранить звук
    keepAudioNote|Transcripts and summaries stay|Расшифровки и конспекты остаются
    recordingsFolder|Recordings folder|Папка с записями
    choose|Choose|Выбрать
    recentMeetings|Recent meetings|Последние встречи
    showFewer|Show fewer|Свернуть
    callWithoutAnEvent|Call without an event|Звонок без события
    summary|Summary|Конспект
    transcribe|Transcribe|Расшифровать
    startRecording|Start recording|Начать запись
    syncNote|Keeps your personal and work calendars in step.|Держит личный и рабочий календари в согласии.
    keepCalendarsInSync|Keep calendars in sync|Синхронизировать календари
    pause|Pause|Пауза
    notSelected|Not selected|Не выбран
    rules|Rules|Правила
    personalToWork|Personal to work|Личный в рабочий
    personalToWorkNote|Busy blocks only, no details|Только блоки «занято», без подробностей
    workToPersonal|Work to personal|Рабочий в личный
    workToPersonalNote|Full copy of the event|Полная копия события
    skipAllDay|Skip all-day events|Пропускать события на весь день
    skipFree|Skip events marked “free”|Пропускать события «свободен»
    blockTitle|Block title|Название блока
    blockTitleNote|What coworkers see for a personal event|Так личное событие видят коллеги
    busy|Busy|Занято
    neverMirrorWords|Never mirror words|Не переносить слова
    separatedByCommas|Separated by commas|Через запятую
    doctorGift|doctor, gift|врач, подарок
    syncNow|Sync now|Синхронизировать сейчас
    dryRun|Dry run|Пробный прогон
    confirmRemove|Yes, remove|Да, удалить
    removeMirrored|Remove all mirrored events|Удалить все перенесённые события
    mirroredEventsRemoved|Mirrored events removed|Перенесённые события удалены
    countryNote|Shows the country you are online from, and when it changes.|Показывает, из какой страны ты сейчас выходишь в сеть, и когда она сменилась.
    showCountry|Show country|Показывать страну
    showCountryNote|Checked every second and when the network changes|Проверка раз в секунду и при смене сети
    flagInMenuBar|Flag in the menu bar|Флаг в строке меню
    flagInMenuBarNote|Waves while Ithildin runs; click it for the address|Развевается, пока работает Ithildin; нажми, чтобы увидеть адрес
    tellMeWhenItChanges|Tell me when it changes|Сообщать о смене
    lightInTheColorsOfTheFlag|Light in the colors of the flag|Свет в цветах флага
    allFlags|All flags|Все флаги
    searchCountries|Search countries|Найти страну
    noSuchCountry|No such country|Такой страны нет в списке
    claudeNote|A separate app. These settings only control how the notch shows its work.|Отдельная программа. Здесь только то, как вырез показывает её работу.
    showClaudeCode|Show Claude Code|Показывать Claude Code
    openWhenAsked|Open when an answer is needed|Раскрывать, когда нужен ответ
    askOpenNote|Allow and Deny right in the notch|Кнопки «Разрешить» и «Нет» прямо в вырезе
    stayQuiet|Stay quiet during meetings|Не отвлекать во время встречи
    quietNote|The question shows as an icon, the notch stays closed|Вопрос виден значком, вырез сам не раскрывается
    lightUpWhenDone|Light up when done|Лучи, когда закончил
    tryIt|Try it|Попробовать
    tryAskWhileRecording|Needs permission while recording|Просит во время записи
    tryDone|Done|Закончил
    burstRays|Rays|Лучи
    burstLine|Single line|Одна линия
    burstPx|Pixels|Пиксели
    burstLed|Lights|Огоньки
    burstWave|Wave|Волна
    burstPulse|Pulse|Пульс
    burstDrops|Drops|Капли
    burstEq|Equalizer|Эквалайзер
    burstSnake|Snakes|Змейки
    burstBolt|Lightning|Молния
    burstEcho|Echo|Эхо
    burstCrabs|Crabs|Крабы
    burstAurora|Aurora|Сияние
    burstSalute|Fireworks|Салют
    burstMorse|Morse|Морзе
    burstCheck|Checkers|Шахматка
    burstComet|Comets|Кометы
    burstTide|Tide|Прилив
    workSpark|Spark|Искра
    workBreath|Breathing|Дыхание
    workDash|Dashes|Пунктир
    workWave|Light waves|Волны света
    workDots|Dots|Точки
    workFill|Fill|Наполнение
    workMeter|Progress|Прогресс
    workCrabs|Walking crabs|Крабы гуляют
    workStill|Still|Без движения
    meetingInAMinute|Meeting in a minute|Минута до встречи
    meetingHasBegun|The meeting has begun|Встреча началась
    hoverSpring|Springs|Пружинит
    hoverFollow|Follows the pointer|Свет за мышью
    hoverRipple|Ripples|Круги
    hoverGlint|Glint|Блик
    hoverStars|Sparkles|Искорки
    hoverMagnet|Needles|Иголки за мышью
    hoverMeet|Two lights meet|Встреча огней
    hoverDashes|Running dashes|Бегущий пунктир
    hoverRainbow|Rainbow|Радуга
    hoverSilk|Silk|Шёлк
    calendarRadio|Radio|Радио
    calendarSound|Waveform|Звук
    calendarCity|City|Город
    calendarSpace|Space|Космос
    keepLastMinute|Keep the last minute lit|Последняя минута без остановки
    lastMinuteNote|The light runs until you have joined, for three minutes after the start at most|Анимация идёт, пока ты не вошёл, самое большее три минуты после начала
    now|now|сейчас
    inProgress|now|идёт
    ended|ended|прошла
    endedShort|ended|прошло
    planned|planned|по плану
    free|free|свободно
    nothingPlanned|Nothing planned, the day is free|Событий нет, день свободен
    noMoreMeetings|No more meetings|Встреч больше нет
    overlaps|Overlaps:|Пересекается:
    openSummary|Open summary|Открыть конспект
    dismiss|Dismiss|Убрать
    joinMeeting|Join|Войти
    alreadyHere|Already in|Я уже тут
    syncPaused|calendar sync paused|календари на паузе
    syncRunning|syncing calendars|сверяю календари
    syncDone|calendars in sync|календари совпали
    tapeHint|The strip below is the whole day. Click a meeting for details.|Полоска ниже ленты это весь день. Нажми на встречу, чтобы увидеть подробности.
    wholeDay|Whole day, click to jump|Весь день, нажми, чтобы перейти
    claudeHasQuestion|Claude has a question|У Claude вопрос
    claudeNotConnected|Claude Code is not connected|Claude Code не подключён
    noCalendarAccess|Ithildin cannot see your calendars|Ithildin не видит календари
    allowAccess|Allow access|Дать доступ
    chooseCalendars|choose calendars to sync|выбери календари
    syncStandby|calendar sync on standby|синхронизация ждёт
    syncBlocked|sync needs your answer|синхронизация ждёт ответа
    syncFailed|sync failed|ошибка синхронизации
    syncNoAccess|no access to calendars|нет доступа к календарям
    noConnection|No connection|Нет сети
    checkingCountry|Checking the country|Узнаю страну
    openNotch|Open|Раскрыть
    closeNotch|Close|Свернуть
    quit|Quit Ithildin|Завершить Ithildin
    untitled|Untitled|Без названия
    hooksUnreadable|The settings of Claude Code cannot be read, nothing was changed.|Настройки Claude Code не читаются, ничего не изменено.
    hooksChanged|Another program has just changed the settings, nothing was written. Try again.|Настройки только что изменила другая программа, ничего не записано. Попробуй ещё раз.
    claudeCode|Claude Code|Claude Code
    connection|Connection|Подключение
    hooksInstalled|Connected|Подключён
    hooksPartial|Connected in part|Подключён не полностью
    hooksMissing|Not connected|Не подключён
    hooksNote|Adds its own lines to ~/.claude/settings.json and leaves the others alone|Добавит свои строки в ~/.claude/settings.json, чужие не тронет
    hooksInstalledNote|Claude Code tells the notch what it is doing|Claude Code сообщает вырезу, что он делает
    hooksPartialNote|Some lines are missing in ~/.claude/settings.json, connect again|В ~/.claude/settings.json не хватает строк, подключи ещё раз
    connect|Connect|Подключить
    disconnect|Disconnect|Отключить
    demoNothingWritten|This is the demo: nothing was written.|Это демо: ничего не записано.
    backupAt|The settings before the change are kept in|Настройки до изменения сохранены в
    notAllowed|Not allowed|Нет доступа
    notYet|Not in this build yet|Пока не работает
    partNotReady|This build cannot do it yet. The choices are kept, the buttons will come alive in a later one.|Эта сборка так пока не умеет. Выбор сохраняется, кнопки заработают в следующих.
    loginNotReady|Not in a debug run|В отладочном запуске недоступно
    loginNeedsApproval|macOS does not allow it yet. Switch Ithildin on in Login Items.|macOS пока не разрешает. Включи Ithildin в разделе «Объекты входа».
    loginWrongFolder|Only from the Applications folder. Move Ithildin there, open it and switch this on.|Только из папки «Программы». Перенеси туда Ithildin, открой и включи здесь.
    loginFailed|The start at login could not be changed.|Не удалось изменить запуск при входе.
    systemSettings|System Settings|Системные настройки
    notAsked|Not asked yet|Ещё не спрашивали
    microphoneOnly|Microphone only|Только микрофон
    noNotch|There is no screen with a notch now. This version shows nothing without one.|Сейчас нет экрана с вырезом. Без него эта версия ничего не показывает.
    takeOver|Take over|Перенять
    takeOverReady|Ithildin does nothing here until you take over|Ithildin ничего не делает, пока не перенять
    takeOverConfirm|Yes, take over|Да, перенять
    recentEmpty|Nothing has been recorded yet|Записей ещё нет
    moviesFolder|Movies|Фильмы
    yesterday|yesterday|вчера
    todaySmall|today|сегодня
    noSoundRecorded|There is no sound in the recording|В записи нет звука
    noSpeechFound|No speech was found|Речь не найдена
    writtenByModel|Written on this Mac by a language model, check it against transcript.md:|Написано на этом Mac языковой моделью, сверяй с transcript.md:
    me|Me|Я
    others|Others|Собеседники
    recorderNeedsAccess|Not recording: no access to the microphone or the sound of calls|Запись не идёт: нет доступа к микрофону или звуку звонка
    cannotRecord|The recording could not start|Не удалось начать запись
    cannotTranscribe|This build records, but cannot transcribe|Эта сборка записывает, но расшифровывать не умеет
    switchRecorderOn|Switch the Meeting Recorder on first|Сначала включи запись встреч
    oldSettingsUnreadable|The settings of Meeting Reporter could not be read. All sound is kept until you choose for how long.|Настройки Meeting Reporter не прочитались. Весь звук хранится, пока не выбран срок.
    recordingStopped|The recording has stopped|Запись остановилась
    callIsOverTitle|The call is over. Stop recording?|Звонок закончился. Остановить запись?
    stillRecordingTitle|Still recording. Stop?|Запись всё ещё идёт. Остановить?
    stopsWithoutAnswer|Without an answer it stops in 30 seconds|Без ответа остановится через 30 секунд
    recordAgain|Record again|Записать снова
    recordingCutOff|The file could not be written any further. What had been recorded before is kept.|Дальше записывать в файл не получилось. Записанное до этого сохранено.
    diskIsFull|Not recording: less than 500 MB are free on the disk|Запись не идёт: на диске меньше 500 МБ
    diskIsFullStopped|The disk is almost full. What had been recorded before is kept.|Диск почти заполнен. Записанное до этого сохранено.
    microphoneIsLost|The microphone is lost, only the call is being recorded|Микрофон пропал, пишется только звук звонка
    callIsLost|The sound of the call is lost, only the microphone is being recorded|Звук звонка пропал, пишется только микрофон
    nothingIsHeard|No sound comes in: neither the microphone nor the call|Звука нет: ни микрофона, ни звонка
    transcriptReady|Transcript ready|Расшифровка готова
    writeSummaryAgain|Write summary|Написать конспект
    transcribingNow|transcribing|расшифровываю
    summarizingNow|writing the summary|пишу конспект
    waitsForItsTurn|waiting its turn|ждёт очереди
    failedSmall|error|ошибка
    closeWindow|Close|Закрыть
    minimize|Minimize|Свернуть в Dock
    zoomWindow|Zoom|Увеличить окно
    notchAtRest|Notch, nothing going on|Вырез, всё спокойно
    edit|Edit|Правка
    window|Window|Окно
    undo|Undo|Отменить
    redo|Redo|Повторить
    cut|Cut|Вырезать
    copy|Copy|Скопировать
    paste|Paste|Вставить
    selectAll|Select All|Выбрать всё
    largePassNote|Nothing has been written yet. That many at once need your word.|Пока ничего не записано. Столько за раз только с твоего согласия.
    allowOnce|Go ahead|Выполнить
    syncIsOff|Calendar sync is off|Синхронизация календарей выключена
    syncIsOffNote|Nothing is written until you turn it on|Ничего не пишется, пока не включить
    turnOn|Turn on|Включить
    turnOnConfirm|Yes, turn on|Да, включить
    chooseBothCalendars|Choose both calendars first.|Сначала выбери оба календаря.
    sourcesGoneNote|Most events of the other calendar have disappeared. Is it complete?|В другом календаре пропало большинство событий. Он загружен целиком?
    copiesGoneNote|Copies made by the last sync are gone. Look into the calendar first.|Копии, созданные прошлым проходом, исчезли. Сначала загляни в календарь.
    leftAloneNote|Changed by you, or without an original. If you remove one, the next sync makes a fresh copy when there is an original.|Изменены тобой или без исходного события. Если удалить копию, следующий проход создаст свежую, если исходное событие есть.
    removeLeft|Remove all of these|Удалить все из списка
    marksLostNote|The calendar server removes them, or you have emptied the notes. The sync waits. Leave the copies as they are, and it goes on without them.|Метки стирает сервер календаря, или ты очистил заметки. Синхронизация ждёт. Оставь копии как есть, и она продолжит без них.
    leaveThem|Leave them|Оставить как есть
    notShownNote|The calendars have changed since the dry run. This is the plan now, nothing has been written yet.|После пробного прогона календари изменились. Вот новый план, пока ничего не записано.
    journalNotSaved|The sync cannot save its journal, so it writes nothing. Check the free space and the folder of the app.|Синхронизация не может сохранить свой журнал и поэтому ничего не пишет. Проверь место на диске и папку приложения.
    nothingRemoved|Nothing was removed: the events have changed or are gone already. Look again.|Ничего не удалено: события изменились или их уже нет. Посмотри ещё раз.
    nothingToRemove|There is nothing to remove.|Удалять нечего.
    changedByYou|differs from the original|отличается от исходного
    noOriginal|no original|нет исходного события
    removeInCalendar|has people or repeats, remove it in the calendar|есть участники или повтор, удали в календаре
    removeOne|Remove|Удалить
    removalStopped|The removal was interrupted, some copies are still there.|Удаление прервано, часть копий осталась.
    copyAll|Copy the Whole Text|Скопировать весь текст
    find|Find|Найти
    findNext|Find Next|Найти дальше
    findPrevious|Find Previous|Найти раньше
    copySummary|Copy summary|Скопировать конспект
    copyTranscript|Copy transcript|Скопировать расшифровку
    copied|Copied|Скопировано
    copyFailed|The file could not be read, nothing was copied|Файл не прочитался, ничего не скопировано
    myVoice|My voice|Мой голос
    openRecordingFolder|Open folder|Открыть папку
    soundDeleted|The sound has been deleted|Звук удалён
    noSound|There is no sound|Звука нет
    openingText|Opening…|Открываю…
    textUnreadable|The file cannot be read. It can be looked at in its folder.|Файл не читается. Его можно посмотреть в папке.
    noSummaryYet|There is no summary yet|Конспекта ещё нет
    noTranscriptYet|There is no transcript yet|Расшифровки ещё нет
    noSummaryThere|This recording has no summary|У этой записи нет конспекта
    noTranscriptThere|This recording has no transcript|У этой записи нет расшифровки
    transcriptionFailed|The recording could not be transcribed|Не удалось расшифровать запись
    recordingIsGone|This recording is no longer in the folder|Этой записи больше нет в папке
    onlyTheBeginning|This is only the beginning: the file is too long to show. Copying takes all of it.|Показано только начало: файл слишком длинный. Копируется он целиком.
    firstTranscript|First transcript|Первая расшифровка
    transcribeAgain|Transcribe again|Расшифровать заново
    alreadyUsed|already used here|уже была
    summaryOfTheFirst|The summary was made from the first transcript.|Конспект сделан по первой расшифровке.
    againSoundDeleted|The sound has been deleted, so it cannot be transcribed again.|Звук удалён, поэтому расшифровать заново нельзя.
    againSoundPartial|Only one side of the sound is left, so it cannot be transcribed again.|Звук остался только с одной стороны, поэтому расшифровать заново нельзя.
    againNoSound|There is no sound, so it cannot be transcribed again.|Звука нет, поэтому расшифровать заново нельзя.
    againNotNow|This works only while Meeting Recorder is on and Meeting Reporter is not running.|Это работает, только когда запись встреч включена, а Meeting Reporter закрыт.
    modelNotHere|This model does not work here.|Эта модель здесь не работает.
    tryAgain|Try again|Повторить
    transcripts|Transcripts|Расшифровки
    transcribingAgain|Transcribing again|Расшифровываю заново
    newTranscriptReady|New transcript ready|Новая расшифровка готова
    newTranscriptFailed|failed|не вышло
    downloadingNeeded|Downloading what it needs|Скачиваю нужное
    effectsNote|How the notch lights up. Choose what happens, and below it the light for it.|Как светится вырез. Выбери, что происходит, а ниже эффект для этого.
    whenItComes|When it comes up|Когда появляется
    whileItLasts|While it lasts|Пока длится
    asDesigned|As designed|Как задумано
    noFlash|No flash|Без вспышки
    lightBlink|Blinking|Мигание
    forAllEffects|For all effects|Для всех эффектов
    effectChanged|Changed|Изменено
    repeatsUntilAnswered|The flash comes again until you answer.|Вспышка повторяется, пока не ответишь.
    repeatsUntilJoined|The flash comes again until you have joined.|Вспышка повторяется, пока ты не вошёл.
    calmLightNote|During another call the light stays even.|Если идёт другой звонок, свет остаётся ровным.
    offInClaudeCode|There is no flash now: “Light up when done” is off in Claude Code.|Сейчас вспышки нет: в разделе «Claude Code» выключено «Лучи, когда закончил».
    offInCalendar|The light is even now and flashes once: “Keep the last minute lit” is off in Calendar.|Сейчас свет ровный, а вспышка одна: в разделе «Календарь» выключено «Последняя минута без остановки».
    effectDone|Finished|Закончил
    effectAlso|Another one started|Началась другая
    effectRecording|Recording|Идёт запись
    effectCall|Call, not recorded|Звонок без записи
    effectTranscribing|Transcribing|Расшифровка
    effectSync|Calendar sync|Синхронизация
    effectSyncing|Running|Идёт
    effectColor|Color|Цвет
    colorByHex|HEX color|Цвет в HEX
    wrongHex|It should look like #7C5CFF|Нужно как #7C5CFF
    darkColor|This color can hardly be seen on black.|На чёрном этот цвет почти не видно.
    colorRed|Red|Красный
    colorCoral|Coral|Коралловый
    colorOrange|Orange|Оранжевый
    colorYellow|Yellow|Жёлтый
    colorLime|Lime|Лайм
    colorGreen|Green|Зелёный
    colorTeal|Teal|Бирюзовый
    colorIce|Light blue|Голубой
    colorBlue|Blue|Синий
    colorViolet|Violet|Фиолетовый
    colorPink|Pink|Розовый
    colorWhite|White|Белый
    sounds|Sounds|Звуки
    soundsNote|24 sounds, and each can be played in eight ways. Choose a set, then another sound or another way for a single action if you like.|24 звука, и каждый звучит восемью способами. Выбери набор, потом, если хочется, отдельному действию другой звук или другое звучание.
    soundsOn|Sounds on|Звуки включены
    soundVolume|Volume|Громкость
    playAllSounds|Play all in a row|Проиграть все подряд
    shuffleSounds|Shuffle the sounds|Перемешать звуки
    restoreSounds|Put back as it was|Вернуть как было
    allSounds|All 24 sounds|Все 24 звука
    allSoundsNote|Press one to hear it in the chosen set. If you like it, choose it for an action above.|Нажми, чтобы послушать в выбранном наборе. Понравился: выбери его у нужного действия выше.
    justListening|Just listening|Просто послушать
    listen|Listen|Слушать
    whichSound|which sound|какой звук
    whichTheme|how it sounds|чем звучит
    sameAsTheme|Same as the set|Как набор
    soundLimits|So that they do not bother you|Чтобы не надоедали
    soundLimitsNote|During a call and a recording there are no sounds, only the light: they would get into the recording. The offer to record and the beginning of a recording are heard, the latter before the microphone is on. A call is noticed only while Meeting Recorder is on. Of two events at once only the more important one is heard.|Во время звонка и записи звуков нет, работает только свет: иначе они попали бы в запись. Слышны только предложение записать и начало записи, оно звучит до включения микрофона. Звонок замечается, только если включена запись встреч. Из двух событий сразу звучит одно, более важное.
    soundAskNote|Waits for an answer and does not go on without it|Ждёт ответа и без него не продолжит
    soundDoneNote|A session has finished its work|Сессия доделала работу
    soundErrorNote|Something went wrong with Claude, a recording or the sync|Сбой у Claude, записи или синхронизации
    soundSoonNote|When the countdown appears in the notch|Когда в вырезе появляется отсчёт
    soundLast|The last minute|Последняя минута
    soundLastNote|60 seconds before a meeting|За 60 секунд до встречи
    soundBegun|Meeting started|Встреча началась
    soundBegunNote|Once, if you have not joined yet|Один раз, если ты ещё не вошёл
    soundOffer|Record the call?|Записать звонок?
    soundOfferNote|A call has begun, the notch offers to record it|Начался звонок, вырез предлагает запись
    soundRecording|Recording started|Запись началась
    soundRecordingNote|Heard before the first second of the recording|Звучит до первой секунды записи
    soundReadyNote|The transcript is finished|Расшифровка закончена
    soundCountryNote|The VPN has switched or dropped|VPN переключился или отвалился
    themeGlass|Glass|Стекло
    themeGlassNote|A clear ring, as from a wine glass|Чистый звон, как по бокалу
    themeWood|Wood|Дерево
    themeWoodNote|Soft like a marimba, the calmest of all|Мягкий, как маримба, самый тихий по характеру
    themePixel|Pixel|Пиксель
    themePixelNote|As in an old game, goes with the pixel icons|Как в старой игре, под пиксельные значки
    themeBox|Music box|Шкатулка
    themeBoxNote|Thin and light|Музыкальная шкатулка, тонкая и светлая
    themeString|String|Струна
    themeStringNote|Like a plucked harp|Как щипок арфы
    themeBubble|Bubble|Пузырь
    themeBubbleNote|Round and merry, with a little jump|Круглый и весёлый, высота чуть подскакивает
    themeBowl|Bowl|Чаша
    themeBowlNote|A singing bowl: long and calm|Поющая чаша: долгая и спокойная
    themeAir|Air|Воздух
    themeAirNote|Almost no beat, like a flute far away|Почти без удара, как флейта вдалеке
    tuneAsk|Question|Вопрос
    tuneRise|Rise|Подъём
    tuneLow|Low tone|Низкий тон
    tuneBell|Bell|Колокольчик
    tuneEcho|Echo|Эхо
    tuneChord|Chord|Аккорд
    tuneKnock|Knock|Стук
    tuneDrop|Drop|Капля
    tuneSpark|Sparks|Искры
    tuneTurn|Turn|Поворот
    tuneFall|Descent|Спуск
    tuneCuckoo|Cuckoo|Кукушка
    tuneDoor|Doorbell|Дверной звонок
    tuneRun|Brook|Ручеёк
    tuneSky|Constellation|Созвездие
    tuneBreath|Breath|Вдох
    tuneAnswer|Answer|Ответ
    tuneStep|Two steps|Два шага
    tuneThird|Third|Терция
    tuneDawn|Dawn|Рассвет
    tuneDusk|Dusk|Сумерки
    tuneWink|Wink|Подмигнуть
    tuneClock|Tick-tock|Тик-так
    tuneFinale|Finale|Финал
    speechHeading|Speech model|Чем расшифровывать
    byDefault|default|по умолчанию
    forRussian|for Russian|для русского
    partOfMacOS|part of macOS|часть macOS
    notInThisBuild|not in this build|в этой сборке нет
    notDownloaded|not downloaded|не скачана
    speechLanguage|Language of the calls|Язык звонков
    speechLanguageNote|Only for Apple: it knows one language at a time. If it is not on this Mac, macOS downloads it.|Только для Apple: он понимает один язык за раз. Если его нет на этом Mac, macOS скачает.
    systemLanguage|As in the system|Как в системе
    shorterIsBetter|The shorter, the better|Чем короче, тем лучше
    disagreesWithMajority|Disagrees with the majority|Расходится с большинством
    timeForFiftyMinutes|Time for 50 min of sound|Время на 50 мин звука
    gradeBest|best|лучше всех
    gradeFair|fair|нормально
    gradePoor|poor|плохо
    onlyForComparison|Only for comparison, cannot be chosen|Только для сравнения, выбрать нельзя
    measuredOnRussian|Measured on Russian speech. For calls in other languages we suggest Whisper.|Замеры сделаны на русской речи. Для звонков на других языках советуем Whisper.
    howWeCompared|How we compared|Как мы сравнивали
    gigaNotReady|GigaAM is not in this build. Recordings wait until you choose another model in Settings.|GigaAM в этой сборке нет. Записи ждут, пока в настройках не выбрана другая модель.
    gigaNotDownloaded|GigaAM has not been downloaded yet, so recordings wait. "Try again" is in Settings.|GigaAM ещё не скачана, поэтому записи ждут. Кнопка «Повторить» есть в настройках.
    about|About Ithildin|О программе Ithildin
    hideApp|Hide Ithildin|Скрыть Ithildin
    hideOthers|Hide Others|Скрыть остальные
    showAll|Show All|Показать все
    allToFront|Bring All to Front|Все окна — на передний план
    version|Version|Версия
    developmentBuild|Development build|Сборка для разработки
    aboutSummary|Lives in the notch of a MacBook and lights up when it needs you.|Живёт в вырезе камеры MacBook и загорается, когда ты ему нужен.
    madeBy|Made by|Сделал
    sourceCode|Source code|Исходный код
    reportBug|Report a bug|Сообщить об ошибке
    freeAndOpen|Free and open source, MIT license.|Бесплатно, открытый код, лицензия MIT.
    thirdParty|Third-party components|Сторонние компоненты
    hints|Hints|Подсказки
    hearingYou|Listening to you|Слушает тебя
    hintsOff|off|выключены
    hintsReady|ready, the microphone is off|наготове, микрофон выключен
    hintsPaused|another program uses the microphone|микрофон занят другой программой
    hintsChecking|checking whether the microphone is free|проверяю, свободен ли микрофон
    hintsNeedHeadphones|headphones sound worse with their microphone on, press it to allow that|с микрофоном наушники звучат хуже, нажми его, чтобы включить
    hintsResting|the microphone changes too often, trying again in a minute|микрофон слишком часто меняется, попробую через минуту
    hintsHearOthers|listening to the meeting|слушаю встречу
    hintsHearCall|listening to the others, without a recording|слушаю собеседников, без записи
    hintsHearBoth|listening to both sides, without a recording|слушаю обе стороны, без записи
    hearMe|Listen to me|Слушать меня
    doNotHearMe|Don’t listen to me|Не слушать меня
    hintsHearYou|listening to you|слушаю тебя
    interview|Interview|Интервью
    workMeeting|Work meeting|Рабочая встреча
    askByVoice|Ask by voice|Спросить голосом
    listenToMe|Turn the microphone on|Включить микрофон
    doNotListen|Turn the microphone off|Выключить микрофон
    finishQuestion|Finish the question|Закончить вопрос
    question|Question|Вопрос
    typeQuestion|Or type a question and press Return|Или напечатай вопрос и нажми Enter
    pinCard|Pin|Закрепить
    unpinCard|Unpin|Открепить
    closeCard|Close|Закрыть
    startingClaude|starting Claude Code…|запускаю Claude Code…
    thinking|thinking…|думаю…
    searchingDeeper|looking deeper…|ищу глубже…
    noAnswerFound|There is no answer in the notes.|Ответа в записях нет.
    foldersChecked|the folders have been checked|проверены папки
    closestFound|no exact answer, this is the closest|точного ответа нет, это ближайшее
    claudeAtLimit|Claude does not answer now: the limit is used up.|Claude сейчас не отвечает: закончился лимит.
    recordingGoesOn|The recording goes on as usual|Запись идёт как обычно
    questionKept|The question is kept and can be asked again later|Вопрос сохранён, можно повторить позже
    noClaudeCode|Claude Code has not been found on this Mac|Claude Code на этом Mac не найден
    oldClaudeCode|Claude Code is too old, update it|Claude Code устарел, обнови его
    claudeNeedsLogin|Claude Code asks you to log in|Нужен вход в Claude Code
    claudeIsSilent|Claude has not answered in time|Claude не ответил вовремя
    noSpeechModel|The speech model is not on this Mac yet|Модели речи на этом Mac ещё нет
    noMicrophoneAccess|No access to the microphone|Нет доступа к микрофону
    noCallAudioAccess|No access to the sound of the calls|Нет доступа к звуку звонков
    hintsSpeechBroken|Speech recognition has stopped. Turn the hints off and on|Распознавание речи сломалось. Выключи и включи подсказки
    hintsCallLost|The call cannot be heard any more. Turn the hints off and on|Звонок больше не слышно. Выключи и включи подсказки
    hintsCallEnded|The sound of the call was stopped in the menu bar. Turn the hints off and on|Звук звонка остановлен в строке меню. Выключи и включи подсказки
    allowMicrophone|Allow the microphone|Разрешить микрофон
    allowCallAudio|Allow the sound|Разрешить звук
    openSettings|Open Settings|Открыть настройки
    hintsNote|Short answers to questions: in a meeting and when you ask one yourself.|Короткие ответы на вопросы: на встрече и когда спросишь сам.
    showHints|Hints in the panel of the notch|Подсказки в панели выреза
    whereClaudeLooks|Where Claude looks for answers|Где Claude ищет ответы
    mainFolder|Main folder|Основная папка
    mainFolderNote|Answers are looked for here first|Ответы ищутся сначала здесь
    remove|Remove|Убрать
    allProjects|Know all my projects|Знать обо всех моих проектах
    allProjectsNote|The folders where you have started Claude Code. New ones are added by themselves|Папки, где ты запускал Claude Code. Новые добавляются сами
    otherFolder|Another folder|Другая папка
    otherFolderNote|Notes, transcripts, documents|Заметки, расшифровки, документы
    add|Add|Добавить
    lookDeeper|Look deeper if the folders have no answer|Искать глубже, если в папках ответа нет
    lookDeeperNote|One more, longer search through the files of the same folders|Ещё один поиск, подольше, по файлам этих же папок
    hintsPrivacy|Outside a call the microphone listens until you turn it off. What sounds like a question, with the lines before it, and the pieces found in the folders go to Claude as text. In a work meeting so do the last minutes of the talk, yours too. The sound stays on this Mac.|Вне звонка микрофон слушает, пока его не выключишь. То, что похоже на вопрос, вместе с репликами перед ним и найденными в папках кусками уходит текстом в Claude. На рабочей встрече туда же уходят последние минуты разговора, твои слова тоже. Звук остаётся на этом Mac.
    hintsInRussian|Live speech is understood only in Russian for now. A typed question may be in any language.|Живая речь пока распознаётся только русская. Напечатать вопрос можно на любом языке.
    hintCard|Card|Карточка
    answerLength|Answer|Ответ
    answerShort|Short|Коротко
    answerNormal|Normal|Обычно
    answerDetailed|Detailed|Подробно
    cardLife|How long it is seen|Сколько видна
    cardLifeNote|The time stands still while the pointer is on the card|Пока мышь на карточке, время стоит
    timerGlow|Glow of the timer|Свечение таймера
    glowNone|None|Нет
    glowWeak|Weak|Слабое
    glowNormal|Normal|Обычное
    glowBright|Bright|Яркое
    colorAndLight|Color and light|Цвет и свет
    hintColorNote|The microphone and the light of the notch, the timer of the card|Микрофон и свет у выреза, таймер на карточке
    lightOfTheNotch|Light of the notch|Подсветка выреза
    openEffects|Open “Effects”|Открыть «Эффекты»
    hotKey|Keyboard shortcut|Сочетание клавиш
    hotKeyNote|In a call it begins and ends a question, at other times it turns the microphone off and on|На звонке начинает и заканчивает вопрос, в остальное время выключает и включает микрофон
    hotKeyNone|Not set|Не задано
    hotKeyPress|Press the keys|Нажми клавиши
    hotKeyTooCommon|⌘ and ⌘⇧ with a letter or a digit belong to the programs. Add ⌃ or ⌥.|⌘ и ⌘⇧ с буквой или цифрой нужны самим программам. Добавь ⌃ или ⌥.
    hotKeyTaken|Another program uses this shortcut already. Choose another one.|Это сочетание уже занято другой программой. Выбери другое.
    hintLightNote|The light around the notch while hints are on. The color is chosen on the page “Hints”.|Свет вокруг выреза, пока включены подсказки. Цвет выбирается на странице «Подсказки».
    shortcuts|Keyboard Shortcuts|Горячие клавиши
    shortcutsNote|They work in every program. ⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command.|Работают в любой программе. ⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command.
    openShortcuts|Open “Keyboard Shortcuts”|Открыть «Горячие клавиши»
    usualShortcuts|Put the usual ones back|Вернуть обычные
    hotKeyUsed|Already used in Ithildin:|Уже занято в Ithildin:
    hotKeyOfSystem|macOS uses this shortcut itself. Choose another one, or switch it off in System Settings > Keyboard.|Это сочетание использует сама macOS. Выбери другое или выключи его в Системных настройках, раздел «Клавиатура».
    partsOnAndOff|Parts on and off|Включение и выключение частей
    turnHintsOn|Turn hints on|Включить подсказки
    turnHintsOff|Turn hints off|Выключить подсказки
    keyPart|Part|Часть
    keyPartNote|Switches it on or off, as its own page does|Включает или выключает её, как на её странице
    keyHints|Hints on or off|Включить или выключить подсказки
    keyHintsNote|Like the switch in the panel|Как переключатель в панели
    keyMicrophone|Microphone of the hints|Микрофон подсказок
    keyAsk|Type a question|Напечатать вопрос
    keyAskNote|Opens the panel with the cursor in the field, and switches the hints on if they are off|Открывает панель с курсором в поле и включает подсказки, если они выключены
    keyMode|Work meeting or interview|Рабочая встреча или интервью
    keyModeNote|Changes from one to the other while the hints are on|Переключает одно на другое, пока подсказки включены
    keyClear|Put the cards away|Убрать карточки
    keyClearNote|All except the pinned ones|Все, кроме закреплённых
    keyPin|Pin or unpin the latest card|Закрепить или открепить последнюю карточку
    keyPinNote|A pinned one stays until you close it|Закреплённая остаётся, пока её не закроешь
    keyRecord|Start or stop recording|Начать или остановить запись
    keyRecordNote|Like the buttons in the panel|Как кнопки в панели
    keyKeep|Keep recording|Продолжить запись
    keyKeepNote|When the notch asks whether to stop|Когда вырез спрашивает, остановить ли её
    keyDecline|Do not record this meeting|Не записывать эту встречу
    keyDeclineNote|When the notch offers to record it|Когда вырез предлагает её записать
    keySummary|Summary of the last meeting|Конспект последней встречи
    keySummaryNote|Opens it once it is ready. Not during a call|Открывает его, если он готов. Не во время звонка
    keyTranscript|Transcript of the last meeting|Расшифровка последней встречи
    keyTranscriptNote|Opens it once it is ready. Not during a call|Открывает её, если она готова. Не во время звонка
    keyTranscribe|Transcribe the last meeting|Расшифровать последнюю встречу
    keyTranscribeNote|When that has failed the first time|Когда в первый раз не получилось
    keyLater|Read the new summary later|Прочитать новый конспект позже
    keyLaterNote|Takes the news that it is ready off the notch|Убирает с выреза сообщение о том, что он готов
    keyCutOff|Dismiss “Recording stopped”|Убрать «Запись остановилась»
    keyCutOffNote|When a recording has ended by itself|Когда запись закончилась сама
    keyPanel|Panel of the notch|Панель выреза
    keyPanelNote|Opens and closes it|Открывает и закрывает её
    keySettingsNote|Opens this window|Открывает это окно
    keySounds|Sounds on or off|Включить или выключить звуки
    keySoundsNote|All the sounds of Ithildin|Все звуки Ithildin
    keyQuit|Quit Ithildin|Завершить Ithildin
    keyQuitNote|Like the menu of the notch|Как в меню выреза
    keyJoin|Join the nearest meeting|Войти в ближайшую встречу
    keyJoinNote|The one that is on or begins within 15 minutes, if it has a link to a call|Ту, что идёт или начнётся в ближайшие 15 минут, если в ней есть ссылка на звонок
    keyHere|I am in this meeting already|Я уже на этой встрече
    keyHereNote|Puts out the light of a meeting that has begun|Гасит свет о начавшейся встрече
    keyDayBack|The day before|На день назад
    keyDayForward|The next day|На день вперёд
    keyDayNote|In the panel. Opens it if it is shut|В панели. Открывает её, если она закрыта
    keyTodayNote|Shows today in the panel|Показывает в панели сегодняшний день
    keySyncNote|Like the button on the page “Calendar Sync”|Как кнопка на странице «Синхронизация календарей»
    keySession|Open the session of Claude|Открыть сессию Claude
    keySessionNote|The one that waits for an answer, otherwise the one that has finished last|Ту, что ждёт ответа, а если такой нет, ту, что закончила последней
    keyAllow|Allow Claude’s request|Разрешить запрос Claude
    keyDeny|Deny Claude’s request|Отклонить запрос Claude
    keyAnswerNote|Only a request whose buttons you have had on the screen for a second|Только запрос, кнопки которого видны на экране хотя бы секунду
    """
}
