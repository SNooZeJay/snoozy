import SwiftUI
import UniformTypeIdentifiers

public struct SettingsScreen: View {
    @ObservedObject public var repository: LibraryRepository
    @ObservedObject public var playback: PlaybackController
    @ObservedObject public var streaming: StreamingService
    public let theme: SnoozyThemeColors
    public let onImportFiles: () -> Void
    public let onImportFolder: () -> Void

    @State private var showClearHistoryAlert: Bool = false
    @State private var showErrorLogSheet: Bool = false
    @State private var showEqualizerSheet: Bool = false
    @State private var showClearStreamCacheAlert: Bool = false
    @State private var exportURL: URL?
    @State private var showTransferImporter: Bool = false
    @State private var crossfadeDraft: Double? = nil
    @Environment(\.snoozyLayout) private var layout

    private static let speedChoices: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    public var body: some View {
        let prefs = repository.preferences
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center, spacing: 12) {
                        Text("Settings")
                            .font(SnoozyTypography.display(layout.headerTitleSize))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Spacer()
                    }

                    jumpBar(proxy: proxy)

                    playbackSection(prefs: prefs).id(SettingsJump.playback)
                    streamingSection(prefs: prefs).id(SettingsJump.online)
                    librarySection(prefs: prefs).id(SettingsJump.library)
                    appearanceSection(prefs: prefs).id(SettingsJump.look)
                    audioAndEffectsSection(prefs: prefs).id(SettingsJump.sound)
                    storageSection(prefs: prefs).id(SettingsJump.storage)
                    aboutSection(prefs: prefs).id(SettingsJump.about)
                }
                .padding(.horizontal, layout.horizontalPadding)
                .padding(.top, layout.isLandscape ? 8 : 10)
                .padding(.bottom, layout.scrollBottomPadding(hasMiniPlayer: playback.activeTrack != nil))
            }
            .snoozyNoBounce()
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("Clear Listening History?", isPresented: $showClearHistoryAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                repository.clearRecentsAndHistory()
            }
        } message: {
            Text("Clears recently played songs, play counts, and listening sessions.")
        }
        .sheet(isPresented: $showErrorLogSheet) {
            DiagnosticsLogSheetView(
                repository: repository,
                theme: theme,
                preferences: prefs
            )
        }
        .sheet(isPresented: $showEqualizerSheet) {
            EqualizerScreen(
                repository: repository,
                playback: playback,
                theme: theme
            )
        }
        .fileImporter(isPresented: $showTransferImporter, allowedContentTypes: [.json]) { result in
            importTransferFile(result: result)
        }
        .alert("Clear Stream Cache?", isPresented: $showClearStreamCacheAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                streaming.clearStreamCache()
            }
        } message: {
            Text("Removes downloaded online tracks. Your local library and saved playlists are untouched.")
        }
        .task {
            streaming.refreshCacheSize()
        }
    }

    private enum SettingsJump: String, CaseIterable, Identifiable {
        case playback, online, library, look, sound, storage, about

        var id: String { rawValue }

        var title: String {
            switch self {
            case .playback: return "Playback"
            case .online: return "Online"
            case .library: return "Library"
            case .look: return "Look"
            case .sound: return "Sound"
            case .storage: return "Storage"
            case .about: return "About"
            }
        }
    }

    private func jumpBar(proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SettingsJump.allCases) { jump in
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(jump, anchor: .top)
                        }
                    } label: {
                        Text(jump.title)
                            .font(SnoozyTypography.caption(12, bold: true))
                            .foregroundStyle(theme.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule(style: .continuous).fill(theme.surfaceRaised))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(theme.inkFaint.opacity(0.18), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Jumps to the \(jump.title) settings")
                }
            }
            .padding(.horizontal, 1)
        }
    }

    // MARK: - 1. Playback

    private func playbackSection(prefs: SnoozyPreferences) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Playback", icon: "play.circle.fill")

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                HStack {
                    Text("Playback Speed")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Menu {
                        ForEach(Self.speedChoices, id: \.self) { rate in
                            Button {
                                playback.setSpeed(rate)
                            } label: {
                                HStack {
                                    Text(String(format: "%.2gx", rate))
                                    if abs(playback.playbackRate - rate) < 0.01 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(String(format: "%.2gx", playback.playbackRate))
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                rowDivider

                Toggle(
                    isOn: Binding(
                        get: { playback.shuffle },
                        set: { newValue in
                            if playback.shuffle != newValue {
                                playback.toggleShuffle()
                            }
                        }
                    )
                ) {
                    Text("Shuffle")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                }
                .tint(theme.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                rowDivider

                HStack {
                    Text("Repeat")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Button {
                        playback.cycleRepeat()
                    } label: {
                        Text(playback.repeatMode.label)
                            .font(SnoozyTypography.body(14, bold: true))
                            .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                rowDivider

                Toggle(
                    isOn: Binding(
                        get: { prefs.automixEnabled },
                        set: { enabled in repository.updatePreferences { $0.automixEnabled = enabled } }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automix")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                        Text("Overlaps the end of a track with the next one.")
                            .font(SnoozyTypography.caption(11))
                            .foregroundStyle(theme.inkMuted)
                    }
                }
                .tint(theme.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 58)

                if prefs.automixEnabled {
                    rowDivider

                    VStack(spacing: 6) {
                        HStack {
                            Text("Crossfade")
                                .font(SnoozyTypography.body(14, bold: true))
                                .foregroundStyle(theme.ink)
                            Spacer()
                            Text(crossfadeLabel(prefs: prefs))
                                .font(SnoozyTypography.caption(12, bold: true))
                                .foregroundStyle(theme.accent)
                                .monospacedDigit()
                        }
                        Slider(
                            value: Binding(
                                get: { crossfadeDraft ?? prefs.automixCrossfadeSeconds },
                                set: { crossfadeDraft = $0 }
                            ),
                            in: 0...AutomixLogic.maxCrossfadeSeconds,
                            step: 0.5,
                            onEditingChanged: { editing in
                                guard !editing, let draft = crossfadeDraft else { return }
                                repository.updatePreferences {
                                    $0.automixCrossfadeSeconds = AutomixLogic.clampedCrossfade(draft)
                                }
                                crossfadeDraft = nil
                            }
                        )
                        .tint(theme.accent)
                        .disabled(prefs.automixGaplessEnabled)
                        .opacity(prefs.automixGaplessEnabled ? 0.45 : 1.0)
                        .accessibilityLabel("Crossfade duration")
                        .accessibilityValue(crossfadeLabel(prefs: prefs))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    rowDivider

                    Toggle(
                        isOn: Binding(
                            get: { prefs.automixGaplessEnabled },
                            set: { enabled in repository.updatePreferences { $0.automixGaplessEnabled = enabled } }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gapless Handoff")
                                .font(SnoozyTypography.body(15, bold: true))
                                .foregroundStyle(theme.ink)
                            Text("Uses a very short overlap instead of the crossfade length.")
                                .font(SnoozyTypography.caption(11))
                                .foregroundStyle(theme.inkMuted)
                        }
                    }
                    .tint(theme.accent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 58)
                }

                rowDivider

                Toggle(
                    isOn: Binding(
                        get: { prefs.hapticsEnabled },
                        set: { enabled in repository.updatePreferences { $0.hapticsEnabled = enabled } }
                    )
                ) {
                    Text("Haptics")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                }
                .tint(theme.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
            }
        }
    }

    // MARK: - 2. Streaming

    private func streamingSection(prefs: SnoozyPreferences) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Streaming", icon: "antenna.radiowaves.left.and.right")

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                streamingToggle(
                    title: "YouTube Music",
                    subtitle: "Free full tracks. No account, no API key, no ads.",
                    isOn: Binding(
                        get: { prefs.youtubeEnabled },
                        set: { enabled in repository.updatePreferences { $0.youtubeEnabled = enabled } }
                    )
                )

                rowDivider

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Explicit Content")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                        Text("Filters online results only. Your local files stay untouched.")
                            .font(SnoozyTypography.caption(11))
                            .foregroundStyle(theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(ExplicitContentFilter.allCases, id: \.self) { filter in
                            Button {
                                repository.updatePreferences { $0.explicitContentFilter = filter }
                            } label: {
                                HStack {
                                    Text(filter.label)
                                    if prefs.explicitContentFilter == filter {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(prefs.explicitContentFilter.label)
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 58)

                rowDivider

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stream Quality")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                        Text(prefs.streamQuality.summary)
                            .font(SnoozyTypography.caption(11))
                            .foregroundStyle(theme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(StreamQualityPreference.allCases, id: \.self) { quality in
                            Button {
                                repository.updatePreferences { $0.streamQuality = quality }
                            } label: {
                                HStack {
                                    Text(quality.label)
                                    if prefs.streamQuality == quality {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(prefs.streamQuality.label)
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 58)

                rowDivider

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stream Cache")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                        Text(cacheSizeLabel(streaming.cacheSizeBytes))
                            .font(SnoozyTypography.caption(11))
                            .foregroundStyle(theme.inkMuted)
                    }
                    Spacer()
                    Menu {
                        ForEach([256, 512, 1024, 2048], id: \.self) { megabytes in
                            Button {
                                repository.updatePreferences { $0.streamCacheLimitMB = megabytes }
                                streaming.applyCacheLimit()
                            } label: {
                                HStack {
                                    Text("\(megabytes) MB")
                                    if prefs.streamCacheLimitMB == megabytes {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(prefs.streamCacheLimitMB) MB")
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 58)

                rowDivider

                Button {
                    showClearStreamCacheAlert = true
                } label: {
                    HStack {
                        Text("Clear Stream Cache")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.danger)
                        Spacer()
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.danger)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Text("YouTube Music tracks stream online in Snoozy. Downloading is optional: use Download for Offline on a song, artist, or playlist to save it in the stream cache for offline playback.")
                .font(SnoozyTypography.caption(11))
                .foregroundStyle(theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private func streamingToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SnoozyTypography.body(15, bold: true))
                    .foregroundStyle(theme.ink)
                Text(subtitle)
                    .font(SnoozyTypography.caption(11))
                    .foregroundStyle(theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(theme.accent)
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
    }

    private func cacheSizeLabel(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func exportLibraryFile() {
        let transfer = repository.exportLibraryTransfer()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(transfer) else {
            repository.bannerMessage = "Export failed: could not encode your library."
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnoozyLibrary.json")
        do {
            try data.write(to: url, options: .atomic)
            exportURL = url
            repository.bannerMessage = "Library export ready to share."
        } catch {
            repository.bannerMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importTransferFile(result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            repository.bannerMessage = "Import failed: \(error.localizedDescription)"
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            guard let data = try? Data(contentsOf: url),
                  let transfer = try? JSONDecoder().decode(LibraryTransfer.self, from: data)
            else {
                repository.bannerMessage = "Import failed: not a Snoozy library file."
                return
            }
            _ = repository.importLibraryTransfer(transfer)
            // Imported download records bypass StreamingService, so pin
            // their cache files before any later prune can run.
            streaming.refreshPinnedCacheKeys()
        }
    }

    // MARK: - 3. Library

    private func librarySection(prefs: SnoozyPreferences) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Library", icon: "folder.fill")

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                HStack(spacing: 8) {
                    LiquidGlassButton(
                        title: "Import Files",
                        systemImage: "doc.badge.plus",
                        isProminent: true,
                        expandsFullWidth: true,
                        theme: theme,
                        preferences: prefs,
                        action: onImportFiles
                    )
                    LiquidGlassButton(
                        title: "Import Folder",
                        systemImage: "folder.badge.plus",
                        expandsFullWidth: true,
                        theme: theme,
                        preferences: prefs,
                        action: onImportFolder
                    )
                    LiquidGlassIconButton(
                        systemImage: "arrow.clockwise",
                        accessibilityLabel: "Rescan library",
                        size: 46,
                        theme: theme,
                        preferences: prefs
                    ) {
                        Task { await repository.scanLibrary() }
                    }
                }
                .padding(12)

                HStack(spacing: 8) {
                    LiquidGlassButton(
                        title: "Export Library",
                        systemImage: "square.and.arrow.up",
                        expandsFullWidth: true,
                        theme: theme,
                        preferences: prefs
                    ) {
                        exportLibraryFile()
                    }
                    LiquidGlassButton(
                        title: "Import Library",
                        systemImage: "square.and.arrow.down",
                        expandsFullWidth: true,
                        theme: theme,
                        preferences: prefs
                    ) {
                        showTransferImporter = true
                    }
                }
                .padding(.horizontal, 12)

                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share Exported Library", systemImage: "square.and.arrow.up")
                            .font(SnoozyTypography.body(14, bold: true))
                            .foregroundStyle(theme.accent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 12)
                }

                rowDivider

                HStack {
                    Text("Sort Songs")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Menu {
                        ForEach(SongSort.allCases, id: \.self) { sort in
                            Button {
                                repository.setSongSort(sort)
                            } label: {
                                HStack {
                                    Text(sort.label)
                                    if repository.songSort == sort {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(repository.songSort.label)
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                rowDivider

                HStack {
                    Text("Sort Albums")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Menu {
                        ForEach(AlbumSort.allCases, id: \.self) { sort in
                            Button {
                                repository.setAlbumSort(sort)
                            } label: {
                                HStack {
                                    Text(sort.label)
                                    if repository.albumSort == sort {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(repository.albumSort.label)
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
            }

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                ForEach(Array(orderedLibrarySections.enumerated()), id: \.element.id) { index, tab in
                    VStack(spacing: 0) {
                        if index > 0 {
                            rowDivider
                        }
                        HStack(spacing: 10) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(theme.accent)
                                .frame(width: 22)
                            Text(tab.rawValue)
                                .font(SnoozyTypography.body(15, bold: true))
                                .foregroundStyle(theme.ink)
                            Spacer()
                            Button {
                                moveLibrarySection(tab, offset: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(index == 0 ? theme.inkFaint : theme.accent)
                                    .frame(width: 30, height: 34)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == 0)
                            Button {
                                moveLibrarySection(tab, offset: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(index == orderedLibrarySections.count - 1 ? theme.inkFaint : theme.accent)
                                    .frame(width: 30, height: 34)
                            }
                            .buttonStyle(.plain)
                            .disabled(index == orderedLibrarySections.count - 1)
                            Toggle("", isOn: Binding(
                                get: { !repository.preferences.hiddenLibrarySections.contains(tab.rawValue) },
                                set: { setLibrarySection(tab, isVisible: $0) }
                            ))
                            .labelsHidden()
                            .tint(theme.accent)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                    }
                }
            }
        }
    }

    private var orderedLibrarySections: [LibraryTab] {
        var order = repository.preferences.librarySectionOrder.compactMap { LibraryTab(rawValue: $0) }
        for tab in LibraryTab.appleMusicCategories where !order.contains(tab) {
            order.append(tab)
        }
        return order
    }

    private func moveLibrarySection(_ tab: LibraryTab, offset: Int) {
        var order = orderedLibrarySections
        guard let index = order.firstIndex(of: tab),
              order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        repository.updatePreferences { $0.librarySectionOrder = order.map(\.rawValue) }
    }

    private func setLibrarySection(_ tab: LibraryTab, isVisible: Bool) {
        repository.updatePreferences { prefs in
            var hidden = Set(prefs.hiddenLibrarySections)
            if isVisible {
                hidden.remove(tab.rawValue)
            } else {
                hidden.insert(tab.rawValue)
            }
            prefs.hiddenLibrarySections = Array(hidden)
            if prefs.librarySectionOrder.isEmpty {
                prefs.librarySectionOrder = LibraryTab.appleMusicCategories.map(\.rawValue)
            }
        }
    }

    // MARK: - 4. Appearance

    private func appearanceSection(prefs: SnoozyPreferences) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Appearance", icon: "paintpalette.fill")

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                HStack {
                    Text("Accent Color")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Menu {
                        ForEach(PaletteSeed.allCases, id: \.self) { seed in
                            Button {
                                repository.updatePreferences { $0.paletteSeed = seed }
                            } label: {
                                HStack {
                                    Text(seed.label)
                                    if prefs.paletteSeed == seed {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(shortPaletteLabel(prefs.paletteSeed))
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                rowDivider

                HStack {
                    Text("Glass Style")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Menu {
                        ForEach(GlassMode.allCases, id: \.self) { mode in
                            Button {
                                repository.updatePreferences { $0.glassMode = mode }
                            } label: {
                                HStack {
                                    Text(shortGlassLabel(mode))
                                    if prefs.glassMode == mode {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(shortGlassLabel(prefs.glassMode))
                                .font(SnoozyTypography.body(14, bold: true))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                rowDivider

                Toggle(
                    isOn: Binding(
                        get: { prefs.motionMode == .reduced },
                        set: { reduced in
                            repository.updatePreferences { $0.motionMode = reduced ? .reduced : .full }
                        }
                    )
                ) {
                    Text("Reduce Motion")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                }
                .tint(theme.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
            }
        }
    }

    // MARK: - 5. Audio & Effects

    private func audioAndEffectsSection(prefs: SnoozyPreferences) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Audio & Effects", icon: "waveform")

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                Button {
                    showEqualizerSheet = true
                } label: {
                    HStack {
                        Text("Equalizer")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                        Spacer()
                        Text(prefs.equalizerEnabled ? "On" : "Off")
                            .font(SnoozyTypography.body(14, bold: true))
                            .foregroundStyle(prefs.equalizerEnabled ? theme.accent : theme.inkMuted)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.inkFaint)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                rowDivider

                Toggle(
                    isOn: Binding(
                        get: { prefs.auraBackdropEnabled },
                        set: { enabled in repository.updatePreferences { $0.auraBackdropEnabled = enabled } }
                    )
                ) {
                    Text("Artwork Aura")
                        .font(SnoozyTypography.body(15, bold: true))
                        .foregroundStyle(theme.ink)
                }
                .tint(theme.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)

                if prefs.auraBackdropEnabled {
                    rowDivider

                    Toggle(
                        isOn: Binding(
                            get: { prefs.audioReactiveAuraEnabled },
                            set: { enabled in repository.updatePreferences { $0.audioReactiveAuraEnabled = enabled } }
                        )
                    ) {
                        Text("Audio-Reactive Visualizer")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                    }
                    .tint(theme.accent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)

                    rowDivider

                    VStack(spacing: 6) {
                        HStack {
                            Text("Aura Intensity")
                                .font(SnoozyTypography.body(14, bold: true))
                                .foregroundStyle(theme.ink)
                            Spacer()
                            Text("\(Int((prefs.auraBackdropIntensity * 100).rounded()))%")
                                .font(SnoozyTypography.caption(12, bold: true))
                                .foregroundStyle(theme.accent)
                        }
                        Slider(
                            value: Binding(
                                get: { prefs.auraBackdropIntensity },
                                set: { val in repository.updatePreferences { $0.auraBackdropIntensity = val } }
                            ),
                            in: 0.1...1.0
                        )
                        .tint(theme.accent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: - 6. Storage

    private func storageSection(prefs: SnoozyPreferences) -> some View {
        let totalListeningSeconds = repository.listeningSessions.reduce(Int64(0)) { $0 + $1.durationSeconds }
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Storage", icon: "internaldrive.fill")

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                statRow(label: "Songs", value: "\(repository.tracks.count)", showDivider: false)
                statRow(label: "Albums", value: "\(repository.albums.count)", showDivider: true)
                statRow(label: "Playlists", value: "\(repository.playlists.count)", showDivider: true)
                statRow(label: "Favorites", value: "\(repository.favoriteTrackIds.count)", showDivider: true)
                statRow(label: "Listening Time", value: SnoozyFormat.formatDuration(Double(totalListeningSeconds)), showDivider: true)

                rowDivider

                Button {
                    showClearHistoryAlert = true
                } label: {
                    HStack {
                        Text("Clear Listening History")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.danger)
                        Spacer()
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.danger)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 7. About Snoozy

    private func aboutSection(prefs: SnoozyPreferences) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("About Snoozy", icon: "info.circle.fill")

            SnoozyGroupedCard(theme: theme, preferences: prefs) {
                statRow(
                    label: "Version",
                    value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.4.1",
                    showDivider: false
                )
                statRow(label: "Mode", value: "Local Library + Free Streaming", showDivider: true)

                rowDivider

                Button {
                    showErrorLogSheet = true
                } label: {
                    HStack {
                        Text("Error Log")
                            .font(SnoozyTypography.body(15, bold: true))
                            .foregroundStyle(theme.ink)
                        Spacer()
                        Text("\(repository.errorLog.count)")
                            .font(SnoozyTypography.body(14, bold: true))
                            .foregroundStyle(theme.inkMuted)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.inkFaint)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.accent)
            Text(title)
                .font(SnoozyTypography.headline(15))
                .foregroundStyle(theme.inkMuted)
        }
        .padding(.horizontal, 4)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(theme.isDark ? 0.08 : 0.14))
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    private func statRow(label: String, value: String, showDivider: Bool) -> some View {
        VStack(spacing: 0) {
            if showDivider {
                rowDivider
            }
            HStack {
                Text(label)
                    .font(SnoozyTypography.body(15, bold: false))
                    .foregroundStyle(theme.ink)
                Spacer()
                Text(value)
                    .font(SnoozyTypography.body(14, bold: true))
                    .foregroundStyle(theme.inkMuted)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
        }
    }

    private func crossfadeLabel(prefs: SnoozyPreferences) -> String {
        let value = crossfadeDraft ?? prefs.automixCrossfadeSeconds
        return String(format: "%.1f s", value)
    }

    private func shortGlassLabel(_ mode: GlassMode) -> String {
        switch mode {
        case .liquidGlass: return "Liquid Glass"
        case .frosted: return "Frosted"
        case .reduceTransparency: return "Solid"
        }
    }

    private func shortPaletteLabel(_ seed: PaletteSeed) -> String {
        switch seed {
        case .emerald: return "Emerald"
        case .dynamicArtwork: return "Artwork"
        case .cyan: return "Cyan"
        case .violet: return "Violet"
        case .rose: return "Rose"
        case .amber: return "Amber"
        }
    }
}

public struct DiagnosticsLogSheetView: View {
    @ObservedObject public var repository: LibraryRepository
    public let theme: SnoozyThemeColors
    public let preferences: SnoozyPreferences
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        NavigationStack {
            Group {
                if repository.errorLog.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(theme.accent)
                        Text("No errors recorded")
                            .font(SnoozyTypography.headline(16))
                            .foregroundStyle(theme.ink)
                    }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(repository.errorLog) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.category)
                                        .font(SnoozyTypography.caption(11, bold: true))
                                        .foregroundStyle(theme.danger)
                                    Text(item.message)
                                        .font(SnoozyTypography.footnote(13))
                                        .foregroundStyle(theme.ink)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .liquidGlassSurface(
                                    cornerRadius: 14,
                                    glassMode: preferences.glassMode,
                                    refractionIntensity: preferences.refractionIntensity * 0.6,
                                    tintColor: theme.danger
                                )
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("Error Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !repository.errorLog.isEmpty {
                        Button("Clear") {
                            repository.clearErrorLog()
                        }
                        .foregroundStyle(theme.danger)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(theme.accent)
                }
            }
        }
    }
}
