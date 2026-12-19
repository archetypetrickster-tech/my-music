import AppKit
import CoreImage
import QuartzCore
import Sparkle
import WebKit

final class MusicApp: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler
{
    var updateStateObserver: NSKeyValueObservation?
    var updaterController: SPUStandardUpdaterController?
    var web: WKWebView!
    var library: NSWindow!
    var mini: NSWindow!
    var popupWindows: [NSWindow] = []
    var volumeButton: IconButton!
    let soundPopover = NSPopover()
    var volume = min(1.0, max(0.0, UserDefaults.standard.object(forKey: "playerVolume") as? Double ?? 1))
    var sleepTimer: Timer?
    var sleepMode = 0
    var rewriteScripts: DispatchWorkItem?
    var statusItem: NSStatusItem!
    let cover = ArtworkView()
    let compactArtwork = ArtworkView()
    let titleLabel = TrackTitle(labelWithString: "Твоя музыка. Рядом.")
    let artistLabel = NSTextField(labelWithString: "Выбери музыку")
    let progress = TimelineSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    let timeLabel = NSTextField(labelWithString: "0:00                                      0:00")
    var playButton: RoundPlayButton!
    var previousButton: IconButton!
    var nextButton: IconButton!
    var likeButton: IconButton!
    var dislikeButton: IconButton!
    var repeatButton: IconButton!
    var pinButton: IconButton!
    var settingsButton: IconButton!
    var alwaysOnTop = UserDefaults.standard.bool(forKey: "alwaysOnTop")
    var connectionSettings = ConnectionSettings.load()
    var artworkSession = URLSession(configuration: .default)
    let connectionPanel = ConnectionPanel(frame: .zero)
    var settingsOpen = false
    var sourceSwitch: SourceSwitch!
    var pendingSource: String?
    var sourceTimeout: DispatchWorkItem?
    var cancelOnLoad = false
    var noticeTimeout: DispatchWorkItem?
    let toast = NSTextField(labelWithString: "")
    var clockTimer: Timer?
    var confirmedSource = "wave"
    let ambientView = NSView()
    let ambientSpin = CALayer()
    var surface: PlayerSurface!
    var chromeGutter: CGFloat = 30
    var chromeView: ChromeHoverView!
    let chromeWordmark = ChromeWordmark(title: "Моя музыка")
    var cardShadowWindow: NSPanel?
    var cardShadowSuspended = false
    var shadowUpdateScheduled = false
    var fullScreenPhase = FullScreenPhase.windowed
    var pendingWindowAction: PendingWindowAction?
    let frameAnimator = PlayerFrameAnimator()
    var transitionGeneration = 0
    weak var transitionSnapshot: NSImageView?
    var playerWidth: NSLayoutConstraint!
    var queueWidth: NSLayoutConstraint!
    var dockedQueueSuppressed = false
    var chromeHide: DispatchWorkItem?
    var chromeVisible = false
    let ambientContext = CIContext(options: [.cacheIntermediates: false])
    var controlsRow: NSStackView!
    var playerStack: NSStackView!
    var trackInfoRow: NSStackView!
    var playerContainer: NSView!
    var playerTop: NSLayoutConstraint!
    var queueTop: NSLayoutConstraint!
    var chromeInset: CGFloat = 0
    var fullPlayerHeight: NSLayoutConstraint!
    var compactPlayerHeight: NSLayoutConstraint!
    var queueButton: IconButton!
    let overlayQueue = QueuePanel(frame: .zero)
    let dockedQueue = QueuePanel(frame: .zero)
    var queueOverlay = false
    var queueReturnFrame: NSRect?
    var watchingOverlay = false
    var queueWatching = false
    var queueBatch: [[String: Any]] = []
    var dockedQueueVisible = false
    var windowTransition = false
    var activeQueue: QueuePanel { queueOverlay ? overlayQueue : dockedQueue }

