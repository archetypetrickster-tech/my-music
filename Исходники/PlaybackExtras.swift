import AppKit
import WebKit

final class SoundPanel: NSViewController {
    weak var owner: MusicApp?
    let level = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    let speaker = NSImageView()
    let percent = NSTextField(labelWithString: "100%")
    let timer = NSPopUpButton(frame: .zero, pullsDown: false)
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 252, height: 90))
        speaker.image = IconLibrary.image("volume", size: 18)
        speaker.contentTintColor = .white
        level.isContinuous = true
        level.trackFillColor = .yellow
        level.target = self
        level.action = #selector(change)
        level.setAccessibilityLabel("Громкость плеера")
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        percent.alignment = .right
        let sleep = NSTextField(labelWithString: "Таймер сна")
        sleep.font = .systemFont(ofSize: 12)
        sleep.textColor = .secondaryLabelColor
        timer.controlSize = .small
        timer.setAccessibilityLabel("Таймер сна")
        timer.target = self
        timer.action = #selector(chooseTimer)
        for (name, minutes) in [("Выключен",0),("15 минут",15),("30 минут",30),("45 минут",45),("1 час",60),("До конца трека",-1)] {
            timer.addItem(withTitle: name)
            timer.lastItem?.tag = minutes
        }
        for item: NSView in [speaker,level,percent,sleep,timer] { view.addSubview(item) }
        speaker.frame = NSRect(x: 14, y: 55, width: 19, height: 18)
        level.frame = NSRect(x: 40, y: 52, width: 154, height: 24)
        percent.frame = NSRect(x: 195, y: 54, width: 43, height: 18)
        sleep.frame = NSRect(x: 13, y: 15, width: 88, height: 18)
        timer.frame = NSRect(x: 99, y: 12, width: 141, height: 24)
    }
    func sync() {
        guard let owner else { return }
        speaker.image = owner.volumeButton.image
        level.doubleValue = owner.volume * 100
        percent.stringValue = "\(Int(level.doubleValue.rounded()))%"
        timer.selectItem(withTag: owner.sleepMode)
        timer.autoenablesItems = false
        timer.menu?.autoenablesItems = false
        timer.menu?.item(withTag: -1)?.isEnabled = owner.titleLabel.linkEnabled || owner.sleepMode == -1
        if let date = owner.sleepTimer?.fireDate, owner.sleepMode > 0 {
            timer.selectedItem?.title = "До " + DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short)
        }
    }
    @objc func change() {
        owner?.setVolume(level.doubleValue / 100)
        speaker.image = owner?.volumeButton.image
        percent.stringValue = "\(Int(level.doubleValue.rounded()))%"
    }
    @objc func chooseTimer() { owner?.setSleep(timer.selectedTag()) }
}

