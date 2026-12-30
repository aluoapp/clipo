import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import SwiftUI
import TinyClipboardCore
import UniformTypeIdentifiers

@MainActor
final class RecordingStudioEditorViewModel: ObservableObject {
    @Published var project: RecordingProject
    let projectDir: URL
    let language: ResolvedLanguage

    @Published var previewImage: NSImage?
    @Published var currentTime: TimeInterval = 0
    @Published var isPlaying: Bool = false
    @Published var selectedZoomID: UUID?
    @Published var isExporting: Bool = false
    @Published var exportProgress: Double = 0
    @Published var statusBanner: String?
    @Published var lastExportedURL: URL?

    private let asset: AVURLAsset
    private let imageGenerator: AVAssetImageGenerator
    private var smoothedTrack: [(t: TimeInterval, x: Double, y: Double)] = []
    private var playbackTimer: Timer?
    private var renderTask: Task<Void, Never>?

    var onExportFinished: ((URL, RecordingOutputFormat, NSImage?) -> Void)?

    init(project: RecordingProject, projectDir: URL, language: ResolvedLanguage) {
        self.project = project
        self.projectDir = projectDir
        self.language = language
        self.asset = AVURLAsset(url: project.rawVideoURL(in: projectDir))
        let gen = AVAssetImageGenerator(asset: self.asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        self.imageGenerator = gen
        rebuildSmoothedTrack()
        refreshPreviewFrame()
    }

    func rebuildSmoothedTrack() {
        smoothedTrack = RecordingMotionEngine.buildSmoothedCursorTrack(
            events: project.events,
            duration: project.duration,
            smoothness: project.studioSettings.cursorSmoothness
        )
    }

    func persistProject() {
        try? project.save(to: projectDir)
    }

    func refreshPreviewFrame() {
        renderTask?.cancel()
        let time = max(0, min(project.duration, currentTime))
        let proj = project
        let track = smoothedTrack
        let gen = imageGenerator

        renderTask = Task { [weak self] in
            let cm = CMTime(seconds: time, preferredTimescale: 600)
            guard let raw = try? await gen.image(at: cm).image, !Task.isCancelled else { return }
            let rendered = StudioFrameRenderer.renderCGImage(
                videoFrame: raw,
                sourceTime: time,
                project: proj,
                smoothedTrack: track,
                maxPreviewWidth: 1120
            )
            guard let rendered, !Task.isCancelled else { return }
            let ns = NSImage(cgImage: rendered, size: NSSize(width: rendered.width, height: rendered.height))
            await MainActor.run {
                self?.previewImage = ns
            }
        }
    }

    func togglePlay() {
        if isPlaying {
            pause()
        } else {
            if currentTime >= project.trimEnd - 0.05 {
                currentTime = project.trimStart
            }
            isPlaying = true
            let step = 1.0 / 24.0
            playbackTimer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isPlaying else { return }
                    var next = self.currentTime + step
                    // Skip removed ranges during playback preview
                    for rem in self.project.removedRanges where next >= rem.startTime && next < rem.endTime {
                        next = rem.endTime
                    }
                    if next >= self.project.trimEnd {
                        self.currentTime = self.project.trimStart
                        self.pause()
                    } else {
                        self.currentTime = next
                    }
                    self.refreshPreviewFrame()
                }
            }
        }
    }

    func pause() {
        isPlaying = false
        playbackTimer?.invalidate()
        playbackTimer = nil
    }

    func seek(to time: TimeInterval) {
        currentTime = max(0, min(project.duration, time))
        refreshPreviewFrame()
    }

    func addZoomAtPlayhead() {
        // Focus at current cursor location if available, otherwise frame center
        let sample = RecordingMotionEngine.sampleCursor(
            at: currentTime,
            smoothedTrack: smoothedTrack,
            events: project.events,
            autoHideIdle: false
        )
        let cx = sample?.x ?? 0.5
        let cy = sample?.y ?? 0.5
        let start = max(0, currentTime - 0.25)
        let end = min(project.duration, start + 2.2)
        let seg = ZoomSegment(
            startTime: start,
            endTime: max(start + 0.6, end),
            centerX: cx,
            centerY: cy,
            scale: project.studioSettings.zoomScale,
            isAuto: false
        )
        project.zoomSegments.append(seg)
        project.zoomSegments.sort { $0.startTime < $1.startTime }
        selectedZoomID = seg.id
        persistProject()
        refreshPreviewFrame()
    }

    func deleteZoom(id: UUID) {
        project.zoomSegments.removeAll { $0.id == id }
        if selectedZoomID == id {
            selectedZoomID = nil
        }
        persistProject()
        refreshPreviewFrame()
    }

    func regenerateAutoZooms() {
        let manual = project.zoomSegments.filter { !$0.isAuto }
        let auto = RecordingMotionEngine.generateAutoZoomSegments(
            from: project.events,
            duration: project.duration,
            zoomScale: project.studioSettings.zoomScale
        )
        project.zoomSegments = (manual + auto).sorted { $0.startTime < $1.startTime }
        selectedZoomID = nil
        persistProject()
        refreshPreviewFrame()
        flashBanner(L10n.string("rec.studio.zoom_regenerated", language: language))
    }

    func setTrimStartToPlayhead() {
        project.trimStart = min(currentTime, max(0, project.trimEnd - 0.3))
        persistProject()
    }

    func setTrimEndToPlayhead() {
        project.trimEnd = max(currentTime, min(project.duration, project.trimStart + 0.3))
        persistProject()
    }

    func resetTrim() {
        project.trimStart = 0
        project.trimEnd = project.duration
        project.removedRanges = []
        persistProject()
    }

    func export(format: RecordingOutputFormat, suggestedFilename: String) {
        guard !isExporting else { return }
        pause()

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = format == .gif ? [.gif] : [.mpeg4Movie]
        panel.nameFieldStringValue = suggestedFilename + "." + format.fileExtension
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        isExporting = true
        exportProgress = 0
        persistProject()

        let proj = project
        let dir = projectDir
        let previewSnap = previewImage

        Task { [weak self] in
            let progressBox: @Sendable (Double) -> Void = { [weak self] prog in
                Task { @MainActor [weak self] in
                    self?.exportProgress = prog
                }
            }
            do {
                if format == .gif {
                    try await StudioVideoExporter.exportGIF(project: proj, projectDir: dir, outputURL: destURL, onProgress: progressBox)
                } else {
                    try await StudioVideoExporter.exportMP4(project: proj, projectDir: dir, outputURL: destURL, onProgress: progressBox)
                }
                await MainActor.run {
                    guard let self else { return }
                    self.isExporting = false
                    self.exportProgress = 1.0
                    self.lastExportedURL = destURL
                    self.flashBanner(L10n.string("rec.studio.exported", language: self.language))
                    self.onExportFinished?(destURL, format, previewSnap)
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isExporting = false
                    self.flashBanner(error.localizedDescription)
                }
            }
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func flashBanner(_ text: String) {
        statusBanner = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.statusBanner == text {
                self?.statusBanner = nil
            }
        }
    }
}

