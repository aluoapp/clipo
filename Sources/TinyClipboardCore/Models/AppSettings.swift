import Foundation

public enum BuildChannel {
    #if APP_STORE
    public static let isAppStore = true
    #else
    public static let isAppStore = false
    #endif

    public static var displayName: String {
        displayName(in: .zhHans)
    }

    public static func displayName(in language: ResolvedLanguage) -> String {
        L10n.string(isAppStore ? "build.appstore" : "build.direct", language: language)
    }
}

public enum AppAppearance: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }
}

public enum PasteActionMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case pasteDirectly
    case copyOnly

    public var id: String { rawValue }

    public var title: String {
        title(in: .zhHans)
    }

    public func title(in language: ResolvedLanguage) -> String {
        L10n.string(self == .pasteDirectly ? "paste.direct" : "paste.copy_only", language: language)
    }

    public var shortActionLabel: String {
        shortActionLabel(in: .zhHans)
    }

    public func shortActionLabel(in language: ResolvedLanguage) -> String {
        L10n.string(self == .pasteDirectly ? "paste.short.direct" : "paste.short.copy", language: language)
    }
}

public struct HotkeyConfig: Codable, Equatable, Sendable {
    // Carbon modifier mask values (from <Carbon/HIToolbox/Events.h>)
    public static let cmdMask: UInt32 = 0x0100      // cmdKey
    public static let shiftMask: UInt32 = 0x0200    // shiftKey
    public static let optionMask: UInt32 = 0x0800   // optionKey
    public static let controlMask: UInt32 = 0x1000  // controlKey

    /// Default shortcut: Option + V (kVK_ANSI_V = 9)
    public static let `default` = HotkeyConfig(keyCode: 9, carbonModifiers: optionMask)

    public static let presets: [(label: String, config: HotkeyConfig)] = [
        ("⌥ V", HotkeyConfig(keyCode: 9, carbonModifiers: optionMask)),
        ("⌘ ⇧ V", HotkeyConfig(keyCode: 9, carbonModifiers: cmdMask | shiftMask)),
        ("⌃ ⌥ V", HotkeyConfig(keyCode: 9, carbonModifiers: controlMask | optionMask))
    ]

    /// Default screenshot shortcut: Option + A (kVK_ANSI_A = 0)
    public static let defaultFloatingCardHide = HotkeyConfig(keyCode: 4, carbonModifiers: controlMask | optionMask) // ⌃⌥H
    public static let defaultHotkeyPauseToggle = HotkeyConfig(keyCode: 35, carbonModifiers: controlMask | optionMask) // ⌃⌥P

    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public var isReservedSystemShortcut: Bool {
        // Reject bare Cmd + core macOS editing/system keys (Cmd+V would loop with auto-paste!)
        guard carbonModifiers == Self.cmdMask else { return false }
        let forbiddenKeyCodes: Set<UInt32> = [
            0,  // Cmd+A (Select All)
            1,  // Cmd+S (Save)
            3,  // Cmd+F (Find)
            4,  // Cmd+H (Hide)
            6,  // Cmd+Z (Undo)
            7,  // Cmd+X (Cut)
            8,  // Cmd+C (Copy)
            9,  // Cmd+V (Paste)
            12, // Cmd+Q (Quit)
            13, // Cmd+W (Close)
            46, // Cmd+M (Minimize)
            48  // Cmd+Tab (App Switcher)
        ]
        return forbiddenKeyCodes.contains(keyCode)
    }

    public var displayString: String {
        var parts: [String] = []
        if carbonModifiers & Self.controlMask != 0 { parts.append("⌃") }
        if carbonModifiers & Self.optionMask != 0 { parts.append("⌥") }
        if carbonModifiers & Self.shiftMask != 0 { parts.append("⇧") }
        if carbonModifiers & Self.cmdMask != 0 { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    public static func keyName(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L",
            38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "N", 46: "M", 47: ".", 49: "Space", 50: "`"
        ]
        return map[keyCode] ?? "Key(\(keyCode))"
    }
}

public final class AppSettings: ObservableObject {
    public static let defaultIgnoredBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.apple.keychainaccess",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.dashlane.Dashlane"
    ]

