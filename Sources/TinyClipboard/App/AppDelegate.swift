import AppKit
import Combine
import Foundation
import TinyClipboardCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let activateNotificationName = Notification.Name("com.clipo.app.activate")
    private static let settingsNotificationName = Notification.Name("com.clipo.app.openSettings")

    private var statusItem: NSStatusItem?
    private var openMenuItem: NSMenuItem?
    private var areaScreenshotMenuItem: NSMenuItem?
    private var cleanWindowScreenshotMenuItem: NSMenuItem?
    private var delayedScreenshotMenuItem: NSMenuItem?
    private var scrollScreenshotMenuItem: NSMenuItem?
    private var horizontalScrollScreenshotMenuItem: NSMenuItem?
    private var recordScreenMenuItem: NSMenuItem?
    private var recordAreaMenuItem: NSMenuItem?
    private var recordGIFMenuItem: NSMenuItem?
    private var toggleDesktopIconsMenuItem: NSMenuItem?
    private var annotationHistoryMenuItem: NSMenuItem?
    private var uniformArrangeFloatsMenuItem: NSMenuItem?
    private var toggleOrbFloatsMenuItem: NSMenuItem?
    private var toggleFloatsVisMenuItem: NSMenuItem?
    private var disableClickThroughMenuItem: NSMenuItem?
    private var closeFloatsMenuItem: NSMenuItem?
    private var pasteQueueMenuItem: NSMenuItem?
    private var lanSyncMenuItem: NSMenuItem?
    private var sendFileToPhoneMenuItem: NSMenuItem?
    private var sendClipboardToPhoneMenuItem: NSMenuItem?
    private var pauseMenuItem: NSMenuItem?
    private var pause15mMenuItem: NSMenuItem?
    private var pause1hMenuItem: NSMenuItem?
    private var toggleHotkeysPauseMenuItem: NSMenuItem?
    private var diagnosticsMenuItem: NSMenuItem?
    private var settingsMenuItem: NSMenuItem?
    private var clearMenuItem: NSMenuItem?
    private var quitMenuItem: NSMenuItem?

    private var settings: AppSettings!
    private var database: DatabaseManager!
    private var imageStore: ImageStore!
    private var annotationHistoryStore: AnnotationHistoryStore!
    private var widgetSnapshotStore: WidgetSnapshotStore!
    private var monitor: ClipboardMonitor!
    private var pasteService: PasteService!
    private var hotkeyManager: HotkeyManager!
    private var launchAtLoginService: LaunchAtLoginService!
    private var store: ClipboardStore!
    private var panelController: PanelController!
    private var floatingCardManager: FloatingCardManager!
    private var screenshotCoordinator: ScreenshotCoordinator!
    private var recordingCoordinator: RecordingCoordinator!
    private var lanSyncServer: LanSyncServer!
    private var remoteIngestCoordinator: RemoteIngestCoordinator!
    private let settingsWindowController = SettingsWindowController()
    private var cancellables: Set<AnyCancellable> = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: if already running, ask the active instance to open its panel and exit.
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    Self.activateNotificationName,
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)

        guard setupCoreServices() else {
            NSApp.terminate(nil)
            return
        }

        setupPanel()
        setupStatusBar()
        setupHotkey()
        observeSettings()
        observeDistributedCommands()

        monitor.start()
        store.applyRetentionPolicyNow()
        if settings.lanSyncEnabled {
            lanSyncServer.start()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        DesktopIconHider.shared.showIcons()
        lanSyncServer?.stop()
        floatingCardManager?.closeAll()
        screenshotCoordinator?.cancelActiveCaptures()
        recordingCoordinator?.cancelRecording()
        monitor?.stop()
        hotkeyManager?.unregisterAll()
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let command = ClipoURLCommand.parse(url: url) else { continue }
            DiagnosticLog.shared.record("URL", "Handled \(url.absoluteString)")
            switch command {
            case .captureArea(let delay):
                screenshotCoordinator?.startAreaScreenshot(delaySeconds: delay)
            case .captureWindow:
                screenshotCoordinator?.startCleanWindowScreenshot()
            case .captureScroll(let horizontal):
                screenshotCoordinator?.startScrollScreenshot(direction: horizontal ? .horizontal : .vertical)
            case .recordScreen(let format, let delay):
                recordingCoordinator?.toggleFullScreenRecording(format: format, delaySeconds: delay)
            case .captureOCR:
                screenshotCoordinator?.startInstantScreenOCR()
            case .openHistory:
                panelController?.show()
            case .openSettings:
                openSettings()
            case .toggleDesktopIcons:
                _ = DesktopIconHider.shared.toggle()
                refreshLocalizedMenuTitles()
            case .toggleFloatingCards:
                floatingCardManager?.toggleAllVisibility()
            }
        }
    }

    // MARK: - Initialization

    private func setupCoreServices() -> Bool {
        do {
            let appSupport = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let dataDir = appSupport.appendingPathComponent("Clipo", isDirectory: true)
            let legacyDir = appSupport.appendingPathComponent("TinyClipboard", isDirectory: true)
            if !FileManager.default.fileExists(atPath: dataDir.path),
               FileManager.default.fileExists(atPath: legacyDir.path) {
                try? FileManager.default.moveItem(at: legacyDir, to: dataDir)
            }
            let dbURL = dataDir.appendingPathComponent("history.sqlite")

            self.settings = AppSettings()
            self.database = try DatabaseManager(databaseURL: dbURL)
            self.imageStore = try ImageStore(baseDirectory: dataDir)
            self.annotationHistoryStore = try AnnotationHistoryStore(baseDirectory: dataDir, maxEntries: 20)
            self.widgetSnapshotStore = WidgetSnapshotStore(
                snapshotURL: dataDir.appendingPathComponent("widget_snapshot.json")
            )
            self.pasteService = PasteService(imageStore: imageStore, settings: settings)
            self.monitor = ClipboardMonitor(
                database: database,
                imageStore: imageStore,
                settings: settings
            )
            self.hotkeyManager = HotkeyManager()
            self.launchAtLoginService = LaunchAtLoginService()
            self.store = ClipboardStore(
                settings: settings,
                database: database,
                imageStore: imageStore,
                pasteService: pasteService,
                widgetSnapshotStore: widgetSnapshotStore,
                annotationHistoryStore: annotationHistoryStore
            )
            self.floatingCardManager = FloatingCardManager(
                settings: settings,
                imageStore: imageStore
            )
            self.floatingCardManager.onCopyItem = { [weak self] item in
                self?.store.copyKeepOpen(item)
            }
            self.floatingCardManager.onDoubleClickItem = { [weak self] item in
                self?.store.pasteFromFloatingCard(item)
            }
            self.floatingCardManager.onDropFallbackItem = { [weak self] item, mouseLocation in
                self?.store.dropFallbackPasteFromFloatingCard(item, atMouseLocation: mouseLocation)
            }
            self.floatingCardManager.onExtractOCRItem = { [weak self] item in
                self?.store.extractTextOCR(for: item)
            }
            self.floatingCardManager.onCountChanged = { [weak self] _ in
                self?.refreshLocalizedMenuTitles()
            }

            self.screenshotCoordinator = ScreenshotCoordinator(
                settings: settings,
                database: database,
                imageStore: imageStore,
                store: store,
                monitor: monitor,
                floatingCardManager: floatingCardManager,
                annotationHistoryStore: annotationHistoryStore
            )
            self.recordingCoordinator = RecordingCoordinator(
                settings: settings,
                database: database,
                store: store,
                monitor: monitor,
                quickAccessController: screenshotCoordinator.quickAccessController
            )
            self.screenshotCoordinator.onStartRecording = { [weak self] appKitRect, format in
                self?.recordingCoordinator.startRecording(target: .area(appKitRect: appKitRect), format: format, delaySeconds: 0)
            }
            self.recordingCoordinator.onRecordingStateChanged = { [weak self] isRec, elapsed in
                guard let self, let button = self.statusItem?.button else { return }
                if isRec {
                    let total = max(0, Int(elapsed))
                    button.title = String(format: " %02d:%02d", total / 60, total % 60)
                    button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
                } else {
                    button.title = ""
                    button.image = self.makeStatusBarImage(paused: self.settings.isMonitoringPaused)
                }
            }
            DiagnosticLog.shared.record("App", "Clipo initialized (channel=\(BuildChannel.isAppStore ? "appstore" : "direct"))")

            settings.launchAtLogin = launchAtLoginService.isEnabled

            monitor.onItemCaptured = { [weak self] capturedItem in
                self?.store.ingestLiveItem(capturedItem)
                self?.remoteIngestCoordinator.handleLocalClipboardCaptured(capturedItem)
            }

            self.lanSyncServer = LanSyncServer(settings: settings)
            self.remoteIngestCoordinator = RemoteIngestCoordinator(
                settings: settings,
                database: database,
                imageStore: imageStore,
                pasteService: pasteService,
                store: store,
                monitor: monitor,
                hotkeyManager: hotkeyManager,
                server: lanSyncServer
            )

            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = L10n.string("alert.init_failed", language: AppLanguage.resolvedSystemLanguage)
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return false
        }
    }

    private func setupPanel() {
        let rootView = ClipboardView(store: store)
        let controller = PanelController(rootView: rootView)

        controller.onShow = { [weak self] in
            self?.store.prepareForShow()
        }
        controller.onKeyDown = { [weak self] event in
            self?.store.handleKeyDown(event) ?? false
        }

        store.onHidePanel = { [weak controller] restoreApp in
            controller?.hide(restorePreviousApp: restoreApp)
        }
        store.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        store.onFloatItem = { [weak self] item in
            guard let self else { return }
            self.floatingCardManager.float(item: item, avoidFrame: self.panelController.currentFrame)
        }
        store.onStartAreaScreenshot = { [weak self] in
            self?.screenshotCoordinator.startAreaScreenshot()
        }
        store.onStartScrollScreenshot = { [weak self] in
            self?.screenshotCoordinator.startScrollScreenshot()
        }
        store.onAnnotateImage = { [weak self] item in
            self?.screenshotCoordinator.editClipboardImage(item)
        }
        screenshotCoordinator.onHideMainPanel = { [weak controller] in
            controller?.hide(restorePreviousApp: false)
        }
        store.onSendItemToPhone = { [weak self] item in
            self?.remoteIngestCoordinator.pushClipboardItemToPhone(item, autoCopy: true, showHUD: true)
        }
        store.onSelfPasteboardWrite = { [weak self] changeCount in
            self?.monitor.markSelfWrite(changeCount: changeCount)
        }
        store.onWillDispatchAutoPaste = { [weak self] in
            self?.hotkeyManager.suppressTriggers(for: 0.35)
        }
        store.getPreviousApp = { [weak controller] in
            controller?.previousApp
        }

        self.panelController = controller
    }

    private func makeStatusBarImage(paused: Bool) -> NSImage? {
        if let url = Bundle.main.url(forResource: "MenuBarIcon@2x", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            img.size = NSSize(width: 24, height: 19)
            img.isTemplate = true
            return img
        }
        let symbol = paused ? "clipboard" : "doc.on.clipboard"
        let fallback = NSImage(systemSymbolName: symbol, accessibilityDescription: "Clipo")
        fallback?.isTemplate = true
        return fallback
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = makeStatusBarImage(paused: settings.isMonitoringPaused)
            button.appearsDisabled = settings.isMonitoringPaused
            button.toolTip = "Clipo (\(settings.hotkey.displayString))"
        }

        let menu = NSMenu()

        let openItem = NSMenuItem(title: "", action: #selector(togglePanelAction), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        self.openMenuItem = openItem

        menu.addItem(.separator())

        let shotItem = NSMenuItem(title: "", action: #selector(startAreaScreenshotAction), keyEquivalent: "")
        shotItem.target = self
        menu.addItem(shotItem)
        self.areaScreenshotMenuItem = shotItem

        let cleanWinItem = NSMenuItem(title: "", action: #selector(startCleanWindowScreenshotAction), keyEquivalent: "")
        cleanWinItem.target = self
        menu.addItem(cleanWinItem)
        self.cleanWindowScreenshotMenuItem = cleanWinItem

        let delayedShotItem = NSMenuItem(title: "", action: #selector(startDelayedScreenshotAction), keyEquivalent: "")
        delayedShotItem.target = self
        menu.addItem(delayedShotItem)
        self.delayedScreenshotMenuItem = delayedShotItem

        let scrollShotItem = NSMenuItem(title: "", action: #selector(startScrollScreenshotAction), keyEquivalent: "")
        scrollShotItem.target = self
        menu.addItem(scrollShotItem)
        self.scrollScreenshotMenuItem = scrollShotItem

        let hScrollShotItem = NSMenuItem(title: "", action: #selector(startHorizontalScrollScreenshotAction), keyEquivalent: "")
        hScrollShotItem.target = self
        menu.addItem(hScrollShotItem)
        self.horizontalScrollScreenshotMenuItem = hScrollShotItem

        let desktopIconsItem = NSMenuItem(title: "", action: #selector(toggleDesktopIconsAction), keyEquivalent: "")
        desktopIconsItem.target = self
        menu.addItem(desktopIconsItem)
        self.toggleDesktopIconsMenuItem = desktopIconsItem

        let annHistItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        annHistItem.submenu = NSMenu()
        menu.addItem(annHistItem)
        self.annotationHistoryMenuItem = annHistItem

        menu.addItem(.separator())

        let recMP4Item = NSMenuItem(title: "", action: #selector(toggleRecordScreenAction), keyEquivalent: "")
        recMP4Item.target = self
        menu.addItem(recMP4Item)
        self.recordScreenMenuItem = recMP4Item

        let recAreaItem = NSMenuItem(title: "", action: #selector(startAreaRecordingAction), keyEquivalent: "")
        recAreaItem.target = self
        menu.addItem(recAreaItem)
        self.recordAreaMenuItem = recAreaItem

        let recGIFItem = NSMenuItem(title: "", action: #selector(toggleRecordGIFAction), keyEquivalent: "")
        recGIFItem.target = self
        menu.addItem(recGIFItem)
        self.recordGIFMenuItem = recGIFItem

        menu.addItem(.separator())

        let pasteQueueItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        pasteQueueItem.submenu = NSMenu()
        pasteQueueItem.isHidden = true
        menu.addItem(pasteQueueItem)
        self.pasteQueueMenuItem = pasteQueueItem

        let uniformArrangeItem = NSMenuItem(title: "", action: #selector(uniformArrangeFloatsAction), keyEquivalent: "")
        uniformArrangeItem.target = self
        uniformArrangeItem.isHidden = true
        menu.addItem(uniformArrangeItem)
        self.uniformArrangeFloatsMenuItem = uniformArrangeItem

        let toggleOrbItem = NSMenuItem(title: "", action: #selector(toggleOrbFloatsAction), keyEquivalent: "")
        toggleOrbItem.target = self
        toggleOrbItem.isHidden = true
        menu.addItem(toggleOrbItem)
        self.toggleOrbFloatsMenuItem = toggleOrbItem

        let toggleVisItem = NSMenuItem(title: "", action: #selector(toggleFloatsVisibilityAction), keyEquivalent: "")
        toggleVisItem.target = self
        toggleVisItem.isHidden = true
        menu.addItem(toggleVisItem)
        self.toggleFloatsVisMenuItem = toggleVisItem

        let disableCTItem = NSMenuItem(title: "", action: #selector(disableClickThroughAllAction), keyEquivalent: "")
        disableCTItem.target = self
        disableCTItem.isHidden = true
        menu.addItem(disableCTItem)
        self.disableClickThroughMenuItem = disableCTItem

        let closeFloatsItem = NSMenuItem(title: "", action: #selector(closeAllFloatsAction), keyEquivalent: "")
        closeFloatsItem.target = self
        closeFloatsItem.isHidden = true
        menu.addItem(closeFloatsItem)
        self.closeFloatsMenuItem = closeFloatsItem

        let pauseItem = NSMenuItem(title: "", action: #selector(togglePauseAction), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)
        self.pauseMenuItem = pauseItem

        let pause15mItem = NSMenuItem(title: "", action: #selector(pause15mAction), keyEquivalent: "")
        pause15mItem.target = self
        menu.addItem(pause15mItem)
        self.pause15mMenuItem = pause15mItem

        let pause1hItem = NSMenuItem(title: "", action: #selector(pause1hAction), keyEquivalent: "")
        pause1hItem.target = self
        menu.addItem(pause1hItem)
        self.pause1hMenuItem = pause1hItem

        let hkPauseItem = NSMenuItem(title: "", action: #selector(toggleHotkeysPauseAction), keyEquivalent: "")
        hkPauseItem.target = self
        menu.addItem(hkPauseItem)
        self.toggleHotkeysPauseMenuItem = hkPauseItem

        menu.addItem(.separator())

        let lanSyncItem = NSMenuItem(title: "", action: #selector(toggleLanSyncAction), keyEquivalent: "")
        lanSyncItem.target = self
        menu.addItem(lanSyncItem)
        self.lanSyncMenuItem = lanSyncItem

        let sendClipItem = NSMenuItem(title: "", action: #selector(sendCurrentClipboardToPhoneAction), keyEquivalent: "")
        sendClipItem.target = self
        sendClipItem.isHidden = true
        menu.addItem(sendClipItem)
        self.sendClipboardToPhoneMenuItem = sendClipItem

        let sendFileItem = NSMenuItem(title: "", action: #selector(sendFilesToPhoneAction), keyEquivalent: "")
        sendFileItem.target = self
        sendFileItem.isHidden = true
        menu.addItem(sendFileItem)
        self.sendFileToPhoneMenuItem = sendFileItem

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "", action: #selector(openSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        self.settingsMenuItem = settingsItem

        let diagItem = NSMenuItem(title: "", action: #selector(exportDiagnosticsAction), keyEquivalent: "")
        diagItem.target = self
        menu.addItem(diagItem)
        self.diagnosticsMenuItem = diagItem

        let clearItem = NSMenuItem(title: "", action: #selector(clearUnpinnedAction), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
        self.clearMenuItem = clearItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        self.quitMenuItem = quitItem

        menu.delegate = self
        item.menu = menu
        self.statusItem = item
        refreshLocalizedMenuTitles()
    }

    public func menuWillOpen(_ menu: NSMenu) {
        _ = settings.checkAndRefreshPauseState()
        refreshLocalizedMenuTitles()
    }

    private func applyAppearance(_ appearance: AppAppearance) {
        switch appearance {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func refreshLocalizedMenuTitles() {
        let lang = settings.resolvedLanguage
        openMenuItem?.title = L10n.format("menu.open", language: lang, settings.hotkey.displayString)
        areaScreenshotMenuItem?.title = L10n.format("menu.screenshot_with_key", language: lang, settings.screenshotHotkey.displayString)
        cleanWindowScreenshotMenuItem?.title = L10n.string("menu.clean_window_screenshot", language: lang)
        delayedScreenshotMenuItem?.title = L10n.format("menu.area_screenshot_delayed", language: lang, 3)
        scrollScreenshotMenuItem?.title = L10n.format("menu.scroll_screenshot_with_key", language: lang, settings.scrollScreenshotHotkey.displayString)
        horizontalScrollScreenshotMenuItem?.title = L10n.string("menu.horizontal_scroll_screenshot", language: lang)
        recordScreenMenuItem?.title = (recordingCoordinator?.isRecording == true)
            ? L10n.string("menu.stop_recording", language: lang)
            : L10n.format("menu.record_screen_with_key", language: lang, settings.recordingHotkey.displayString)
        recordAreaMenuItem?.title = L10n.string("menu.record_area", language: lang)
        recordAreaMenuItem?.isHidden = (recordingCoordinator?.isRecording == true)
        recordGIFMenuItem?.title = L10n.string("menu.record_gif", language: lang)
        recordGIFMenuItem?.isHidden = (recordingCoordinator?.isRecording == true)
        toggleDesktopIconsMenuItem?.title = L10n.string(DesktopIconHider.shared.isHidden ? "menu.show_desktop_icons" : "menu.hide_desktop_icons", language: lang)
        rebuildAnnotationHistorySubmenu(lang: lang)
        rebuildPasteQueueSubmenu(lang: lang)
        let floatCount = floatingCardManager?.openCount ?? 0
        let collapsed = floatingCardManager?.isCollapsedToOrb ?? false
        uniformArrangeFloatsMenuItem?.title = L10n.string("menu.uniform_arrange_floats", language: lang)
        uniformArrangeFloatsMenuItem?.isHidden = (floatCount == 0 || collapsed)
        toggleOrbFloatsMenuItem?.title = collapsed
            ? L10n.format("menu.restore_floats", language: lang, floatCount)
            : L10n.string("menu.minimize_floats", language: lang)
        toggleOrbFloatsMenuItem?.isHidden = (floatCount == 0)
        toggleFloatsVisMenuItem?.title = L10n.format("menu.toggle_floats_visibility", language: lang, settings.floatingCardHideHotkey.displayString)
        toggleFloatsVisMenuItem?.isHidden = (floatCount == 0)
        disableClickThroughMenuItem?.title = L10n.string("card.click_through_off", language: lang)
        disableClickThroughMenuItem?.isHidden = !(floatingCardManager?.hasClickThroughCards ?? false)
        closeFloatsMenuItem?.title = L10n.format("menu.close_floats", language: lang, floatCount)
        closeFloatsMenuItem?.isHidden = (floatCount == 0)
        pauseMenuItem?.title = L10n.string(
            settings.isMonitoringPaused ? "menu.resume" : "menu.pause",
            language: lang
        )
        pause15mMenuItem?.title = L10n.string("menu.pause_15m", language: lang)
        pause15mMenuItem?.isHidden = settings.isMonitoringPaused
        pause1hMenuItem?.title = L10n.string("menu.pause_1h", language: lang)
        pause1hMenuItem?.isHidden = settings.isMonitoringPaused
        toggleHotkeysPauseMenuItem?.title = L10n.format(
            settings.hotkeysTemporarilyPaused ? "menu.hotkeys_paused" : "menu.hotkeys_active",
            language: lang,
            settings.hotkeyPauseToggle.displayString
        )
        diagnosticsMenuItem?.title = L10n.string("menu.export_diagnostics", language: lang)
        if settings.lanSyncEnabled {
            let onlineCount = lanSyncServer?.connectedDevices.count ?? 0
            lanSyncMenuItem?.title = onlineCount > 0
                ? L10n.format("menu.lan_sync_on_clients", language: lang, onlineCount)
                : L10n.string("menu.lan_sync_on", language: lang)
        } else {
            lanSyncMenuItem?.title = L10n.string("menu.lan_sync_off", language: lang)
        }
        sendClipboardToPhoneMenuItem?.title = L10n.string("menu.send_clipboard_to_phone", language: lang)
        sendClipboardToPhoneMenuItem?.isHidden = !settings.lanSyncEnabled
        sendFileToPhoneMenuItem?.title = L10n.string("menu.send_file_to_phone", language: lang)
        sendFileToPhoneMenuItem?.isHidden = !settings.lanSyncEnabled
        settingsMenuItem?.title = L10n.string("menu.settings", language: lang)
        clearMenuItem?.title = L10n.string("menu.clear_unpinned", language: lang)
        quitMenuItem?.title = L10n.string("menu.quit", language: lang)
        statusItem?.button?.toolTip = "Clipo (\(settings.hotkey.displayString))"
        settingsWindowController.updateTitle(for: lang)
    }

    private func setupHotkey() {
        hotkeyManager.onTrigger = { [weak self] in
            self?.panelController.toggle()
        }
        _ = hotkeyManager.register(settings.hotkey)
        _ = hotkeyManager.registerAction(.areaScreenshot, config: settings.screenshotHotkey) { [weak self] in
            self?.screenshotCoordinator.startAreaScreenshot()
        }
        _ = hotkeyManager.registerAction(.scrollScreenshot, config: settings.scrollScreenshotHotkey) { [weak self] in
            self?.screenshotCoordinator.startScrollScreenshot()
        }
        _ = hotkeyManager.registerAction(.screenRecord, config: settings.recordingHotkey) { [weak self] in
            self?.recordingCoordinator.toggleFullScreenRecording(format: .mp4)
        }
        _ = hotkeyManager.registerAction(.toggleFloatingCards, config: settings.floatingCardHideHotkey) { [weak self] in
            self?.floatingCardManager.toggleAllVisibility()
        }
        _ = hotkeyManager.registerAction(.toggleHotkeysPause, config: settings.hotkeyPauseToggle) { [weak self] in
            self?.toggleHotkeysPauseAction()
        }
    }

    private func observeSettings() {
        settings.$isMonitoringPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] paused in
                guard let self else { return }
                self.refreshLocalizedMenuTitles()
                if let button = self.statusItem?.button {
                    button.image = self.makeStatusBarImage(paused: paused)
                    button.appearsDisabled = paused
                }
            }
            .store(in: &cancellables)

        settings.$hotkey
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        settings.$screenshotHotkey
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        settings.$scrollScreenshotHotkey
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        settings.$language
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        settings.$appearance
            .receive(on: DispatchQueue.main)
            .sink { [weak self] appearance in
                self?.applyAppearance(appearance)
            }
            .store(in: &cancellables)

        settings.$lanSyncEnabled
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.lanSyncServer.start()
                } else {
                    self.lanSyncServer.stop()
                }
                self.refreshLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        lanSyncServer.$connectedDevices
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshLocalizedMenuTitles()
            }
            .store(in: &cancellables)
    }

    private func observeDistributedCommands() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            self,
            selector: #selector(handleExternalActivate),
            name: Self.activateNotificationName,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleExternalOpenSettings),
            name: Self.settingsNotificationName,
            object: nil
        )
    }

    @objc private func handleExternalActivate() {
        Task { @MainActor [weak self] in
            self?.panelController.show()
        }
    }

    @objc private func handleExternalOpenSettings() {
        Task { @MainActor [weak self] in
            self?.openSettings()
        }
    }

    // MARK: - Actions

    @objc private func togglePanelAction() {
        panelController.toggle()
    }

    @objc private func startAreaScreenshotAction() {
        screenshotCoordinator.startAreaScreenshot()
    }

    @objc private func startCleanWindowScreenshotAction() {
        screenshotCoordinator.startCleanWindowScreenshot()
    }

    @objc private func startDelayedScreenshotAction() {
        screenshotCoordinator.startAreaScreenshot(delaySeconds: 3)
    }

    @objc private func startScrollScreenshotAction() {
        screenshotCoordinator.startScrollScreenshot(direction: .vertical)
    }

    @objc private func startHorizontalScrollScreenshotAction() {
        screenshotCoordinator.startScrollScreenshot(direction: .horizontal)
    }

    @objc private func toggleDesktopIconsAction() {
        _ = DesktopIconHider.shared.toggle()
        refreshLocalizedMenuTitles()
    }

    @objc private func toggleFloatsVisibilityAction() {
        floatingCardManager.toggleAllVisibility()
    }

    @objc private func disableClickThroughAllAction() {
        floatingCardManager.disableClickThroughForAll()
    }

    @objc private func pause15mAction() {
        settings.pauseCapture(for: 900)
    }

    @objc private func pause1hAction() {
        settings.pauseCapture(for: 3600)
    }

    @objc private func toggleHotkeysPauseAction() {
        settings.hotkeysTemporarilyPaused.toggle()
        hotkeyManager.isTemporarilyPaused = settings.hotkeysTemporarilyPaused
        refreshLocalizedMenuTitles()
    }

    @objc private func exportDiagnosticsAction() {
        let report = store.buildDiagnosticsReport()
        guard let data = try? report.toJSONData() else { return }
        NSApp.activate(ignoringOtherApps: true)
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.json]
        savePanel.nameFieldStringValue = "Clipo-Diagnostics-\(Int(Date().timeIntervalSince1970)).json"
        savePanel.canCreateDirectories = true
        if savePanel.runModal() == .OK, let dest = savePanel.url {
            try? data.write(to: dest, options: .atomic)
        }
    }

    @objc private func openAnnotationHistoryAction(_ sender: NSMenuItem) {
        guard let idStr = sender.representedObject as? String,
              let id = UUID(uuidString: idStr),
              let entry = annotationHistoryStore?.listEntries().first(where: { $0.id == id }) else { return }
        screenshotCoordinator.openAnnotationHistoryEntry(entry)
    }

    @objc private func pasteNextQueueAction() {
        store.pasteNextFromQueue()
    }

    @objc private func clearQueueAction() {
        store.clearPasteQueue()
    }

    private func rebuildAnnotationHistorySubmenu(lang: ResolvedLanguage) {
        guard let menuItem = annotationHistoryMenuItem, let submenu = menuItem.submenu else { return }
        menuItem.title = L10n.string("menu.annotation_history", language: lang)
        submenu.removeAllItems()
        let entries = annotationHistoryStore?.listEntries() ?? []
        if entries.isEmpty {
            let empty = NSMenuItem(title: L10n.string("menu.annotation_history_empty", language: lang), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
            return
        }
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        for entry in entries.prefix(10) {
            let item = NSMenuItem(
                title: "\(entry.title) (\(entry.annotations.count) · \(df.string(from: entry.updatedAt)))",
                action: #selector(openAnnotationHistoryAction(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = entry.id.uuidString
            submenu.addItem(item)
        }
    }

    private func rebuildPasteQueueSubmenu(lang: ResolvedLanguage) {
        guard let menuItem = pasteQueueMenuItem, let submenu = menuItem.submenu else { return }
        let count = store?.pasteQueue.count ?? 0
        menuItem.isHidden = (count == 0)
        guard count > 0 else { return }
        menuItem.title = L10n.format("menu.paste_queue", language: lang, count)
        submenu.removeAllItems()
        let nextItem = NSMenuItem(title: L10n.string("menu.paste_queue_next", language: lang), action: #selector(pasteNextQueueAction), keyEquivalent: "")
        nextItem.target = self
        submenu.addItem(nextItem)
        let clearItem = NSMenuItem(title: L10n.string("menu.paste_queue_clear", language: lang), action: #selector(clearQueueAction), keyEquivalent: "")
        clearItem.target = self
        submenu.addItem(clearItem)
    }

    @objc private func uniformArrangeFloatsAction() {
        floatingCardManager.uniformAndArrangeAll()
    }

    @objc private func toggleOrbFloatsAction() {
        if floatingCardManager.isCollapsedToOrb {
            floatingCardManager.restoreAllFromOrb(snapStack: false)
        } else {
            floatingCardManager.minimizeAllToOrb()
        }
    }

    @objc private func closeAllFloatsAction() {
        floatingCardManager.closeAll()
    }

    @objc private func togglePauseAction() {
        settings.isMonitoringPaused.toggle()
    }

    @objc private func toggleLanSyncAction() {
        settings.lanSyncEnabled.toggle()
    }

    @objc private func sendCurrentClipboardToPhoneAction() {
        // 1. If the live macOS pasteboard currently holds Finder-copied file URLs, push them directly!
        let pbFiles = (NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL])?.filter { $0.isFileURL } ?? []
        if !pbFiles.isEmpty {
            for url in pbFiles {
                remoteIngestCoordinator.pushFileURLToPhone(url, showHUD: true)
            }
            return
        }
        // 2. Otherwise pick the genuinely most-recent clipboard item (not a pinned older item!)
        if let latest = store.items.max(by: { $0.lastUsedAt < $1.lastUsedAt }) {
            remoteIngestCoordinator.pushClipboardItemToPhone(latest, autoCopy: true, showHUD: true)
            return
        }
        if let raw = NSPasteboard.general.string(forType: .string), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let item = ClipboardItem(
                contentHash: ContentHasher.sha256(string: raw, prefix: "text"),
                type: ContentHasher.isWebURL(raw) ? .link : .text,
                textContent: raw,
                sourceApp: "Mac",
                byteSize: raw.utf8.count
            )
            remoteIngestCoordinator.pushClipboardItemToPhone(item, autoCopy: true, showHUD: true)
        }
    }

    @objc private func sendFilesToPhoneAction() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = L10n.string("menu.send_file_to_phone_title", language: settings.resolvedLanguage)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                remoteIngestCoordinator.pushFileURLToPhone(url, showHUD: true)
            }
        }
    }

    @objc private func openSettingsAction() {
        openSettings()
    }

    @objc private func clearUnpinnedAction() {
        store.clearHistory(keepPinned: true)
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    @objc private func toggleRecordScreenAction() {
        recordingCoordinator?.toggleFullScreenRecording(format: .mp4)
    }

    @objc private func startAreaRecordingAction() {
        screenshotCoordinator?.startAreaRecording()
    }

    @objc private func toggleRecordGIFAction() {
        recordingCoordinator?.toggleFullScreenRecording(format: .gif)
    }

    private func openSettings() {
        settingsWindowController.show(
            store: store,
            settings: settings,
            lanSyncServer: lanSyncServer,
            onHotkeyChanged: { [weak self] newConfig in
                self?.hotkeyManager.register(newConfig) ?? false
            },
            onHotkeyRecordingChanged: { [weak self] isRecording in
                guard let self else { return }
                if isRecording {
                    self.hotkeyManager.unregisterAll()
                } else {
                    self.setupHotkey()
                }
            },
            onScreenshotHotkeyChanged: { [weak self] newConfig in
                guard let self else { return false }
                return self.hotkeyManager.registerAction(.areaScreenshot, config: newConfig) { [weak self] in
                    self?.screenshotCoordinator.startAreaScreenshot()
                }
            },
            onScrollScreenshotHotkeyChanged: { [weak self] newConfig in
                guard let self else { return false }
                return self.hotkeyManager.registerAction(.scrollScreenshot, config: newConfig) { [weak self] in
                    self?.screenshotCoordinator.startScrollScreenshot()
                }
            },
            onRecordHotkeyChanged: { [weak self] newConfig in
                guard let self else { return false }
                return self.hotkeyManager.registerAction(.screenRecord, config: newConfig) { [weak self] in
                    self?.recordingCoordinator.toggleFullScreenRecording(format: .mp4)
                }
            },
            onLaunchAtLoginChanged: { [weak self] enabled in
                self?.launchAtLoginService.setEnabled(enabled)
            },
            onUniformAllFloats: { [weak self] in
                self?.floatingCardManager.uniformAllCardsToPreset()
            },
            onArrangeAllFloats: { [weak self] in
                self?.floatingCardManager.arrangeAllCards(uniformSize: nil)
            }
        )
    }
}