extension MusicApp: NSMenuDelegate, NSPopoverDelegate {
    func setupSound() {
        volumeButton = IconButton(frame: .zero)
        volumeButton.isBordered = false
        volumeButton.target = self
        volumeButton.action = #selector(toggleSound)
        volumeButton.translatesAutoresizingMaskIntoConstraints = false
        volumeButton.widthAnchor.constraint(equalToConstant: 32).isActive = true
        volumeButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        soundPopover.behavior = .transient
        soundPopover.delegate = self
        soundPopover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        refreshSoundIcon()
    }
    func refreshSoundIcon() {
        volumeButton.image = IconLibrary.image(volume == 0 ? "volume-off" : "volume", size: 18)
        volumeButton.selected = soundPopover.isShown || sleepMode != 0
        let label = "Громкость \(Int((volume * 100).rounded()))%" + (sleepMode == 0 ? "" : " · Таймер включён")
        volumeButton.toolTip = label
        volumeButton.setAccessibilityLabel(label)
    }
    @objc func toggleSound() {
        if soundPopover.isShown { soundPopover.close(); return }
        let panel = SoundPanel()
        panel.owner = self
        _ = panel.view
        panel.sync()
        soundPopover.contentViewController = panel
        let anchor = volumeButton.convert(volumeButton.bounds, to: surface)
        let half = panel.view.bounds.width / 2 + 10
        let center = min(max(half, anchor.midX), surface.bounds.width - half)
        let rect = NSRect(x: center - 1, y: anchor.minY, width: 2, height: anchor.height)
        soundPopover.show(relativeTo: rect, of: surface, preferredEdge: .maxY)
        volumeButton.selected = true
    }
    func popoverDidClose(_ notification: Notification) { volumeButton.selected = sleepMode != 0 }
    func setVolume(_ value: Double) {
        volume = min(1,max(0,value))
        refreshSoundIcon()
        guard !selfTest else { return }
        UserDefaults.standard.set(volume, forKey: "playerVolume")
        web.evaluateJavaScript("window.__moyaMusic?.setVolume(\(volume)); null", completionHandler: nil)
        rewriteScripts?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.installWebScripts(self.web.configuration.userContentController)
        }
        rewriteScripts = work
        DispatchQueue.main.asyncAfter(deadline: .now()+0.3, execute: work)
    }
    func setSleep(_ mode: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepMode = mode
        if mode > 0 {
            let timer = Timer(timeInterval: Double(mode)*60, repeats: false) { [weak self] _ in
                self?.finishSleep()
            }
            sleepTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        web.evaluateJavaScript("window.__moyaMusic?.untilEnd(\(mode == -1)); null", completionHandler: nil)
        refreshSoundIcon()
        if let panel = soundPopover.contentViewController as? SoundPanel {
            for (n,title) in [(15,"15 минут"),(30,"30 минут"),(45,"45 минут"),(60,"1 час")] {
                panel.timer.menu?.item(withTag: n)?.title = title
            }
            panel.sync()
        }
    }
    func finishSleep() {
        guard sleepMode != 0 else { return }
        setSleep(0)
        if pendingSource != nil { finishSource(cancel: true) }
        web.evaluateJavaScript("window.__moyaMusic?.silence(); window.__moyaMusic?.publish(); null", completionHandler: nil)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menu.removeAllItems()
        menu.autoenablesItems = false
        @discardableResult
        func item(_ name: String, _ symbol: String, _ action: Selector) -> NSMenuItem {
            let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
            entry.target = self
            let musicSymbols = ["pause.fill":"pause","play.fill":"play","backward.end.fill":"skip-back",
                                "forward.end.fill":"skip-forward","heart.fill":"heart-filled","heart":"heart",
                                "music.note.list":"playlist"]
            if let icon = musicSymbols[symbol] { entry.image = IconLibrary.image(icon, size: 16) }
            else { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            return entry
        }
        let header = item(String(titleLabel.stringValue.prefix(44)), "music.note", #selector(showMini))
        if let art = cover.image?.copy() as? NSImage {
            art.size = NSSize(width: 30, height: 30)
            header.image = art
        }
        if !artistLabel.stringValue.isEmpty {
            let artist = menu.addItem(withTitle: String(artistLabel.stringValue.prefix(44)), action: nil, keyEquivalent: "")
            artist.isEnabled = false
        }
        menu.addItem(.separator())
        item(playing ? "Пауза" : "Воспроизвести", playing ? "pause.fill" : "play.fill", #selector(togglePlay))
        item("Предыдущий трек","backward.end.fill",#selector(previous))
        item("Следующий трек","forward.end.fill",#selector(next))
        item(likeButton.selected ? "Убрать из любимых" : "Нравится",likeButton.selected ? "heart.fill" : "heart",#selector(like)).isEnabled = likeButton.isEnabled
        if sleepMode != 0 { item("Выключить таймер","moon",#selector(cancelSleep)) }
        menu.addItem(.separator())
        item("Показать плеер","macwindow",#selector(showMini))
        item("Библиотека","music.note.list",#selector(showLibrary))
        item("Настройки…","gearshape",#selector(menuSettings))
        menu.addItem(.separator())
        item("Завершить","power",#selector(NSApplication.terminate(_:))).target = NSApp
    }
    @objc func cancelSleep() { setSleep(0) }
    @objc func menuSettings() {
        showMini()
        if settingsOpen { return }
        if queueOverlay {
            closeQueueOverlay()
            DispatchQueue.main.asyncAfter(deadline: .now()+0.45) { [weak self] in self?.showConnectionSettings() }
        } else { showConnectionSettings() }
    }
}

extension MusicApp {
    struct LastTrack: Codable {
        let id: String?
        let title, artist, source, artwork: String
        let position, duration: Double
    }
    var cachedCover: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ru.ninesquares.moyamusic/last-cover.plist")
    }
    func saveTrack(force: Bool = false) {
        guard !selfTest, !liveTest, !showingLast, resumeRequest == nil, titleLabel.linkEnabled, !titleLabel.stringValue.isEmpty,
              duration.isFinite, duration > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastSaved > 10 else { return }
        lastSaved = now
        let track = LastTrack(id: currentID.isEmpty ? nil : currentID, title: titleLabel.stringValue, artist: artistLabel.stringValue,
            source: confirmedSource, artwork: artworkURL, position: clockPosition, duration: duration)
        if let data = try? JSONEncoder().encode(track) {
            UserDefaults.standard.set(data, forKey: "lastTrack")
        }
    }
    func applicationWillTerminate(_ notification: Notification) { saveTrack(force: true) }
    func saveCover(_ bytes: Data, url: String) {
        guard !selfTest, !liveTest, bytes.count <= 5_000_000 else { return }
        let file = cachedCover
        coverIO.async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try? PropertyListEncoder().encode([url:bytes])
            try? data?.write(to: file, options: .atomic)
        }
    }
    func showLastTrack() {
        guard !selfTest, !liveTest, let data = UserDefaults.standard.data(forKey: "lastTrack"),
              let track = try? JSONDecoder().decode(LastTrack.self, from: data) else { return }
        savedTrack = track
        showingLast = true
        titleLabel.stringValue = track.title
        artistLabel.stringValue = track.artist
        artistLabel.toolTip = track.artist
        titleLabel.toolTip = track.title
        confirmedSource = track.source
        sourceSwitch.showSelection(track.source == "likes" ? 1 : 0, animated: false)
        progress.maxValue = track.duration
        progress.doubleValue = track.position
        timeLabel.stringValue = formatTime(track.position)
        durationLabel.stringValue = formatTime(track.duration)
        let file = cachedCover
        coverIO.async {
            guard let data = try? Data(contentsOf: file),
                  let cache = try? PropertyListDecoder().decode([String:Data].self, from: data),
                  let bytes = cache[track.artwork], let image = NSImage(data: bytes) else { return }
            let ambient = self.makeAmbient(bytes)
            DispatchQueue.main.async {
                guard self.showingLast else { return }
                self.setArtworkImage(image, animated: false)
                self.setAmbient(ambient)
            }
        }
    }
}