    private enum Keys {
        static let language = "tc.language"
        static let appearance = "tc.appearance"
        static let pasteActionMode = "tc.pasteActionMode"
        static let maxHistoryCount = "tc.maxHistoryCount"
        static let retentionDays = "tc.retentionDays"
        static let ignoredBundleIDs = "tc.ignoredBundleIDs"
        static let hotkeyKeyCode = "tc.hotkeyKeyCode"
        static let hotkeyModifiers = "tc.hotkeyModifiers"
        static let plainTextByDefault = "tc.plainTextByDefault"
        static let singleClickToPaste = "tc.singleClickToPaste"
        static let isMonitoringPaused = "tc.isMonitoringPaused"
        static let launchAtLogin = "tc.launchAtLogin"
        static let floatingCardPalette = "tc.floatingCardPalette"
        static let floatingCardSizePreset = "tc.floatingCardSizePreset"
        static let lanSyncEnabled = "tc.lanSync.enabled"
        static let lanSyncPort = "tc.lanSync.port"
        static let lanSyncToken = "tc.lanSync.token"
        static let lanSyncDeviceId = "tc.lanSync.deviceId"
        static let lanSyncTextAction = "tc.lanSync.textAction"
        static let lanSyncImageAction = "tc.lanSync.imageAction"
        static let lanSyncAllowAutoEnter = "tc.lanSync.allowAutoEnter"
        static let lanSyncShowHUD = "tc.lanSync.showHUD"
        static let lanSyncSaveDirectoryPath = "tc.lanSync.saveDirectoryPath"
        static let lanSyncSaveDirectoryBookmark = "tc.lanSync.saveDirectoryBookmark"
        static let lanSyncSaveImagesToFolder = "tc.lanSync.saveImagesToFolder"
        static let lanSyncAllowPhoneBrowseHistory = "tc.lanSync.allowPhoneBrowseHistory"
        static let lanSyncAutoPushMacCopies = "tc.lanSync.autoPushMacCopies"
        static let screenshotHotkeyKeyCode = "tc.screenshot.hotkeyKeyCode"
        static let screenshotHotkeyModifiers = "tc.screenshot.hotkeyModifiers"
        static let scrollScreenshotHotkeyKeyCode = "tc.screenshot.scrollHotkeyKeyCode"
        static let scrollScreenshotHotkeyModifiers = "tc.screenshot.scrollHotkeyModifiers"
        static let screenshotPlaySound = "tc.screenshot.playSound"
        static let screenshotShowMagnifier = "tc.screenshot.showMagnifier"
        static let screenshotAutoCopyToClipboard = "tc.screenshot.autoCopy"
        static let screenshotAutoSaveEnabled = "tc.screenshot.autoSaveEnabled"
        static let screenshotSaveDirectories = "tc.screenshot.saveDirectories"
        static let skipsUniversalClipboard = "tc.skipsUniversalClipboard"
        static let capturePausedUntil = "tc.capturePausedUntil"
        static let floatingCardHideHotkeyKeyCode = "tc.floatingCard.hideHotkeyKeyCode"
        static let floatingCardHideHotkeyModifiers = "tc.floatingCard.hideHotkeyModifiers"
        static let hotkeyPauseToggleKeyCode = "tc.hotkeyPauseToggle.keyCode"
        static let hotkeyPauseToggleModifiers = "tc.hotkeyPauseToggle.modifiers"
        static let customTags = "tc.customTags"
        static let screenshotDelaySeconds = "tc.screenshot.delaySeconds"
        static let screenshotExportFormat = "tc.screenshot.exportFormat"
        static let screenshotExportQuality = "tc.screenshot.exportQuality"
        static let screenshotQuickAccessEnabled = "tc.screenshot.quickAccessEnabled"
        static let screenshotQuickAccessAutoDismissSeconds = "tc.screenshot.quickAccessAutoDismissSeconds"
        static let screenshotFilenameTemplate = "tc.screenshot.filenameTemplate"
        static let screenshotBackgroundSettings = "tc.screenshot.backgroundSettings"
        static let annotationPresets = "tc.screenshot.annotationPresets"
        static let annotationToolLocked = "tc.screenshot.annotationToolLocked"
        static let screenshotCleanWindowIncludeShadow = "tc.screenshot.cleanWindowIncludeShadow"
        static let recordingHotkeyKeyCode = "tc.recording.hotkeyKeyCode"
        static let recordingHotkeyModifiers = "tc.recording.hotkeyModifiers"
        static let recordingFPS = "tc.recording.fps"
        static let recordingCaptureSystemAudio = "tc.recording.captureSystemAudio"
        static let recordingCaptureMicrophone = "tc.recording.captureMicrophone"
        static let recordingCountdownSeconds = "tc.recording.countdownSeconds"
        static let recordingHideDesktopIcons = "tc.recording.hideDesktopIcons"
        static let recordingStudioSettings = "tc.recording.studioSettings"
    }

    public enum ScreenshotExportFormat: String, CaseIterable, Codable, Identifiable, Sendable {
        case png
        case heic
        case jpeg

        public var id: String { rawValue }

        public var fileExtension: String {
            switch self {
            case .png: return "png"
            case .heic: return "heic"
            case .jpeg: return "jpg"
            }
        }

        public var displayName: String {
            switch self {
            case .png: return "PNG"
            case .heic: return "HEIC"
            case .jpeg: return "JPEG"
            }
        }
    }

    private let defaults: UserDefaults

