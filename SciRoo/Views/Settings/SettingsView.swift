#if os(iOS)
import SwiftUI

struct SettingsView: View {
    @AppStorage(Prefs.defaultMode) private var defaultMode: AudioMode = .sub
    @AppStorage(Prefs.preferredQuality) private var preferredQuality = QualityOption.best.rawValue
    @AppStorage(Prefs.subtitlesEnabled) private var subtitlesEnabled = true
    @AppStorage(Prefs.subtitleScale) private var subtitleScale = 1.0
    @AppStorage(Prefs.autoplayNext) private var autoplayNext = true
    @AppStorage(Prefs.showSkipButtons) private var showSkipButtons = true
    @AppStorage(Prefs.autoSkipIntros) private var autoSkipIntros = false
    @AppStorage(Prefs.preferredSource) private var preferredSource: Source = .hianime
    @AppStorage(Prefs.seriesCovers) private var seriesCovers = true
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemoveDownloads = false

    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    /// Room for two columns: unfolded, every setting's on the screen at once.
    @State private var isWide = false

    var body: some View {
        NavigationStack {
            Group {
                if isWide {
                    HStack(spacing: 0) {
                        Form { watching }.contentMargins(.trailing, 10, for: .scrollContent)
                        Form { sources }.contentMargins(.leading, 10, for: .scrollContent)
                    }
                    .background(Color(.systemGroupedBackground))
                } else {
                    Form {
                        watching
                        sources
                    }
                }
            }
            .listSectionSpacing(.compact)
            .contentMargins(.top, 8, for: .scrollContent)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // a sheet over whichever tab it was opened from
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > 600 } action: { isWide = $0 } // (iPhone Duo's open screen: each column as wide as all of it closed)
    }

    /// Playing: sound and picture, openings, subtitles.
    @ViewBuilder
    private var watching: some View {
        Section("Playback") {
            Picker(selection: $defaultMode) {
                ForEach(AudioMode.allCases) { Text($0.label).tag($0) }
            } label: { SettingLabel(title: "Audio", symbol: "waveform", color: .pink) }
            Picker(selection: $preferredQuality) {
                ForEach(QualityOption.allCases) { Text($0.label).tag($0.rawValue) }
            } label: { SettingLabel(title: "Quality", symbol: "sparkles.tv", color: .indigo) }
            Toggle(isOn: $autoplayNext) { SettingLabel(title: "Autoplay Next", symbol: "forward.end.fill", color: .blue) }
        }

        Section {
            Toggle(isOn: $showSkipButtons) { SettingLabel(title: "Show Skip Buttons", symbol: "forward.fill", color: .orange) }
            Toggle(isOn: $autoSkipIntros) { SettingLabel(title: "Skip Automatically", symbol: "bolt.fill", color: .yellow) }
        } header: {
            Text("Openings & Endings")
        } footer: {
            Text("Timestamps come from the AniSkip community database and aren’t available for every show.")
        }

        Section("Subtitles") {
            Toggle(isOn: $subtitlesEnabled) { SettingLabel(title: "Show Subtitles", symbol: "captions.bubble.fill", color: .teal) }
            VStack(alignment: .leading) {
                SettingLabel(title: "Size", symbol: "textformat.size", color: .gray)
                Slider(value: $subtitleScale, in: 0.7...1.6, step: 0.1) {
                    Text("Subtitle Size")
                } minimumValueLabel: {
                    Image(systemName: "textformat.size.smaller")
                } maximumValueLabel: {
                    Image(systemName: "textformat.size.larger")
                }
            }
            .disabled(!subtitlesEnabled)
            SubtitleText(text: "The quick brown fox jumps over the lazy dog.", scale: subtitleScale)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(.black, in: .rect(cornerRadius: 10))
        }
    }