private struct RecordingStudioEditorView: View {
    @ObservedObject var vm: RecordingStudioEditorViewModel
    let filenameProvider: (RecordingOutputFormat) -> String

    private var lang: ResolvedLanguage { vm.language }
    private func t(_ key: String) -> String { L10n.string(key, language: lang) }

    private var backdropPresets: [BackgroundPreset] {
        [.none, .aurora, .midnight, .ocean, .lavender, .sunset, .mint, .berry, .forest, .slate, .sand, .peach]
    }

    private func formatSec(_ s: TimeInterval) -> String {
        let clamped = max(0, s)
        let mins = Int(clamped) / 60
        let secs = Int(clamped) % 60
        let tenths = Int((clamped - floor(clamped)) * 10)
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left: Live Preview + Streamlined Timeline
            VStack(spacing: 0) {
                // Preview Stage
                ZStack {
                    Color(NSColor.windowBackgroundColor).opacity(0.6)
                    if let img = vm.previewImage {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .padding(20)
                            .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
                    } else {
                        ProgressView()
                    }

                    if let banner = vm.statusBanner {
                        VStack {
                            Text(banner)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Color.black.opacity(0.78)))
                                .padding(.top, 14)
                            Spacer()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.08, green: 0.09, blue: 0.11))

                Divider()

                // Transport & Timeline Controls
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button(action: { vm.togglePlay() }) {
                            Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 30, height: 28)
                                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.09)))
                        }
                        .buttonStyle(.plain)

                        Text("\(formatSec(vm.currentTime)) / \(formatSec(vm.project.duration))")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)

                        Spacer()

                        Button(action: { vm.setTrimStartToPlayhead() }) {
                            Label(t("rec.studio.trim_in"), systemImage: "arrow.right.to.line")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(action: { vm.setTrimEndToPlayhead() }) {
                            Label(t("rec.studio.trim_out"), systemImage: "arrow.left.to.line")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(action: { vm.resetTrim() }) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(t("rec.studio.reset_trim"))

                        Divider().frame(height: 16)

                        Button(action: { vm.addZoomAtPlayhead() }) {
                            Label(t("rec.studio.add_zoom"), systemImage: "plus.magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(action: { vm.regenerateAutoZooms() }) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(t("rec.studio.regen_zoom"))
                    }

                    // Scrub Bar + Trim Highlight + Zoom Track
                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        let dur = max(0.01, vm.project.duration)

                        VStack(spacing: 6) {
                            // Main Scrub Track with Trim range
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 22)

                                let trimX = CGFloat(vm.project.trimStart / dur) * w
                                let trimW = max(2, CGFloat((vm.project.trimEnd - vm.project.trimStart) / dur) * w)
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(Color.accentColor.opacity(0.24))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor.opacity(0.65), lineWidth: 1))
                                    .frame(width: trimW, height: 22)
                                    .offset(x: trimX)

                                // Playhead line
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(Color.white)
                                    .frame(width: 3, height: 26)
                                    .shadow(color: .black.opacity(0.45), radius: 2)
                                    .offset(x: CGFloat(vm.currentTime / dur) * w - 1.5)
                            }
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let ratio = max(0, min(1, value.location.x / w))
                                        vm.seek(to: Double(ratio) * dur)
                                    }
                            )

                            // Zoom Segment Track
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(Color.primary.opacity(0.05))
                                    .frame(height: 20)

                                ForEach(vm.project.zoomSegments) { seg in
                                    let sx = CGFloat(seg.startTime / dur) * w
                                    let sw = max(14, CGFloat(seg.duration / dur) * w)
                                    let isSel = vm.selectedZoomID == seg.id
                                    Button {
                                        vm.selectedZoomID = seg.id
                                        vm.seek(to: seg.startTime + seg.duration * 0.45)
                                    } label: {
                                        HStack(spacing: 3) {
                                            Image(systemName: "magnifyingglass")
                                                .font(.system(size: 8.5, weight: .bold))
                                            Text(String(format: "%.1fx", seg.scale))
                                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                        }
                                        .foregroundStyle(.white)
                                        .frame(width: sw, height: 18)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(isSel ? Color.orange : Color.blue.opacity(seg.isAuto ? 0.85 : 0.95))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .offset(x: sx)
                                }
                            }
                        }
                    }
                    .frame(height: 48)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color(NSColor.controlBackgroundColor))
            }

            Divider()

            // Right: Inspector Sidebar + Export Actions
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Selected Zoom Segment editor
                        if let selID = vm.selectedZoomID,
                           let idx = vm.project.zoomSegments.firstIndex(where: { $0.id == selID }) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(t("rec.studio.selected_zoom"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Spacer()
                                    Button(role: .destructive) {
                                        vm.deleteZoom(id: selID)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                }
                                sliderRow(
                                    label: t("rec.studio.zoom_scale"),
                                    valueText: String(format: "%.2fx", vm.project.zoomSegments[idx].scale),
                                    value: Binding(
                                        get: { vm.project.zoomSegments[idx].scale },
                                        set: {
                                            vm.project.zoomSegments[idx].scale = $0
                                            vm.persistProject()
                                            vm.refreshPreviewFrame()
                                        }
                                    ),
                                    range: 1.15...2.8
                                )
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
                        }

                        // Motion & Cursor Section
                        sectionHeader(t("rec.studio.section.motion"))
                        Toggle(t("rec.studio.auto_zoom"), isOn: Binding(
                            get: { vm.project.studioSettings.autoZoomEnabled },
                            set: {
                                vm.project.studioSettings.autoZoomEnabled = $0
                                vm.persistProject()
                                vm.refreshPreviewFrame()
                            }
                        ))
                        .font(.system(size: 12))

                        sliderRow(
                            label: t("rec.studio.zoom_scale"),
                            valueText: String(format: "%.2fx", vm.project.studioSettings.zoomScale),
                            value: Binding(
                                get: { vm.project.studioSettings.zoomScale },
                                set: {
                                    vm.project.studioSettings.zoomScale = $0
                                    for i in vm.project.zoomSegments.indices where vm.project.zoomSegments[i].isAuto {
                                        vm.project.zoomSegments[i].scale = $0
                                    }
                                    vm.persistProject()
                                    vm.refreshPreviewFrame()
                                }
                            ),
                            range: 1.2...2.8
                        )

                        Toggle(t("rec.studio.cursor_smooth"), isOn: Binding(
                            get: { vm.project.studioSettings.cursorSmoothingEnabled },
                            set: {
                                vm.project.studioSettings.cursorSmoothingEnabled = $0
                                vm.persistProject()
                                vm.refreshPreviewFrame()
                            }
                        ))
                        .font(.system(size: 12))

                        if vm.project.studioSettings.cursorSmoothingEnabled {
                            sliderRow(
                                label: t("rec.studio.smoothness"),
                                valueText: "\(Int(vm.project.studioSettings.cursorSmoothness * 100))%",
                                value: Binding(
                                    get: { vm.project.studioSettings.cursorSmoothness },
                                    set: {
                                        vm.project.studioSettings.cursorSmoothness = $0
                                        vm.rebuildSmoothedTrack()
                                        vm.persistProject()
                                        vm.refreshPreviewFrame()
                                    }
                                ),
                                range: 0.1...1.0
                            )
                        }

                        sliderRow(
                            label: t("rec.studio.cursor_size"),
                            valueText: String(format: "%.1fx", vm.project.studioSettings.cursorScale),
                            value: Binding(
                                get: { vm.project.studioSettings.cursorScale },
                                set: {
                                    vm.project.studioSettings.cursorScale = $0
                                    vm.persistProject()
                                    vm.refreshPreviewFrame()
                                }
                            ),
                            range: 0.8...2.4
                        )

                        Toggle(t("rec.studio.click_ripple"), isOn: Binding(
                            get: { vm.project.studioSettings.clickRippleEnabled },
                            set: {
                                vm.project.studioSettings.clickRippleEnabled = $0
                                vm.persistProject()
                                vm.refreshPreviewFrame()
                            }
                        ))
                        .font(.system(size: 12))

                        Toggle(t("rec.studio.hide_idle_cursor"), isOn: Binding(
                            get: { vm.project.studioSettings.autoHideIdleCursor },
                            set: {
                                vm.project.studioSettings.autoHideIdleCursor = $0
                                vm.persistProject()
                                vm.refreshPreviewFrame()
                            }
                        ))
                        .font(.system(size: 12))

                        Toggle(t("rec.studio.keystroke_hud"), isOn: Binding(
                            get: { vm.project.studioSettings.keystrokeHUDEnabled },
                            set: {
                                vm.project.studioSettings.keystrokeHUDEnabled = $0
                                vm.persistProject()
                                vm.refreshPreviewFrame()
                            }
                        ))
                        .font(.system(size: 12))

                        Divider()

                        // Backdrop Section
                        sectionHeader(t("rec.studio.section.backdrop"))
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                            ForEach(backdropPresets) { preset in
                                let selected = vm.project.studioSettings.background.preset == preset
                                Button {
                                    vm.project.studioSettings.background.preset = preset
                                    vm.persistProject()
                                    vm.refreshPreviewFrame()
                                } label: {
                                    backdropSwatch(preset: preset)
                                        .frame(height: 24)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: selected ? 2 : 0.75)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        // Aspect Ratio Picker
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                            ForEach(RecordingAspectRatio.allCases) { ratio in
                                let selected = vm.project.studioSettings.aspectRatio == ratio
                                Button {
                                    vm.project.studioSettings.aspectRatio = ratio
                                    vm.persistProject()
                                    vm.refreshPreviewFrame()
                                } label: {
                                    Text(ratio.label)
                                        .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5)
                                                .fill(selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06))
                                        )
                                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if vm.project.studioSettings.background.preset != .none {
                            sliderRow(
                                label: t("rec.studio.padding"),
                                valueText: "\(Int(vm.project.studioSettings.background.padding)) px",
                                value: Binding(
                                    get: { Double(vm.project.studioSettings.background.padding) },
                                    set: {
                                        vm.project.studioSettings.background.padding = CGFloat($0)
                                        vm.persistProject()
                                        vm.refreshPreviewFrame()
                                    }
                                ),
                                range: 0...140
                            )
                            sliderRow(
                                label: t("rec.studio.corner"),
                                valueText: "\(Int(vm.project.studioSettings.background.cornerRadius)) px",
                                value: Binding(
                                    get: { Double(vm.project.studioSettings.background.cornerRadius) },
                                    set: {
                                        vm.project.studioSettings.background.cornerRadius = CGFloat($0)
                                        vm.persistProject()
                                        vm.refreshPreviewFrame()
                                    }
                                ),
                                range: 0...40
                            )
                            sliderRow(
                                label: t("rec.studio.shadow"),
                                valueText: "\(Int(vm.project.studioSettings.background.shadowRadius))",
                                value: Binding(
                                    get: { Double(vm.project.studioSettings.background.shadowRadius) },
                                    set: {
                                        vm.project.studioSettings.background.shadowRadius = CGFloat($0)
                                        vm.persistProject()
                                        vm.refreshPreviewFrame()
                                    }
                                ),
                                range: 0...60
                            )
                        }

                        if vm.project.hasSystemAudio || vm.project.hasMicAudio {
                            Divider()
                            sectionHeader(t("rec.studio.section.audio"))
                            Toggle(t("rec.studio.mute"), isOn: Binding(
                                get: { vm.project.studioSettings.isMuted },
                                set: {
                                    vm.project.studioSettings.isMuted = $0
                                    vm.persistProject()
                                }
                            ))
                            .font(.system(size: 12))
                        }
                    }
                    .padding(14)
                }

                Divider()

                // Export Footer
                VStack(spacing: 8) {
                    if vm.isExporting {
                        VStack(spacing: 4) {
                            ProgressView(value: vm.exportProgress)
                                .progressViewStyle(.linear)
                            Text("\(t("rec.studio.exporting")) \(Int(vm.exportProgress * 100))%")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Button {
                                vm.export(format: .mp4, suggestedFilename: filenameProvider(.mp4))
                            } label: {
                                Label(t("rec.studio.export_mp4"), systemImage: "film")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)

                            Button {
                                vm.export(format: .gif, suggestedFilename: filenameProvider(.gif))
                            } label: {
                                Text("GIF")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(width: 58)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        }

                        if let url = vm.lastExportedURL {
                            Button {
                                vm.revealInFinder(url)
                            } label: {
                                Label(t("rec.studio.reveal"), systemImage: "folder")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
                .padding(12)
                .background(Color(NSColor.controlBackgroundColor))
            }
            .frame(width: 300)
        }
        .frame(minWidth: 980, minHeight: 640)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }

    private func sliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5))
                Spacer()
                Text(valueText)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }

    @ViewBuilder
    private func backdropSwatch(preset: BackgroundPreset) -> some View {
        if preset == .none {
            ZStack {
                Color.black.opacity(0.65)
                Image(systemName: "nosign")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
        } else if let pair = preset.gradientColors {
            LinearGradient(
                colors: [
                    Color(red: pair.start.red, green: pair.start.green, blue: pair.start.blue),
                    Color(red: pair.end.red, green: pair.end.green, blue: pair.end.blue)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            Color(red: 0.2, green: 0.22, blue: 0.27)
        }
    }
}

@MainActor
public final class RecordingStudioEditorWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var viewModel: RecordingStudioEditorViewModel?

    public var onExportFinished: ((URL, RecordingOutputFormat, NSImage?) -> Void)?

    public func open(
        project: RecordingProject,
        projectDir: URL,
        language: ResolvedLanguage,
        filenameProvider: @escaping (RecordingOutputFormat) -> String
    ) {
        if let existing = window {
            viewModel?.pause()
            existing.orderOut(nil)
            existing.close()
            window = nil
            viewModel = nil
        }

        let vm = RecordingStudioEditorViewModel(project: project, projectDir: projectDir, language: language)
        vm.onExportFinished = { [weak self] url, fmt, preview in
            self?.onExportFinished?(url, fmt, preview)
        }
        self.viewModel = vm

        let root = RecordingStudioEditorView(vm: vm, filenameProvider: filenameProvider)
        let host = NSHostingController(rootView: root)

        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let winW = min(1260, max(980, vf.width - 80))
        let winH = min(820, max(660, vf.height - 80))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: winW, height: winH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.minSize = NSSize(width: 980, height: 640)
        win.title = L10n.string("rec.studio.title", language: language)
        win.contentViewController = host
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    public func windowWillClose(_ notification: Notification) {
        viewModel?.pause()
        viewModel?.persistProject()
        viewModel = nil
        window = nil
    }
}