    @Published public var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: Keys.language) }
    }

    @Published public var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    @Published public var pasteActionMode: PasteActionMode {
        didSet {
            let effective = BuildChannel.isAppStore ? .copyOnly : pasteActionMode
            defaults.set(effective.rawValue, forKey: Keys.pasteActionMode)
        }
    }

    @Published public var maxHistoryCount: Int {
        didSet { defaults.set(maxHistoryCount, forKey: Keys.maxHistoryCount) }
    }

    /// 0 means keep forever (bounded only by maxHistoryCount).
    @Published public var retentionDays: Int {
        didSet { defaults.set(retentionDays, forKey: Keys.retentionDays) }
    }

    @Published public var ignoredBundleIDs: [String] {
        didSet { defaults.set(ignoredBundleIDs, forKey: Keys.ignoredBundleIDs) }
    }

    @Published public var hotkey: HotkeyConfig {
        didSet {
            defaults.set(Int(hotkey.keyCode), forKey: Keys.hotkeyKeyCode)
            defaults.set(Int(hotkey.carbonModifiers), forKey: Keys.hotkeyModifiers)
        }
    }

    @Published public var plainTextByDefault: Bool {
        didSet { defaults.set(plainTextByDefault, forKey: Keys.plainTextByDefault) }
    }

    @Published public var singleClickToPaste: Bool {
        didSet { defaults.set(singleClickToPaste, forKey: Keys.singleClickToPaste) }
    }

    @Published public var isMonitoringPaused: Bool {
        didSet {
            defaults.set(isMonitoringPaused, forKey: Keys.isMonitoringPaused)
            if !isMonitoringPaused && capturePausedUntil != nil {
                capturePausedUntil = nil
            }
        }
    }

    /// Optional deadline for timed pause. Nil means indefinite (or not paused).
    @Published public var capturePausedUntil: Date? {
        didSet {
            if let date = capturePausedUntil {
                defaults.set(date.timeIntervalSince1970, forKey: Keys.capturePausedUntil)
            } else {
                defaults.removeObject(forKey: Keys.capturePausedUntil)
            }
        }
    }

    @Published public var skipsUniversalClipboard: Bool {
        didSet { defaults.set(skipsUniversalClipboard, forKey: Keys.skipsUniversalClipboard) }
    }

    @Published public var floatingCardHideHotkey: HotkeyConfig {
        didSet {
            defaults.set(Int(floatingCardHideHotkey.keyCode), forKey: Keys.floatingCardHideHotkeyKeyCode)
            defaults.set(Int(floatingCardHideHotkey.carbonModifiers), forKey: Keys.floatingCardHideHotkeyModifiers)
        }
    }

    @Published public var hotkeyPauseToggle: HotkeyConfig {
        didSet {
            defaults.set(Int(hotkeyPauseToggle.keyCode), forKey: Keys.hotkeyPauseToggleKeyCode)
            defaults.set(Int(hotkeyPauseToggle.carbonModifiers), forKey: Keys.hotkeyPauseToggleModifiers)
        }
    }

    @Published public var hotkeysTemporarilyPaused: Bool = false

    @Published public var customTags: [String] {
        didSet { defaults.set(customTags, forKey: Keys.customTags) }
    }

    @Published public var screenshotDelaySeconds: Int {
        didSet { defaults.set(max(0, min(10, screenshotDelaySeconds)), forKey: Keys.screenshotDelaySeconds) }
    }

    @Published public var screenshotExportFormat: ScreenshotExportFormat {
        didSet { defaults.set(screenshotExportFormat.rawValue, forKey: Keys.screenshotExportFormat) }
    }

    @Published public var screenshotExportQuality: Double {
        didSet { defaults.set(min(1.0, max(0.3, screenshotExportQuality)), forKey: Keys.screenshotExportQuality) }
    }

    @Published public var screenshotQuickAccessEnabled: Bool {
        didSet { defaults.set(screenshotQuickAccessEnabled, forKey: Keys.screenshotQuickAccessEnabled) }
    }

    @Published public var screenshotQuickAccessAutoDismissSeconds: Int {
        didSet { defaults.set(max(0, min(60, screenshotQuickAccessAutoDismissSeconds)), forKey: Keys.screenshotQuickAccessAutoDismissSeconds) }
    }

    @Published public var screenshotFilenameTemplate: String {
        didSet { defaults.set(screenshotFilenameTemplate, forKey: Keys.screenshotFilenameTemplate) }
    }

    @Published public var screenshotBackgroundSettings: ScreenshotBackgroundSettings {
        didSet {
            if let data = try? JSONEncoder().encode(screenshotBackgroundSettings) {
                defaults.set(data, forKey: Keys.screenshotBackgroundSettings)
            }
        }
    }

    @Published public var annotationPresets: [AnnotationPreset] {
        didSet {
            if let data = try? JSONEncoder().encode(annotationPresets) {
                defaults.set(data, forKey: Keys.annotationPresets)
            }
        }
    }

    @Published public var annotationToolLocked: Bool {
        didSet { defaults.set(annotationToolLocked, forKey: Keys.annotationToolLocked) }
    }

    @Published public var screenshotCleanWindowIncludeShadow: Bool {
        didSet { defaults.set(screenshotCleanWindowIncludeShadow, forKey: Keys.screenshotCleanWindowIncludeShadow) }
    }

    @Published public var recordingHotkey: HotkeyConfig {
        didSet {
            defaults.set(Int(recordingHotkey.keyCode), forKey: Keys.recordingHotkeyKeyCode)
            defaults.set(Int(recordingHotkey.carbonModifiers), forKey: Keys.recordingHotkeyModifiers)
        }
    }

    @Published public var recordingFPS: Int {
        didSet { defaults.set(max(15, min(60, recordingFPS)), forKey: Keys.recordingFPS) }
    }

    @Published public var recordingCaptureSystemAudio: Bool {
        didSet { defaults.set(recordingCaptureSystemAudio, forKey: Keys.recordingCaptureSystemAudio) }
    }

    @Published public var recordingCaptureMicrophone: Bool {
        didSet { defaults.set(recordingCaptureMicrophone, forKey: Keys.recordingCaptureMicrophone) }
    }

    @Published public var recordingCountdownSeconds: Int {
        didSet { defaults.set(max(0, min(10, recordingCountdownSeconds)), forKey: Keys.recordingCountdownSeconds) }
    }

    @Published public var recordingHideDesktopIcons: Bool {
        didSet { defaults.set(recordingHideDesktopIcons, forKey: Keys.recordingHideDesktopIcons) }
    }

    @Published public var recordingStudioSettings: RecordingStudioSettings {
        didSet {
            if let data = try? JSONEncoder().encode(recordingStudioSettings) {
                defaults.set(data, forKey: Keys.recordingStudioSettings)
            }
        }
    }

    @Published public var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Keys.launchAtLogin) }
    }

    @Published public var floatingCardPalette: FloatingCardPalette {
        didSet { defaults.set(floatingCardPalette.rawValue, forKey: Keys.floatingCardPalette) }
    }

    @Published public var floatingCardSizePreset: FloatingCardSizePreset {
        didSet { defaults.set(floatingCardSizePreset.rawValue, forKey: Keys.floatingCardSizePreset) }
    }

    @Published public var lanSyncEnabled: Bool {
        didSet { defaults.set(lanSyncEnabled, forKey: Keys.lanSyncEnabled) }
    }

    @Published public var lanSyncPort: Int {
        didSet { defaults.set(lanSyncPort, forKey: Keys.lanSyncPort) }
    }

    @Published public var lanSyncToken: String {
        didSet { defaults.set(lanSyncToken, forKey: Keys.lanSyncToken) }
    }

    public let lanSyncDeviceId: String

    @Published public var lanSyncTextAction: RemoteReceiveAction {
        didSet {
            let effective = (BuildChannel.isAppStore && lanSyncTextAction == .pasteDirectly) ? .copyOnly : lanSyncTextAction
            defaults.set(effective.rawValue, forKey: Keys.lanSyncTextAction)
        }
    }

    @Published public var lanSyncImageAction: RemoteReceiveAction {
        didSet {
            let effective = (BuildChannel.isAppStore && lanSyncImageAction == .pasteDirectly) ? .copyOnly : lanSyncImageAction
            defaults.set(effective.rawValue, forKey: Keys.lanSyncImageAction)
        }
    }

    @Published public var lanSyncAllowAutoEnter: Bool {
        didSet {
            let effective = BuildChannel.isAppStore ? false : lanSyncAllowAutoEnter
            defaults.set(effective, forKey: Keys.lanSyncAllowAutoEnter)
        }
    }

    @Published public var lanSyncShowHUD: Bool {
        didSet { defaults.set(lanSyncShowHUD, forKey: Keys.lanSyncShowHUD) }
    }

    /// Empty string means use `defaultLanSyncSaveDirectoryURL` (e.g. ~/Downloads/Clipo).
    @Published public var lanSyncSaveDirectoryPath: String {
        didSet { defaults.set(lanSyncSaveDirectoryPath, forKey: Keys.lanSyncSaveDirectoryPath) }
    }

    public var lanSyncSaveDirectoryBookmark: Data? {
        didSet {
            if let data = lanSyncSaveDirectoryBookmark {
                defaults.set(data, forKey: Keys.lanSyncSaveDirectoryBookmark)
            } else {
                defaults.removeObject(forKey: Keys.lanSyncSaveDirectoryBookmark)
            }
        }
    }

    @Published public var lanSyncSaveImagesToFolder: Bool {
        didSet { defaults.set(lanSyncSaveImagesToFolder, forKey: Keys.lanSyncSaveImagesToFolder) }
    }

    @Published public var lanSyncAllowPhoneBrowseHistory: Bool {
        didSet { defaults.set(lanSyncAllowPhoneBrowseHistory, forKey: Keys.lanSyncAllowPhoneBrowseHistory) }
    }

    @Published public var lanSyncAutoPushMacCopies: Bool {
        didSet { defaults.set(lanSyncAutoPushMacCopies, forKey: Keys.lanSyncAutoPushMacCopies) }
    }

    @Published public var screenshotHotkey: HotkeyConfig {
        didSet {
            defaults.set(Int(screenshotHotkey.keyCode), forKey: Keys.screenshotHotkeyKeyCode)
            defaults.set(Int(screenshotHotkey.carbonModifiers), forKey: Keys.screenshotHotkeyModifiers)
        }
    }

    @Published public var scrollScreenshotHotkey: HotkeyConfig {
        didSet {
            defaults.set(Int(scrollScreenshotHotkey.keyCode), forKey: Keys.scrollScreenshotHotkeyKeyCode)
            defaults.set(Int(scrollScreenshotHotkey.carbonModifiers), forKey: Keys.scrollScreenshotHotkeyModifiers)
        }
    }

    @Published public var screenshotPlaySound: Bool {
        didSet { defaults.set(screenshotPlaySound, forKey: Keys.screenshotPlaySound) }
    }

    @Published public var screenshotShowMagnifier: Bool {
        didSet { defaults.set(screenshotShowMagnifier, forKey: Keys.screenshotShowMagnifier) }
    }

    @Published public var screenshotAutoCopyToClipboard: Bool {
        didSet { defaults.set(screenshotAutoCopyToClipboard, forKey: Keys.screenshotAutoCopyToClipboard) }
    }

    @Published public var screenshotAutoSaveEnabled: Bool {
        didSet { defaults.set(screenshotAutoSaveEnabled, forKey: Keys.screenshotAutoSaveEnabled) }
    }

    /// Custom target folders where completed screenshots are automatically saved.
    /// When empty, `defaultScreenshotSaveDirectoryURL` is used.
    @Published public var screenshotSaveDirectories: [ScreenshotSaveDirectory] {
        didSet {
            if let data = try? JSONEncoder().encode(screenshotSaveDirectories) {
                defaults.set(data, forKey: Keys.screenshotSaveDirectories)
            } else {
                defaults.removeObject(forKey: Keys.screenshotSaveDirectories)
            }
        }
    }

    public var resolvedLanguage: ResolvedLanguage {
        language.resolved
    }

    public var effectivePasteMode: PasteActionMode {
        BuildChannel.isAppStore ? .copyOnly : pasteActionMode
    }

    public var effectiveLanSyncTextAction: RemoteReceiveAction {
        if BuildChannel.isAppStore && lanSyncTextAction == .pasteDirectly {
            return .copyOnly
        }
        return lanSyncTextAction
    }

    public var effectiveLanSyncImageAction: RemoteReceiveAction {
        if BuildChannel.isAppStore && lanSyncImageAction == .pasteDirectly {
            return .copyOnly
        }
        return lanSyncImageAction
    }

    public var effectiveLanSyncAllowAutoEnter: Bool {
        BuildChannel.isAppStore ? false : lanSyncAllowAutoEnter
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let rawLang = defaults.string(forKey: Keys.language),
           let parsed = AppLanguage(rawValue: rawLang) {
            self.language = parsed
        } else {
            self.language = .system
        }

        if let rawAppearance = defaults.string(forKey: Keys.appearance),
           let parsedAppearance = AppAppearance(rawValue: rawAppearance) {
            self.appearance = parsedAppearance
        } else {
            self.appearance = .system
        }

        if BuildChannel.isAppStore {
            self.pasteActionMode = .copyOnly
        } else if let raw = defaults.string(forKey: Keys.pasteActionMode),
                  let mode = PasteActionMode(rawValue: raw) {
            self.pasteActionMode = mode
        } else {
            self.pasteActionMode = .pasteDirectly
        }

        let storedMax = defaults.integer(forKey: Keys.maxHistoryCount)
        self.maxHistoryCount = storedMax > 0 ? storedMax : 500

        if defaults.object(forKey: Keys.retentionDays) != nil {
            self.retentionDays = max(0, defaults.integer(forKey: Keys.retentionDays))
        } else {
            self.retentionDays = 30
        }

        if let storedIgnored = defaults.stringArray(forKey: Keys.ignoredBundleIDs) {
            self.ignoredBundleIDs = storedIgnored
        } else {
            self.ignoredBundleIDs = Self.defaultIgnoredBundleIDs
        }

        if defaults.object(forKey: Keys.hotkeyKeyCode) != nil,
           defaults.object(forKey: Keys.hotkeyModifiers) != nil {
            let code = UInt32(max(0, defaults.integer(forKey: Keys.hotkeyKeyCode)))
            let mods = UInt32(max(0, defaults.integer(forKey: Keys.hotkeyModifiers)))
            let candidate = HotkeyConfig(keyCode: code, carbonModifiers: mods)
            if mods == 0 || candidate.isReservedSystemShortcut {
                self.hotkey = .default
                defaults.set(Int(HotkeyConfig.default.keyCode), forKey: Keys.hotkeyKeyCode)
                defaults.set(Int(HotkeyConfig.default.carbonModifiers), forKey: Keys.hotkeyModifiers)
            } else {
                self.hotkey = candidate
            }
        } else {
            self.hotkey = .default
        }

        self.plainTextByDefault = defaults.bool(forKey: Keys.plainTextByDefault)
        self.singleClickToPaste = defaults.bool(forKey: Keys.singleClickToPaste)
        self.isMonitoringPaused = defaults.bool(forKey: Keys.isMonitoringPaused)
        if defaults.object(forKey: Keys.capturePausedUntil) != nil {
            let ts = defaults.double(forKey: Keys.capturePausedUntil)
            let deadline = Date(timeIntervalSince1970: ts)
            if deadline > Date() {
                self.capturePausedUntil = deadline
                self.isMonitoringPaused = true
            } else {
                self.capturePausedUntil = nil
                self.isMonitoringPaused = false
                defaults.removeObject(forKey: Keys.capturePausedUntil)
            }
        } else {
            self.capturePausedUntil = nil
        }
        self.skipsUniversalClipboard = defaults.bool(forKey: Keys.skipsUniversalClipboard)

        if defaults.object(forKey: Keys.floatingCardHideHotkeyKeyCode) != nil,
           defaults.object(forKey: Keys.floatingCardHideHotkeyModifiers) != nil {
            let code = UInt32(max(0, defaults.integer(forKey: Keys.floatingCardHideHotkeyKeyCode)))
            let mods = UInt32(max(0, defaults.integer(forKey: Keys.floatingCardHideHotkeyModifiers)))
            let candidate = HotkeyConfig(keyCode: code, carbonModifiers: mods)
            self.floatingCardHideHotkey = (mods == 0 || candidate.isReservedSystemShortcut) ? .defaultFloatingCardHide : candidate
        } else {
            self.floatingCardHideHotkey = .defaultFloatingCardHide
        }

        if defaults.object(forKey: Keys.hotkeyPauseToggleKeyCode) != nil,
           defaults.object(forKey: Keys.hotkeyPauseToggleModifiers) != nil {
            let code = UInt32(max(0, defaults.integer(forKey: Keys.hotkeyPauseToggleKeyCode)))
            let mods = UInt32(max(0, defaults.integer(forKey: Keys.hotkeyPauseToggleModifiers)))
            let candidate = HotkeyConfig(keyCode: code, carbonModifiers: mods)
            self.hotkeyPauseToggle = (mods == 0 || candidate.isReservedSystemShortcut) ? .defaultHotkeyPauseToggle : candidate
        } else {
            self.hotkeyPauseToggle = .defaultHotkeyPauseToggle
        }

        if let storedTags = defaults.stringArray(forKey: Keys.customTags) {
            self.customTags = storedTags
        } else {
            self.customTags = []
        }

        self.screenshotDelaySeconds = max(0, min(10, defaults.integer(forKey: Keys.screenshotDelaySeconds)))
        if let rawFmt = defaults.string(forKey: Keys.screenshotExportFormat),
           let fmt = ScreenshotExportFormat(rawValue: rawFmt) {
            self.screenshotExportFormat = fmt
        } else {
            self.screenshotExportFormat = .png
        }
        if defaults.object(forKey: Keys.screenshotExportQuality) != nil {
            self.screenshotExportQuality = min(1.0, max(0.3, defaults.double(forKey: Keys.screenshotExportQuality)))
        } else {
            self.screenshotExportQuality = 0.88
        }
        if defaults.object(forKey: Keys.screenshotQuickAccessEnabled) != nil {
            self.screenshotQuickAccessEnabled = defaults.bool(forKey: Keys.screenshotQuickAccessEnabled)
        } else {
            self.screenshotQuickAccessEnabled = true
        }
        if defaults.object(forKey: Keys.screenshotQuickAccessAutoDismissSeconds) != nil {
            self.screenshotQuickAccessAutoDismissSeconds = max(0, min(60, defaults.integer(forKey: Keys.screenshotQuickAccessAutoDismissSeconds)))
        } else {
            self.screenshotQuickAccessAutoDismissSeconds = 8
        }
        if let rawTemplate = defaults.string(forKey: Keys.screenshotFilenameTemplate), !rawTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.screenshotFilenameTemplate = rawTemplate
        } else {
            self.screenshotFilenameTemplate = FilenameTemplateEngine.defaultTemplate
        }
        if let bgData = defaults.data(forKey: Keys.screenshotBackgroundSettings),
           let decodedBg = try? JSONDecoder().decode(ScreenshotBackgroundSettings.self, from: bgData) {
            self.screenshotBackgroundSettings = decodedBg
        } else {
            self.screenshotBackgroundSettings = .default
        }
        if let presetData = defaults.data(forKey: Keys.annotationPresets),
           let decodedPresets = try? JSONDecoder().decode([AnnotationPreset].self, from: presetData) {
            self.annotationPresets = decodedPresets
        } else {
            self.annotationPresets = []
        }
        if defaults.object(forKey: Keys.annotationToolLocked) != nil {
            self.annotationToolLocked = defaults.bool(forKey: Keys.annotationToolLocked)
        } else {
            self.annotationToolLocked = true
        }
        if defaults.object(forKey: Keys.screenshotCleanWindowIncludeShadow) != nil {
            self.screenshotCleanWindowIncludeShadow = defaults.bool(forKey: Keys.screenshotCleanWindowIncludeShadow)
        } else {
            self.screenshotCleanWindowIncludeShadow = true
        }
        if defaults.object(forKey: Keys.recordingHotkeyKeyCode) != nil,
           defaults.object(forKey: Keys.recordingHotkeyModifiers) != nil {
            self.recordingHotkey = HotkeyConfig(
                keyCode: UInt32(defaults.integer(forKey: Keys.recordingHotkeyKeyCode)),
                carbonModifiers: UInt32(defaults.integer(forKey: Keys.recordingHotkeyModifiers))
            )
        } else {
            self.recordingHotkey = .defaultScreenRecord
        }
        let savedFPS = defaults.integer(forKey: Keys.recordingFPS)
        self.recordingFPS = (savedFPS == 30 || savedFPS == 60) ? savedFPS : 60
        if defaults.object(forKey: Keys.recordingCaptureSystemAudio) != nil {
            self.recordingCaptureSystemAudio = defaults.bool(forKey: Keys.recordingCaptureSystemAudio)
        } else {
            self.recordingCaptureSystemAudio = true
        }
        self.recordingCaptureMicrophone = defaults.bool(forKey: Keys.recordingCaptureMicrophone)
        self.recordingCountdownSeconds = defaults.object(forKey: Keys.recordingCountdownSeconds) != nil
            ? max(0, min(10, defaults.integer(forKey: Keys.recordingCountdownSeconds)))
            : 3
        self.recordingHideDesktopIcons = defaults.bool(forKey: Keys.recordingHideDesktopIcons)
        if let studioData = defaults.data(forKey: Keys.recordingStudioSettings),
           let decodedStudio = try? JSONDecoder().decode(RecordingStudioSettings.self, from: studioData) {
            self.recordingStudioSettings = decodedStudio
        } else {
            self.recordingStudioSettings = .default
        }
        self.launchAtLogin = defaults.bool(forKey: Keys.launchAtLogin)

        if let rawPalette = defaults.string(forKey: Keys.floatingCardPalette),
           let parsedPalette = FloatingCardPalette(rawValue: rawPalette) {
            self.floatingCardPalette = parsedPalette
        } else {
            self.floatingCardPalette = .morandi
        }

        if let rawSize = defaults.string(forKey: Keys.floatingCardSizePreset),
           let parsedSize = FloatingCardSizePreset(rawValue: rawSize) {
            self.floatingCardSizePreset = parsedSize
        } else {
            self.floatingCardSizePreset = .auto
        }

        self.lanSyncEnabled = defaults.bool(forKey: Keys.lanSyncEnabled)

        let storedPort = defaults.integer(forKey: Keys.lanSyncPort)
        self.lanSyncPort = (1024...65535).contains(storedPort) ? storedPort : 52780

        if let storedToken = defaults.string(forKey: Keys.lanSyncToken), storedToken.count >= 16 {
            self.lanSyncToken = storedToken
        } else {
            let generated = Self.generateRandomToken()
            self.lanSyncToken = generated
            defaults.set(generated, forKey: Keys.lanSyncToken)
        }

        if let storedDeviceId = defaults.string(forKey: Keys.lanSyncDeviceId), !storedDeviceId.isEmpty {
            self.lanSyncDeviceId = storedDeviceId
        } else {
            let generatedId = UUID().uuidString.lowercased()
            self.lanSyncDeviceId = generatedId
            defaults.set(generatedId, forKey: Keys.lanSyncDeviceId)
        }

        if let rawTextAction = defaults.string(forKey: Keys.lanSyncTextAction),
           let parsedTextAction = RemoteReceiveAction(rawValue: rawTextAction) {
            self.lanSyncTextAction = (BuildChannel.isAppStore && parsedTextAction == .pasteDirectly) ? .copyOnly : parsedTextAction
        } else {
            self.lanSyncTextAction = BuildChannel.isAppStore ? .copyOnly : .pasteDirectly
        }

        if let rawImgAction = defaults.string(forKey: Keys.lanSyncImageAction),
           let parsedImgAction = RemoteReceiveAction(rawValue: rawImgAction) {
            self.lanSyncImageAction = (BuildChannel.isAppStore && parsedImgAction == .pasteDirectly) ? .copyOnly : parsedImgAction
        } else {
            self.lanSyncImageAction = .copyOnly
        }

        if defaults.object(forKey: Keys.lanSyncAllowAutoEnter) != nil {
            self.lanSyncAllowAutoEnter = BuildChannel.isAppStore ? false : defaults.bool(forKey: Keys.lanSyncAllowAutoEnter)
        } else {
            self.lanSyncAllowAutoEnter = !BuildChannel.isAppStore
        }

        if defaults.object(forKey: Keys.lanSyncShowHUD) != nil {
            self.lanSyncShowHUD = defaults.bool(forKey: Keys.lanSyncShowHUD)
        } else {
            self.lanSyncShowHUD = true
        }

        self.lanSyncSaveDirectoryPath = defaults.string(forKey: Keys.lanSyncSaveDirectoryPath) ?? ""
        self.lanSyncSaveDirectoryBookmark = defaults.data(forKey: Keys.lanSyncSaveDirectoryBookmark)

        if defaults.object(forKey: Keys.lanSyncSaveImagesToFolder) != nil {
            self.lanSyncSaveImagesToFolder = defaults.bool(forKey: Keys.lanSyncSaveImagesToFolder)
        } else {
            self.lanSyncSaveImagesToFolder = true
        }

        if defaults.object(forKey: Keys.lanSyncAllowPhoneBrowseHistory) != nil {
            self.lanSyncAllowPhoneBrowseHistory = defaults.bool(forKey: Keys.lanSyncAllowPhoneBrowseHistory)
        } else {
            self.lanSyncAllowPhoneBrowseHistory = true
        }

        self.lanSyncAutoPushMacCopies = defaults.bool(forKey: Keys.lanSyncAutoPushMacCopies)

        if defaults.object(forKey: Keys.screenshotHotkeyKeyCode) != nil,
           defaults.object(forKey: Keys.screenshotHotkeyModifiers) != nil {
            let code = UInt32(max(0, defaults.integer(forKey: Keys.screenshotHotkeyKeyCode)))
            let mods = UInt32(max(0, defaults.integer(forKey: Keys.screenshotHotkeyModifiers)))
            let candidate = HotkeyConfig(keyCode: code, carbonModifiers: mods)
            self.screenshotHotkey = (mods == 0 || candidate.isReservedSystemShortcut) ? .defaultScreenshot : candidate
        } else {
            self.screenshotHotkey = .defaultScreenshot
        }

        if defaults.object(forKey: Keys.scrollScreenshotHotkeyKeyCode) != nil,
           defaults.object(forKey: Keys.scrollScreenshotHotkeyModifiers) != nil {
            let code = UInt32(max(0, defaults.integer(forKey: Keys.scrollScreenshotHotkeyKeyCode)))
            let mods = UInt32(max(0, defaults.integer(forKey: Keys.scrollScreenshotHotkeyModifiers)))
            let candidate = HotkeyConfig(keyCode: code, carbonModifiers: mods)
            self.scrollScreenshotHotkey = (mods == 0 || candidate.isReservedSystemShortcut) ? .defaultScrollScreenshot : candidate
        } else {
            self.scrollScreenshotHotkey = .defaultScrollScreenshot
        }

        if defaults.object(forKey: Keys.screenshotPlaySound) != nil {
            self.screenshotPlaySound = defaults.bool(forKey: Keys.screenshotPlaySound)
        } else {
            self.screenshotPlaySound = true
        }

        if defaults.object(forKey: Keys.screenshotShowMagnifier) != nil {
            self.screenshotShowMagnifier = defaults.bool(forKey: Keys.screenshotShowMagnifier)
        } else {
            self.screenshotShowMagnifier = true
        }

        if defaults.object(forKey: Keys.screenshotAutoCopyToClipboard) != nil {
            self.screenshotAutoCopyToClipboard = defaults.bool(forKey: Keys.screenshotAutoCopyToClipboard)
        } else {
            self.screenshotAutoCopyToClipboard = true
        }

        self.screenshotAutoSaveEnabled = defaults.bool(forKey: Keys.screenshotAutoSaveEnabled)

        if let data = defaults.data(forKey: Keys.screenshotSaveDirectories),
           let decoded = try? JSONDecoder().decode([ScreenshotSaveDirectory].self, from: data) {
            self.screenshotSaveDirectories = decoded
        } else {
            self.screenshotSaveDirectories = []
        }
    }

    public static var defaultLanSyncSaveDirectoryURL: URL {
        if BuildChannel.isAppStore {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return appSupport
                .appendingPathComponent("Clipo", isDirectory: true)
                .appendingPathComponent("Received", isDirectory: true)
        }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        return downloads.appendingPathComponent("Clipo", isDirectory: true)
    }

    public var lanSyncSaveDirectoryDisplayPath: String {
        let resolvedPath = resolvedLanSyncSaveDirectoryURL().url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if resolvedPath.hasPrefix(home) {
            return "~" + resolvedPath.dropFirst(home.count)
        }
        return resolvedPath
    }

    /// Resolves the save directory URL. If backed by a security-scoped bookmark, `isSecurityScoped` is true
    /// and the caller must balance `startAccessingSecurityScopedResource()` with `stopAccessingSecurityScopedResource()`.
    public func resolvedLanSyncSaveDirectoryURL() -> (url: URL, isSecurityScoped: Bool) {
        if let bookmark = lanSyncSaveDirectoryBookmark {
            var isStale = false
            #if APP_STORE
            let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
            #else
            let options: URL.BookmarkResolutionOptions = []
            #endif
            if let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: options,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                return (resolved, BuildChannel.isAppStore)
            }
        }
        let trimmed = lanSyncSaveDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return (URL(fileURLWithPath: trimmed, isDirectory: true), false)
        }
        return (Self.defaultLanSyncSaveDirectoryURL, false)
    }

    public func setLanSyncSaveDirectory(url: URL) {
        lanSyncSaveDirectoryPath = url.path
        #if APP_STORE
        lanSyncSaveDirectoryBookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        #else
        lanSyncSaveDirectoryBookmark = nil
        #endif
    }

    public func resetLanSyncSaveDirectory() {
        lanSyncSaveDirectoryPath = ""
        lanSyncSaveDirectoryBookmark = nil
    }

    public func regenerateLanSyncToken() {
        lanSyncToken = Self.generateRandomToken()
    }

    private static func generateRandomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    public func addIgnoredBundleID(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !ignoredBundleIDs.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            ignoredBundleIDs.append(trimmed)
        }
    }

    public func removeIgnoredBundleID(_ bundleID: String) {
        ignoredBundleIDs.removeAll { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    public func resetHotkey() {
        hotkey = .default
    }

    public func resetScreenshotHotkey() {
        screenshotHotkey = .defaultScreenshot
    }

    public func resetScrollScreenshotHotkey() {
        scrollScreenshotHotkey = .defaultScrollScreenshot
    }

    public func resetFloatingCardHideHotkey() {
        floatingCardHideHotkey = .defaultFloatingCardHide
    }

    public func resetHotkeyPauseToggle() {
        hotkeyPauseToggle = .defaultHotkeyPauseToggle
    }

    /// Pauses clipboard monitoring for `duration` seconds, or indefinitely when `duration == nil`.
    public func pauseCapture(for duration: TimeInterval?, now: Date = Date()) {
        if let duration, duration > 0 {
            capturePausedUntil = now.addingTimeInterval(duration)
        } else {
            capturePausedUntil = nil
        }
        isMonitoringPaused = true
    }

    public func resumeCapture() {
        capturePausedUntil = nil
        isMonitoringPaused = false
    }

    /// Returns true if monitoring is currently paused, automatically clearing expired timed pauses.
    public func checkAndRefreshPauseState(now: Date = Date()) -> Bool {
        guard isMonitoringPaused else { return false }
        if let deadline = capturePausedUntil, now >= deadline {
            capturePausedUntil = nil
            isMonitoringPaused = false
            return false
        }
        return true
    }

    public func addCustomTag(_ tag: String) {
        let cleaned = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if !customTags.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            customTags.append(cleaned)
        }
    }

    public func removeCustomTag(_ tag: String) {
        customTags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }

    // MARK: - Screenshot Auto-Save Directories

    public static var defaultScreenshotSaveDirectoryURL: URL {
        if BuildChannel.isAppStore {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return appSupport
                .appendingPathComponent("Clipo", isDirectory: true)
                .appendingPathComponent("Screenshots", isDirectory: true)
        }
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        return pictures.appendingPathComponent("Clipo", isDirectory: true)
    }

    public static var defaultScreenshotSaveDirectoryDisplayPath: String {
        let path = defaultScreenshotSaveDirectoryURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    /// Resolves all configured screenshot auto-save directories (or falls back to the default directory if none are set).
    /// When `isSecurityScoped` is true, the caller must balance `startAccessingSecurityScopedResource()` with `stopAccessingSecurityScopedResource()`.
    public func resolvedScreenshotSaveDirectoryURLs() -> [(url: URL, isSecurityScoped: Bool)] {
        if screenshotSaveDirectories.isEmpty {
            return [(Self.defaultScreenshotSaveDirectoryURL, false)]
        }

        var result: [(url: URL, isSecurityScoped: Bool)] = []
        for entry in screenshotSaveDirectories {
            if let bookmark = entry.bookmarkData {
                var isStale = false
                #if APP_STORE
                let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
                #else
                let options: URL.BookmarkResolutionOptions = []
                #endif
                if let resolved = try? URL(
                    resolvingBookmarkData: bookmark,
                    options: options,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ) {
                    result.append((resolved, BuildChannel.isAppStore))
                    continue
                }
            }
            let trimmed = entry.path.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result.append((URL(fileURLWithPath: trimmed, isDirectory: true), false))
            }
        }
        return result.isEmpty ? [(Self.defaultScreenshotSaveDirectoryURL, false)] : result
    }

    @discardableResult
    public func addScreenshotSaveDirectory(url: URL) -> Bool {
        let normalizedPath = url.standardizedFileURL.path
        guard !normalizedPath.isEmpty else { return false }
        if screenshotSaveDirectories.contains(where: {
            URL(fileURLWithPath: $0.path).standardizedFileURL.path.caseInsensitiveCompare(normalizedPath) == .orderedSame
        }) {
            return false
        }
        #if APP_STORE
        let bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        #else
        let bookmark: Data? = nil
        #endif
        screenshotSaveDirectories.append(ScreenshotSaveDirectory(path: normalizedPath, bookmarkData: bookmark))
        return true
    }

    public func removeScreenshotSaveDirectory(id: UUID) {
        screenshotSaveDirectories.removeAll { $0.id == id }
    }

    public func resetScreenshotSaveDirectories() {
        screenshotSaveDirectories = []
    }
}