    /// Where it comes from and where it's kept.
    @ViewBuilder
    private var sources: some View {
        Section {
            Picker(selection: $preferredSource) {
                ForEach(Source.allCases) { Text($0.name).tag($0) }
            } label: { SettingLabel(title: "Preferred", symbol: "antenna.radiowaves.left.and.right", color: .green) }
            NavigationLink { SourcesConnectionView() } label: { SettingLabel(title: "Sites & Verification", symbol: "checkmark.shield.fill", color: .blue) }
        } header: {
            Text("Sources")
        } footer: {
            Text("Search lists each show once across every source. Episodes and playback come from the preferred source, and the others take over when it doesn’t answer or doesn’t have the show.")
        }

        Section {
            Toggle(isOn: $seriesCovers) { SettingLabel(title: "Series Covers", symbol: "photo.stack.fill", color: .purple) }
        } header: {
            Text("Appearance")
        } footer: {
            Text("Shows are listed with their series’ poster from TheTVDB, the same for every season. Turn this off for each listing’s own poster from the site. A show’s page always shows its season’s own.")
        }

        Section {
            LabeledContent { Text(ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file)) } label: { SettingLabel(title: "Storage Used", symbol: "internaldrive.fill", color: .gray) }
            Button("Remove All Downloads", systemImage: "trash", role: .destructive) {
                confirmRemoveDownloads = true
            }
            .tint(.red) // its icon too
            .disabled(downloads.items.isEmpty)
        } header: {
            Text("Downloads")
        } footer: {
            Text("Downloads use the Quality setting above, carry on in the background, and keep their subtitles and skip times for watching offline.")
        }
        .confirmationDialog("Remove all downloads?", isPresented: $confirmRemoveDownloads, titleVisibility: .visible) {
            Button("Remove All Downloads", role: .destructive) { downloads.removeAll() }
        }

        Section {
            LabeledContent { Text(version) } label: { SettingLabel(title: "Version", symbol: "info.circle.fill", color: .gray) }
        } header: {
            Text("About")
        } footer: {
            Text("SciRoo is a native port of the ani-cli scrapers. It hosts no content; it only plays what the source sites serve.")
        }
    }
}

/// A setting's name beside its symbol on a coloured tile, as iOS's own settings have them.
private struct SettingLabel: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color.gradient, in: .rect(cornerRadius: 7, style: .continuous))
        }
    }
}

/// Each source's address, Cloudflare verification and cookies, on one page.
private struct SourcesConnectionView: View {
    var body: some View {
        Form {
            ForEach(Source.allCases) { source in
                SourceConnectionSection(source: source)
            }
        }
        .navigationTitle("Sites & Verification")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Address, Cloudflare verification and cookies for one source.
private struct SourceConnectionSection: View {
    let source: Source
    @AppStorage private var siteAddress: String
    @State private var siteDraft = ""
    @State private var showChallenge = false
    @State private var cookiesCleared = false

    init(source: Source) {
        self.source = source
        _siteAddress = AppStorage(wrappedValue: "", SiteAddress.key(source))
    }

    var body: some View {
        Section {
            LabeledContent("Site") {
                TextField(source.defaultHost, text: $siteDraft)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit {
                        SiteAddress.set(siteDraft, for: source)
                        siteDraft = siteAddress
                    }
            }
            if !siteAddress.isEmpty {
                Button("Use Default Site", systemImage: "arrow.uturn.backward") {
                    SiteAddress.reset(source)
                    siteDraft = ""
                }
            }
            Button("Verify in Browser", systemImage: "checkmark.shield") { showChallenge = true }
            Button("Reset Site Cookies", systemImage: "trash", role: .destructive) {
                SafariHTTPClient.clearCookies(for: SiteAddress.currentHost(for: source))
                cookiesCleared = true
            }
        } header: {
            Text(source.name)
        } footer: {
            Text(cookiesCleared
                 ? "Cookies cleared."
                 : "Follows the site when it moves to a new domain. If it shows a Cloudflare check, verify once here: the app uses the same Safari network stack, so the clearance carries over.")
        }
        .sheet(isPresented: $showChallenge) {
            CloudflareChallengeView(source: source, onSolved: {})
        }
        .onAppear { siteDraft = siteAddress }
        .onChange(of: siteAddress) { _, newValue in siteDraft = newValue }
    }
}
#endif