    var artworkHeight: NSLayoutConstraint!
    var artworkContainer: NSView!
    var timeRow: NSStackView!
    let durationLabel = NSTextField(labelWithString: "0:00")
    var shuffleButton: IconButton!
    var compactButton: IconButton!
    var clockPosition = 0.0
    var clockRate = 1.0
    var clockStamp = 0.0
    var duration = 0.0
    var playing = false
    var compact = false
    var lastSaved = -Double.infinity
    var showingLast = false
    let coverIO = DispatchQueue(label: "ru.ninesquares.moyamusic.cover", qos: .utility)
    var playbackLocked = false
    var sessionEpoch = UUID().uuidString
    var savedTrack: LastTrack?
    var resumeRequest: LastTrack?
    var currentID = ""
    var recovery: (id: String, title: String, artist: String, position: Double, deadline: Date)?
    var reconnectAttempts = 0
    var reconnectWork: DispatchWorkItem?
    var artworkGeneration = 0
    final class Artwork {
        let image: NSImage
        let ambient: CGImage?
        init(_ image: NSImage, _ ambient: CGImage?) { self.image = image; self.ambient = ambient }
    }
    let artworkCache = NSCache<NSString, Artwork>()
    var artworkURL = ""
    var artworkTask: URLSessionDataTask?
    var motionTest = ProcessInfo.processInfo.arguments.contains("--motion-test")
    var liveTest = ProcessInfo.processInfo.arguments.contains("--live-check")
    var selfTest =
        ProcessInfo.processInfo.arguments.contains("--self-test")
        || ProcessInfo.processInfo.arguments.contains("--window-test")
        || ProcessInfo.processInfo.arguments.contains("--motion-test")
    let accent = NSColor.yellow

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        setupMenu()
        setupWeb()
        setupMini()
        setupStatusItem()
        showLastTrack()
        if !selfTest { applyConnectionSettings() }
        if ProcessInfo.processInfo.arguments.contains("--debug") || liveTest {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(inspectPlayer(_:)),
                name: Notification.Name("ru.ninesquares.moyamusic.inspect"), object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(headphonesConnected(_:)),
            name: Notification.Name("ru.ninesquares.moyamusic.headphones"), object: nil)
        mini.makeKeyAndOrderFront(nil)
        updateCardShadow()
        NSApp.activate(ignoringOtherApps: true)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(pauseOnWake), name: name, object: nil)
        }
        if selfTest {
            runSelfTest()
            return
        }
        setupUpdates()
        web.load(URLRequest(url: URL(string: "https://music.yandex.ru/")!))
        if liveTest || !UserDefaults.standard.bool(forKey: "hasPlayed") { showLibrary() }
        if liveTest {
            DispatchQueue.main.asyncAfter(deadline: .now() + 18) { self.reportLivePage() }
        }
    }

    func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Открыть библиотеку", action: #selector(showLibrary), keyEquivalent: "o")
            .target = self
        appMenu.addItem(withTitle: "Показать плеер", action: #selector(showMini), keyEquivalent: "1").target =
            self
        appMenu.addItem(
            withTitle: "Проверить обновления…", action: #selector(checkForUpdates(_:)), keyEquivalent: ""
        ).target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Скрыть Мою музыку", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(
            withTitle: "Завершить Мою музыку", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Правка")
        editItem.submenu = edit
        for (name, selector, key) in [
            ("Отменить", "undo:", "z"), ("Вырезать", "cut:", "x"), ("Копировать", "copy:", "c"),
            ("Вставить", "paste:", "v"), ("Выбрать всё", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: name, action: Selector(selector), keyEquivalent: key)
        }
        edit.addItem(withTitle: "Найти в очереди", action: #selector(searchQueue), keyEquivalent: "f").target = self
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Окно")
        windowItem.submenu = windowMenu
        windowMenu.addItem(
            withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(
            withTitle: "Настройки…", action: #selector(showConnectionSettings), keyEquivalent: ","
        ).target = self
        windowMenu.addItem(withTitle: "Обновить библиотеку", action: #selector(reload), keyEquivalent: "r")
            .target = self
        windowMenu.addItem(withTitle: "Свернуть плеер", action: #selector(minimizePlayer), keyEquivalent: "m")
            .target = self
        let fullscreen = windowMenu.addItem(
            withTitle: "На весь экран / выйти", action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f")
        fullscreen.keyEquivalentModifierMask = [.control, .command]
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }

    func installWebScripts(_ controller: WKUserContentController) {
        controller.removeAllUserScripts()
        let bridgeURL = Bundle.main.url(forResource: "bridge", withExtension: "js")!
        let bridge =
            "window.__moyaVolume = \(volume);\n" +
            "window.__moyaEpoch = '\(sessionEpoch)'; window.__moyaPlaybackAllowed = false;\n"
            + (try! String(contentsOf: bridgeURL, encoding: .utf8))
        controller.addUserScript(
            WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let queueURL = Bundle.main.url(forResource: "queue-engine", withExtension: "js"),
            let queueScript = try? String(contentsOf: queueURL, encoding: .utf8)
        {
            let history = MusicService.sanitizeHistory(
                UserDefaults.standard.array(forKey: "queueHistory") as? [[String: Any]] ?? [])
            let historyData = (try? JSONSerialization.data(withJSONObject: history)) ?? Data("[]".utf8)
            let historyJSON = String(data: historyData, encoding: .utf8) ?? "[]"
            controller.addUserScript(
                WKUserScript(
                    source:
                        "if (/^music\\.yandex\\.(ru|com|by|kz|uz)$/.test(location.hostname)) { window.__moyaQueueHistory=\(historyJSON);\n"
                        + queueScript + "\n}", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
    }
    func setupWeb() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        if !selfTest {
            connectionSettings.apply(
                to: configuration.websiteDataStore,
                password: connectionSettings.enabled && !connectionSettings.username.isEmpty
                    ? ConnectionSettings.password() : "")
        }
        configuration.mediaTypesRequiringUserActionForPlayback = []
        if #available(macOS 14.0, *) { configuration.preferences.inactiveSchedulingPolicy = .none }
        installWebScripts(configuration.userContentController)
        configuration.userContentController.add(self, name: "music")
        web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        web.allowsBackForwardNavigationGestures = true
        library = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        library.title = "Моя музыка — библиотека Яндекса"
        library.contentMinSize = NSSize(width: 700, height: 500)
        library.contentView = web
        library.delegate = self
        library.isReleasedWhenClosed = false
        library.center()
    }

    func setupMini() {
        mini = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        mini.title = "Моя музыка"
        mini.titleVisibility = .hidden
        mini.titlebarAppearsTransparent = true
        mini.isMovableByWindowBackground = true
        mini.titlebarSeparatorStyle = .none
        mini.acceptsMouseMovedEvents = true
        mini.isOpaque = false
        mini.backgroundColor = .clear
        mini.hasShadow = false
        mini.minSize = NSSize(width: 340, height: 598)
        mini.minFullScreenContentSize = NSSize(width: 340, height: 598)
        mini.collectionBehavior = [.fullScreenPrimary, .fullScreenAllowsTiling]
        mini.tabbingMode = .disallowed
        mini.delegate = self
        mini.isReleasedWhenClosed = false
        if !selfTest { mini.setFrameAutosaveName("MiniPlayer") }
        let host = ChromeHostView(frame: mini.contentView!.bounds)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.onTopHover = { [weak self] visible in self?.revealChrome(visible) }
        host.onLayout = { [weak self] in self?.positionChrome() }
        let root = PlayerSurface(
            frame: NSRect(x: 0, y: 0, width: host.bounds.width, height: max(1, host.bounds.height - 30)))
        surface = root
        root.autoresizingMask = [.width, .height]
        root.wantsLayer = true
        root.layer?.masksToBounds = true
        root.layer?.cornerCurve = .continuous
        root.layer?.cornerRadius = 14
        root.onTopHover = { [weak self] visible in self?.revealChrome(visible) }
        root.onLayout = { [weak self] in
            self?.layoutAmbient()
            self?.layoutPlayerColumn()
            self?.layoutQueueRegion()
            self?.updateCardShadow()
        }
        root.material = .hudWindow
        root.blendingMode = .behindWindow
        root.state = .active
        host.addSubview(root)
        mini.contentView = host
        ambientView.frame = root.bounds
        ambientView.autoresizingMask = [.width, .height]
        ambientView.wantsLayer = true
        ambientView.layer?.contentsGravity = .resizeAspectFill
        ambientView.layer?.masksToBounds = true
        ambientView.alphaValue = 0.95
        ambientSpin.contentsGravity = .resizeAspectFill
        ambientView.layer?.addSublayer(ambientSpin)
        root.addSubview(ambientView)
        let shade = NSView(frame: root.bounds)
        shade.autoresizingMask = [.width, .height]
        shade.wantsLayer = true
        shade.layer?.backgroundColor =
            NSColor(calibratedRed: 0.075, green: 0.075, blue: 0.105, alpha: 0.30).cgColor
        root.addSubview(shade)
        playerContainer = NSView()
        playerContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(playerContainer)
        fullPlayerHeight = playerContainer.heightAnchor.constraint(
            equalTo: playerContainer.widthAnchor, constant: 228)
        compactPlayerHeight = playerContainer.heightAnchor.constraint(equalToConstant: 222)
        playerWidth = playerContainer.widthAnchor.constraint(equalToConstant: 340)
        playerTop = playerContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: 0)
        NSLayoutConstraint.activate([
            playerContainer.centerXAnchor.constraint(equalTo: root.centerXAnchor), playerWidth!,
            playerTop!, fullPlayerHeight,
        ])
        sourceSwitch = SourceSwitch(frame: .zero)
        sourceSwitch.target = self
        sourceSwitch.action = #selector(sourceSwitchChanged(_:))
        sourceSwitch.translatesAutoresizingMaskIntoConstraints = false
        sourceSwitch.widthAnchor.constraint(equalToConstant: 164).isActive = true
        sourceSwitch.heightAnchor.constraint(equalToConstant: 32).isActive = true
        shuffleButton = iconButton("shuffle", "Случайный порядок", #selector(toggleShuffle), 16, 32)
        shuffleButton.isEnabled = false
        compactButton = iconButton("minimize-in", "Компактный вид", #selector(toggleCompact), 16, 32)
        let libraryButton = iconButton(
            "square.grid.2x2", "Открыть библиотеку", #selector(showLibrary), 16, 32)
        repeatButton = iconButton("repeat", "Повтор выключен", #selector(toggleRepeat), 16, 32)
        repeatButton.isEnabled = false
        pinButton = iconButton("pushpin", "Поверх окон", #selector(togglePin), 16, 32)
        pinButton.selected = alwaysOnTop
        pinButton.image = IconLibrary.image(alwaysOnTop ? "pushpin-filled" : "pushpin", size: 16)
        let symbol = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)!
        let shield = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            symbol.draw(in: rect)
            return true
        }
        shield.isTemplate = true
        settingsButton = IconButton(image: shield, target: self, action: #selector(showConnectionSettings))
        settingsButton.isBordered = false
        settingsButton.bezelStyle = .regularSquare
        settingsButton.focusRingType = .none
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        settingsButton.widthAnchor.constraint(equalToConstant: 32).isActive = true
        settingsButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        settingsButton.setAccessibilityLabel("Настройки")
        let proxyMenu = NSMenu()
        proxyMenu.addItem(
            withTitle: "Настройки…", action: #selector(showConnectionSettings), keyEquivalent: ""
        ).target = self
        settingsButton.menu = proxyMenu
        let top = NSStackView(views: [
            libraryButton, settingsButton!, sourceSwitch!, pinButton!, compactButton,
        ])
        top.orientation = .horizontal
        top.spacing = 4
        top.distribution = .equalSpacing
        top.alignment = .centerY
        for artwork in [cover, compactArtwork] {
            artwork.image = nil
            artwork.contentTintColor = accent
            artwork.imageScaling = .scaleProportionallyUpOrDown
            artwork.wantsLayer = true
            artwork.layer?.cornerRadius = 6
            artwork.layer?.cornerCurve = .continuous
            artwork.layer?.masksToBounds = true
            artwork.layer?.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 1).cgColor
        }
        compactArtwork.isHidden = true
        compactArtwork.translatesAutoresizingMaskIntoConstraints = false
        compactArtwork.widthAnchor.constraint(equalToConstant: 64).isActive = true
        compactArtwork.heightAnchor.constraint(equalToConstant: 64).isActive = true
        artworkContainer = NSView()
        cover.translatesAutoresizingMaskIntoConstraints = false
        artworkContainer.addSubview(cover)
        NSLayoutConstraint.activate([
            cover.centerXAnchor.constraint(equalTo: artworkContainer.centerXAnchor),
            cover.centerYAnchor.constraint(equalTo: artworkContainer.centerYAnchor),
            cover.heightAnchor.constraint(equalTo: artworkContainer.heightAnchor),
            cover.widthAnchor.constraint(equalTo: cover.heightAnchor),
            cover.widthAnchor.constraint(equalTo: artworkContainer.widthAnchor),
        ])
        titleLabel.onOpen = { [weak self] in self?.openCurrentTrackPage() }
        titleLabel.toolTip = "Открыть страницу песни в Яндекс Музыке"
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        artistLabel.font = .systemFont(ofSize: 14)
        artistLabel.textColor = .white.withAlphaComponent(0.80)
        for label in [titleLabel, artistLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        queueButton = IconButton(
            image: IconLibrary.image("playlist", size: 18), target: self, action: #selector(toggleQueue))
        queueButton.isBordered = false
        queueButton.toolTip = "Очередь треков"
        queueButton.setAccessibilityLabel("Открыть очередь треков")
        queueButton.translatesAutoresizingMaskIntoConstraints = false
        queueButton.widthAnchor.constraint(equalToConstant: 32).isActive = true
        queueButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        setupSound()
        artistLabel.toolTip = artistLabel.stringValue
        let artistRow = NSStackView(views: [
            artistLabel, NSView(), shuffleButton!, repeatButton!, volumeButton!, queueButton!,
        ])
        artistRow.orientation = .horizontal
        artistRow.alignment = .centerY
        artistRow.spacing = 1
        let metadataLabels = NSStackView(views: [titleLabel, artistRow])
        metadataLabels.orientation = .vertical
        metadataLabels.alignment = .leading
        metadataLabels.spacing = 0
        for view in [titleLabel, artistRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: metadataLabels.widthAnchor).isActive = true
        }
        let metadataRow = NSStackView(views: [compactArtwork, metadataLabels])
        trackInfoRow = metadataRow
        metadataRow.orientation = .horizontal
        metadataRow.alignment = .centerY
        metadataRow.spacing = 12
        metadataRow.detachesHiddenViews = true
        progress.wantsLayer = true
        progress.cell = PlayerSliderCell()
        progress.minValue = 0
        progress.maxValue = 1
        progress.doubleValue = 0
        progress.target = self
        progress.action = #selector(seek)
        progress.isContinuous = false
        progress.controlSize = .small
        progress.isEnabled = false
        timeLabel.stringValue = "0:00"
        for label in [timeLabel, durationLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            label.textColor = .white.withAlphaComponent(0.74)
        }
        durationLabel.alignment = .right
        let preview = NSTextField(labelWithString: "")
        preview.font = timeLabel.font
        preview.textColor = .yellow
        progress.preview = { [weak self] value in
            preview.stringValue = value.flatMap { self?.formatTime($0) } ?? ""
        }
        timeRow = NSStackView(views: [timeLabel, NSView(), preview, NSView(), durationLabel])
        timeRow.distribution = .equalCentering
        timeRow.orientation = .horizontal
        timeRow.heightAnchor.constraint(equalToConstant: 14).isActive = true
        for label in [timeLabel, durationLabel] {
            label.heightAnchor.constraint(equalToConstant: 14).isActive = true
        }
        playButton = RoundPlayButton(frame: .zero)
        playButton.target = self
        playButton.action = #selector(togglePlay)
        playButton.isBordered = false
        playButton.translatesAutoresizingMaskIntoConstraints = false
        playButton.setAccessibilityLabel("Воспроизвести / пауза")
        playButton.widthAnchor.constraint(equalToConstant: 56).isActive = true
        playButton.heightAnchor.constraint(equalToConstant: 56).isActive = true
        previousButton = iconButton("backward.end.fill", "Предыдущий трек", #selector(previous), 20)
        nextButton = iconButton("forward.end.fill", "Следующий трек", #selector(next), 20)
        likeButton = iconButton("heart", "Нравится", #selector(like), 20)
        dislikeButton = iconButton("heart.slash", "Не нравится", #selector(dislike), 20)
        likeButton.isEnabled = false
        dislikeButton.isEnabled = false
        let controls = NSStackView(views: [dislikeButton, previousButton, playButton, nextButton, likeButton])
        controls.orientation = .horizontal
        controls.distribution = .equalSpacing
        controls.alignment = .centerY
        controlsRow = controls
        let stack = NSStackView(views: [top, artworkContainer, metadataRow, progress, timeRow, controls])
        playerStack = stack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(14, after: top)
        stack.setCustomSpacing(14, after: artworkContainer)
        stack.setCustomSpacing(8, after: metadataRow)
        stack.setCustomSpacing(2, after: progress)
        stack.setCustomSpacing(4, after: timeRow)
        playerContainer.addSubview(stack)
        for view in [top, artworkContainer!, metadataRow, progress, timeRow!] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        artworkHeight = artworkContainer.heightAnchor.constraint(
            equalTo: playerContainer.heightAnchor, constant: -260)
        artworkHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: playerContainer.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: playerContainer.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: playerContainer.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: playerContainer.bottomAnchor, constant: -16),
            top.heightAnchor.constraint(equalToConstant: 32),
            controls.heightAnchor.constraint(equalToConstant: 56),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            controls.centerXAnchor.constraint(equalTo: stack.centerXAnchor),
            progress.heightAnchor.constraint(equalToConstant: 14),
            titleLabel.heightAnchor.constraint(equalToConstant: 32),
            artistLabel.heightAnchor.constraint(equalToConstant: 22),
            artworkHeight!,
        ])
        setupQueuePanels(root: root)
        var initialFrame = mini.frame
        initialFrame.size = NSSize(width: 340, height: 598)
        mini.setFrame(initialFrame, display: false)
        mini.center()
        setupWindowChrome()
        layoutAmbient()
        if UserDefaults.standard.bool(forKey: "compact") { setCompact(true) }
        // Pin preference is stored independently from earlier versions.
    }

    func iconButton(
        _ symbol: String, _ help: String, _ action: Selector, _ size: CGFloat, _ edge: CGFloat = 32
    ) -> IconButton {
        let image = IconLibrary.image(symbol, size: size)
        let button = IconButton(image: image, target: self, action: action)
        button.isBordered = false
        button.toolTip = help
        button.setAccessibilityLabel(help)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: edge).isActive = true
        button.heightAnchor.constraint(equalToConstant: edge).isActive = true
        return button
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = IconLibrary.image("audio-waveform", size: 18)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    @objc func headphonesConnected(_ notification: Notification) {
        if !mini.isVisible { showMini() }
    }
    @objc func searchQueue() {
        guard !settingsOpen, !windowTransition else { return }
        showMini()
        if !queueOverlay && !dockedQueueVisible { toggleQueue() }
        mini.makeFirstResponder(activeQueue.search)
        activeQueue.search.selectText(nil)
    }
    @objc func showLibrary() {
        library.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func showMini() {
        NSApp.unhide(nil)
        if mini.isMiniaturized { mini.deminiaturize(nil) }
        mini.makeKeyAndOrderFront(nil)
        layoutQueueRegion()
        updateCardShadow()
        NSApp.activate(ignoringOtherApps: true)
    }
    func notice(_ message: String) {
        noticeTimeout?.cancel()
        toast.removeFromSuperview()
        toast.stringValue = message
        toast.font = .systemFont(ofSize: 12, weight: .medium)
        toast.maximumNumberOfLines = 2
        toast.lineBreakMode = .byWordWrapping
        toast.textColor = .white
        toast.alignment = .center
        toast.wantsLayer = true
        toast.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.9).cgColor
        toast.layer?.cornerRadius = 9
        toast.layer?.masksToBounds = true
        toast.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
            toast.topAnchor.constraint(equalTo: surface.topAnchor, constant: 58 + chromeInset),
            toast.widthAnchor.constraint(equalTo: surface.widthAnchor, constant: -32),
            toast.heightAnchor.constraint(equalToConstant: 34)
        ])
        let hide = DispatchWorkItem { [weak self] in self?.toast.removeFromSuperview() }
        noticeTimeout = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: hide)
    }
    @objc func reload() {
        reconnectWork?.cancel()
        reconnectAttempts = 0
        retryLibrary()
    }
    func retryLibrary() {
        if web.url == nil { web.load(URLRequest(url: URL(string: "https://music.yandex.ru/")!)) }
        else { web.reload() }
    }
    func recoverLibrary() {
        guard !selfTest else { return }
        reconnectWork?.cancel()
        guard reconnectAttempts < 2 else { notice("Нет соединения. ⌘R — повторить"); return }
        reconnectAttempts += 1
        notice("Восстанавливаю соединение…")
        let work = DispatchWorkItem { [weak self] in self?.retryLibrary() }
        reconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (reconnectAttempts == 1 ? 1 : 4), execute: work)
    }
    func finishSource(cancel: Bool = false) {
        sourceTimeout?.cancel()
        pendingSource = nil
        sourceSwitch.loading = nil
        if cancel {
            cancelOnLoad = web.isLoading
            web.evaluateJavaScript("window.__moyaMusic?.cancelSource(); null", completionHandler: nil)
        }
        sourceSwitch.showSelection(confirmedSource == "wave" ? 0 : 1)
    }
    @objc func sourceSwitchChanged(_ sender: SourceSwitch) {
        let source = sender.selectedSegment == 0 ? "wave" : "likes"
        if pendingSource != nil {
            finishSource(cancel: true)
            notice("Переключение отменено")
            return
        }
        cancelOnLoad = false
        sender.showSelection(sender.selectedSegment)
        sender.loading = sender.selectedSegment
        pendingSource = source
        let timeout = DispatchWorkItem { [weak self] in
            self?.finishSource(cancel: true)
            self?.notice("Источник недоступен. Попробуйте ещё раз")
        }
        sourceTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
        command(source)
    }
    @objc func togglePlay() {
        if showingLast {
            guard pendingSource == nil else { return }
            if let track = savedTrack, let id = track.id, !id.isEmpty, id.allSatisfy({ $0.isNumber }) {
                if resumeRequest != nil { cancelResume(); return }
                userRequestedPlayback()
                resumeRequest = track
                notice("Загружаю сохранённый трек…")
                resumeSavedTrack()
                DispatchQueue.main.asyncAfter(deadline: .now()+30) { [weak self] in
                    guard let self, self.resumeRequest?.id == id else { return }
                    self.cancelResume()
                    self.notice("Не удалось продолжить. Выберите трек")
                }
                return
            }
            sourceSwitch.showSelection(confirmedSource == "likes" ? 1 : 0)
            sourceSwitchChanged(sourceSwitch)
        } else { command("toggle") }
    }
    func cancelResume() {
        resumeRequest = nil
        web.evaluateJavaScript("window.__moyaMusic?.silence(); null", completionHandler: nil)
    }
    func resumeSavedTrack() {
        guard let id = resumeRequest?.id, !playbackLocked else { return }
        web.callAsyncJavaScript("return await window.__moyaQueue?.resumeSaved(id)",
            arguments: ["id":id], in: nil, in: .page) { [weak self] result in
            guard let self, self.resumeRequest?.id == id else { return }
            if case .success(let value) = result, let action = value as? String, action != "unavailable" { return }
            if !self.web.isLoading {
                self.resumeRequest = nil
                self.notice("Трек пока недоступен. Повторите попытку")
            }
        }
    }
    @objc func next() { command("nexttrack") }
    @objc func previous() { command("previoustrack") }
    @objc func like() { command("like") }
    @objc func dislike() { command("dislike") }
    @objc func toggleRepeat() { command("repeat") }
    @objc func seek() {
        let value = progress.doubleValue
        syncClock(value, rate: clockRate)
        command("seekto", value: value)
    }
    @objc func toggleShuffle() { command("shuffle") }
    func selectQueueTrack(_ track: QueueTrack) {
        recovery = nil
        resumeRequest = nil
        showingLast = false
        userRequestedPlayback()
        guard !track.id.isEmpty else { notice("Трек недоступен"); return }
        web.callAsyncJavaScript(
            "window.__moyaMusic?.allowPlayback(); return await window.__moyaQueue?.select(t.id,t.index,t.url)",
            arguments: ["t": ["id": track.id, "index": track.index, "url": MusicService.trackPageURL(track.url)?.path ?? ""] as [String: Any]],
            in: nil, in: .page
        ) { [weak self] result in
            guard let self else { return }
            if case .success(let value) = result, let action = value as? String, action != "unavailable" {
                if action != "navigating" { self.web.evaluateJavaScript("window.__moyaQueue?.sync(); null", completionHandler: nil) }
            } else { self.notice("Не удалось включить трек") }
        }
    }

    func command(_ action: String, value: Double = 0) {
        recovery = nil
        if ["play","toggle","nexttrack","previoustrack","wave","likes"].contains(action) {
            userRequestedPlayback()
            resumeRequest = nil
            showingLast = false
        }
        let safeValue = value.isFinite ? value : 0
        let script = """
            (() => {
              window.__moyaMusic?.command('\(action)', \(safeValue)).then(result => {
                window.webkit.messageHandlers.music.postMessage({commandResult: result});
              }).catch(() => window.webkit.messageHandlers.music.postMessage({commandResult:'unavailable'}));
              return true;
            })()
            """
        web.evaluateJavaScript(script) { _, error in
            if error != nil {
                if self.pendingSource != nil { self.finishSource(cancel: true) }
                self.notice("Не удалось выполнить действие")
            }
        }
    }

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.protocol == "https",
            [0, 443].contains(message.frameInfo.securityOrigin.port),
            let host = message.frameInfo.securityOrigin.host as String?,
            MusicService.hosts.contains(host),
            let data = message.body as? [String: Any]
        else { return }
        if let history = data["queueHistory"] as? [[String: Any]] {
            if !selfTest {
                UserDefaults.standard.set(MusicService.sanitizeHistory(history), forKey: "queueHistory")
            }
            return
        }
        if let gesture = data["playGesture"] as? String {
            if gesture == sessionEpoch { userRequestedPlayback() }
            return
        }
        if data["timerEnded"] != nil { if sleepMode == -1 { finishSleep() }; return }
        if let position = data["clock"] as? Double {
            syncClock(position, rate: data["rate"] as? Double ?? 1)
            return
        }
        if let batch = data["queueBatch"] as? [[String: Any]], let offset = data["offset"] as? Int {
            if offset == 0 { queueBatch.removeAll(keepingCapacity: true) }
            if queueBatch.count == offset { queueBatch.append(contentsOf: batch) }
            return
        }
        if let index = data["queueIndex"] as? Int { activeQueue.markCurrent(index); return }
        if data["queueError"] != nil { activeQueue.showError(); notice("Очередь недоступна"); return }
        if var snapshot = data["queueSnapshot"] as? [String: Any] {
            defer { queueBatch = [] }
            guard let count = snapshot["total"] as? Int, count == 0 || count == queueBatch.count else {
                activeQueue.showError()
                return
            }
            snapshot["tracks"] = count == 0 ? [] : queueBatch
            applyQueue(snapshot)
            return
        }
        if data["queuePlayReady"] as? Bool == true {
            guard !playbackLocked else { return }
            web.evaluateJavaScript(
                "window.__moyaQueue?.startPendingTrack(true); null", completionHandler: nil)
            return
        }
        if data["startSource"] as? Bool == true {
            guard !playbackLocked, pendingSource != nil else { return }
            web.evaluateJavaScript(
                "window.__moyaMusic?.startPendingSource(true); null", completionHandler: nil)
            return
        }
        if data["trackFailed"] as? Bool == true { resumeRequest = nil; notice("Трек недоступен"); return }
        if let source = data["sourceReady"] as? String {
            guard source == pendingSource else { return }
            confirmedSource = source
            finishSource()
            return
        }
        if data["sourceFailed"] as? Bool == true {
            finishSource()
            notice("Откройте библиотеку и нажмите «Слушать»")
            return
        }
        if data["commandResult"] as? String == "unavailable" {
            if pendingSource != nil { finishSource(cancel: true) }
            notice("Действие недоступно. Откройте библиотеку")
            return
        }
        if data["commandResult"] != nil { return }
        update(data)
    }
    func update(_ data: [String: Any]) {
        let ready = data["ready"] as? Bool ?? false
        if showingLast && !ready { return }
        if showingLast && savedTrack?.id != nil && pendingSource == nil && resumeRequest == nil
            && data["playing"] as? Bool != true { return }
        if let requested = resumeRequest {
            guard data["trackID"] as? String == requested.id,
                  data["playing"] as? Bool == true, (data["duration"] as? Double ?? 0) > 0 else { return }
            resumeRequest = nil
            toast.removeFromSuperview()
            confirmedSource = requested.source
            recovery = (requested.id ?? "", requested.title, requested.artist, requested.position,
                        Date().addingTimeInterval(10))
        }
        if showingLast {
            showingLast = false
            artworkURL = "pending"
        }
        currentID = data["trackID"] as? String ?? ""
        if titleLabel.linkEnabled != ready {
            titleLabel.linkEnabled = ready
            if let panel = soundPopover.contentViewController as? SoundPanel {
                panel.timer.menu?.item(withTag: -1)?.isEnabled = ready || sleepMode == -1
            }
            mini.invalidateCursorRects(for: titleLabel)
        }
        if ready {
            titleLabel.stringValue = data["title"] as? String ?? ""
            artistLabel.stringValue = data["artist"] as? String ?? ""
            artistLabel.toolTip = artistLabel.stringValue
            titleLabel.toolTip = titleLabel.stringValue + " · Открыть в Яндекс Музыке"
            if !selfTest && !UserDefaults.standard.bool(forKey: "hasPlayed") {
                UserDefaults.standard.set(true, forKey: "hasPlayed")
            }
        }
        if let source = data["source"] as? String, ["wave", "likes"].contains(source) {
            if pendingSource == nil {
                confirmedSource = source
                sourceSwitch.showSelection(source == "wave" ? 0 : 1, animated: !selfTest)
            }
        }
        playing = !playbackLocked && (data["playing"] as? Bool ?? false)
        playButton.playing = playing
        if queueWatching {
            activeQueue.updatePlayback(title: titleLabel.stringValue, artist: artistLabel.stringValue, playing: playing)
        }
        playButton.setAccessibilityLabel(playing ? "Пауза" : "Воспроизвести")
        likeButton.isEnabled = data["canLike"] as? Bool ?? false
        dislikeButton.isEnabled = data["canDislike"] as? Bool ?? false
        let liked = data["liked"] as? Bool ?? false
        let disliked = data["disliked"] as? Bool ?? false
        likeButton.image = IconLibrary.image(liked ? "heart-filled" : "heart", size: 20)
        dislikeButton.image = IconLibrary.image(disliked ? "unlike-filled" : "unlike", size: 20)
        likeButton.selected = liked
        dislikeButton.selected = disliked
        shuffleButton.isEnabled = data["canShuffle"] as? Bool ?? false
        shuffleButton.selected = data["shuffle"] as? Bool ?? false
        shuffleButton.toolTip =
            shuffleButton.isEnabled
            ? (shuffleButton.selected ? "Случайный порядок включён" : "Случайный порядок выключен")
            : "Волна сама подбирает порядок треков"
        repeatButton.isEnabled = data["canRepeat"] as? Bool ?? false
        let repeatMode = data["repeat"] as? String ?? "off"
        repeatButton.image = IconLibrary.image(repeatMode == "one" ? "repeat-one" : "repeat", size: 16)
        repeatButton.selected = repeatMode != "off"
        repeatButton.toolTip =
            repeatMode == "one"
            ? "Повтор одного трека" : repeatMode == "all" ? "Повтор всех треков" : "Повтор выключен"
        repeatButton.setAccessibilityLabel(repeatButton.toolTip!)
        duration = data["duration"] as? Double ?? 0
        let position = data["position"] as? Double ?? 0
        if duration > 0 {
            if let saved = recovery, ready, !currentID.isEmpty {
                recovery = nil
                if saved.deadline > Date(), saved.id == currentID, saved.title == titleLabel.stringValue,
                    saved.artist == artistLabel.stringValue {
                    web.callAsyncJavaScript(
                        "return window.__moyaMusic?.restorePosition(id, title, artist, seconds)",
                        arguments: ["id": saved.id, "title": saved.title, "artist": saved.artist,
                                    "seconds": saved.position], in: nil, in: .page,
                        completionHandler: nil)
                }
            }
            progress.maxValue = duration
            syncClock(position, rate: data["rate"] as? Double ?? 1)
            durationLabel.stringValue = formatTime(duration)
        } else {
            progress.doubleValue = 0
            timeLabel.stringValue = "0:00"
            durationLabel.stringValue = "0:00"
        }
        progress.isEnabled = duration > 0
        refreshClockTimer()
        let url = data["artwork"] as? String ?? ""
        if url != artworkURL { loadArtwork(url) }
        saveTrack(force: true)
        statusItem.button?.toolTip =
            ready ? "\(titleLabel.stringValue) — \(artistLabel.stringValue)" : "Моя музыка"
    }
    func syncClock(_ position: Double, rate: Double) {
        guard position.isFinite, rate.isFinite else { return }
        clockPosition = min(duration, max(0, position))
        clockRate = rate
        clockStamp = ProcessInfo.processInfo.systemUptime
        saveTrack()
        renderClock()
        refreshClockTimer()
        if clockTimer != nil { progress.interpolate(rate: rate) }
    }
    func refreshClockTimer() {
        guard playing, duration > 0, clockRate > 0, !queueOverlay,
              mini.occlusionState.contains(.visible), !selfTest else {
            progress.stopMotion()
            clockTimer?.invalidate()
            clockTimer = nil
            return
        }
        guard clockTimer == nil else { return }
        let interval = 0.5
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.renderClock(updateSlider: false)
        }
        timer.tolerance = interval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }
    func renderClock(updateSlider: Bool = true) {
        guard duration > 0, progress.cell?.isHighlighted != true else { return }
        let elapsed = playing ? min(4.5, ProcessInfo.processInfo.systemUptime - clockStamp) : 0
        let value = min(duration, max(0, clockPosition + elapsed * clockRate))
        if updateSlider || !progress.interpolating { progress.doubleValue = value }
        let text = formatTime(value)
        if timeLabel.stringValue != text { timeLabel.stringValue = text }
    }
    func formatTime(_ value: Double) -> String {
        let seconds = value.isFinite ? max(0, Int(value)) : 0
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    func setArtworkImage(_ image: NSImage?, animated: Bool) {
        for artwork in [cover, compactArtwork] {
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.35
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                artwork.layer?.add(fade, forKey: "artworkFade")
            }
            artwork.image = image
        }
    }
    func loadArtwork(_ string: String) {
        artworkGeneration += 1
        let generation = artworkGeneration
        artworkTask?.cancel()
        artworkURL = string
        if let hit = artworkCache.object(forKey: string as NSString) {
            setArtworkImage(hit.image, animated: true)
            setAmbient(hit.ambient)
            return
        }
        guard let url = URL(string: string), url.scheme == "https" else {
            setArtworkImage(nil, animated: false)
            setAmbient(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.artworkGeneration == generation, self.artworkTask != nil else { return }
            self.setArtworkImage(nil, animated: false)
            self.setAmbient(nil)
        }
        requestArtwork(url, generation: generation, attempt: 0)
    }

    func requestArtwork(_ url: URL, generation: Int, attempt: Int) {
        guard generation == artworkGeneration else { return }
        artworkTask = artworkSession.dataTask(with: url) { [weak self] data, response, error in
            guard let self, (error as? URLError)?.code != .cancelled else { return }
            let art: Artwork? = data.flatMap { bytes in
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let image = NSImage(data: bytes), image.isValid else { return nil }
                return Artwork(image, self.makeAmbient(bytes))
            }
            DispatchQueue.main.async {
                guard self.artworkGeneration == generation else { return }
                if let art {
                    self.artworkTask = nil
                    if let data { self.saveCover(data, url: self.artworkURL) }
                    self.artworkCache.countLimit = 12
                    self.artworkCache.totalCostLimit = 32 * 1024 * 1024
                    let rep = art.image.representations.first
                    let cost = (rep?.pixelsWide ?? 512) * (rep?.pixelsHigh ?? 512) * 4
                    self.artworkCache.setObject(art, forKey: self.artworkURL as NSString, cost: cost)
                    self.setArtworkImage(art.image, animated: true)
                    self.setAmbient(art.ambient)
                } else if attempt < 2 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 1 : 3)) {
                        self.requestArtwork(url, generation: generation, attempt: attempt + 1)
                    }
                } else {
                    self.artworkTask = nil
                    self.setArtworkImage(nil, animated: false)
                    self.setAmbient(nil)
                }
            }
        }
        artworkTask?.resume()
    }

    func makeAmbient(_ data: Data) -> CGImage? {
        guard let source = CIImage(data: data), source.extent.width > 0 else { return nil }
        let scale = 96 / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = small.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 19])
            .cropped(to: small.extent)
            .applyingFilter(
                "CIColorControls",
                parameters: [
                    kCIInputSaturationKey: 2.3, kCIInputBrightnessKey: -0.02, kCIInputContrastKey: 1.08,
                ])
        let exposed = blurred.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.8])
        return ambientContext.createCGImage(exposed, from: small.extent)
    }
    func setAmbient(_ image: CGImage?) {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.35
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ambientSpin.add(fade, forKey: "ambientFade")
        }
        ambientSpin.contents = image
        layoutAmbient()
        if image != nil && ambientSpin.animation(forKey: "ambientRotation") == nil
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        {
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = 0
            rotation.toValue = Double.pi * 2
            rotation.duration = 100
            rotation.repeatCount = .infinity
            rotation.timingFunction = CAMediaTimingFunction(name: .linear)
            rotation.isRemovedOnCompletion = false
            ambientSpin.add(rotation, forKey: "ambientRotation")
        }
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mini, sourceSwitch != nil else { return }
        let visible = window.occlusionState.contains(.visible) && !window.isMiniaturized
        titleLabel.refreshTicker()
        refreshClockTimer()
        if visible && ambientSpin.speed == 0 {
            let pause = ambientSpin.timeOffset
            ambientSpin.speed = 1
            ambientSpin.timeOffset = 0
            ambientSpin.beginTime = 0
            ambientSpin.beginTime = ambientSpin.convertTime(CACurrentMediaTime(), from: nil) - pause
        } else if !visible && ambientSpin.speed != 0 {
            let pause = ambientSpin.convertTime(CACurrentMediaTime(), from: nil)
            ambientSpin.speed = 0
            ambientSpin.timeOffset = pause
            soundPopover.close()
        }
        web.evaluateJavaScript("window.__moyaMusic?.setVisible(\(visible)); null", completionHandler: nil)
        watchQueue((queueOverlay && !settingsOpen) || dockedQueueVisible)
    }
    func layoutAmbient() {
        let bounds = ambientView.bounds
        let side = hypot(bounds.width, bounds.height) * 1.12
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientSpin.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        ambientSpin.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMini()
        return true
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === web else { return }
        if selfTest {
            completeSelfTest()
            return
        }
        reconnectWork?.cancel()
        let attempt = reconnectAttempts
        if attempt > 0 {
            installWebScripts(web.configuration.userContentController)
            let stable = DispatchWorkItem { [weak self] in self?.reconnectAttempts = 0 }
            reconnectWork = stable
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: stable)
        }
        if resumeRequest != nil { resumeSavedTrack() }
        if cancelOnLoad {
            webView.evaluateJavaScript("window.__moyaMusic?.cancelSource(); null", completionHandler: nil)
            cancelOnLoad = false
        }
        if !showingLast && !titleLabel.linkEnabled { artistLabel.stringValue = "Выбери музыку" }
        webView.evaluateJavaScript(
            "window.__moyaMusic?.setVolume(\(volume)); window.__moyaMusic?.untilEnd(\(sleepMode == -1)); window.__moyaMusic?.setVisible(\(mini.occlusionState.contains(.visible))); window.__moyaMusic?.startPendingSource(true); window.__moyaQueue?.watch(\(queueWatching ? "true" : "false")); null",
            completionHandler: nil)
    }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        guard webView === web else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain && [-1001,-1003,-1004,-1005,-1009].contains(failure.code) {
            recoverLibrary()
        } else { notice("Не удалось загрузить. ⌘R — повторить") }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === web else { return }
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web else { return }
        if !currentID.isEmpty && duration > 0 && clockPosition > 0 {
            recovery = (currentID, titleLabel.stringValue, artistLabel.stringValue, clockPosition,
                        Date().addingTimeInterval(30))
        }
        installWebScripts(web.configuration.userContentController)
        playing = false
        playButton.playing = false
        refreshClockTimer()
        recoverLibrary()
    }
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.uiDelegate = self
        popup.navigationDelegate = self
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Вход в Яндекс"
        window.contentView = popup
        window.isReleasedWhenClosed = false
        popupWindows.append(window)
        window.center()
        window.makeKeyAndOrderFront(nil)
        return popup
    }
    func webViewDidClose(_ webView: WKWebView) {
        for window in popupWindows where window.contentView === webView { window.close() }
        popupWindows.removeAll { $0.contentView === webView }
    }
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if MusicService.allowsNavigation(url, testing: selfTest) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

}

let app = NSApplication.shared
let delegate = MusicApp()
app.delegate = delegate
app.run()
