#if os(macOS)
import SwiftUI

/// Settings, a tab to each part, as Mac apps have them.
struct MacSettingsView: View {
    var body: some View {
        TabView {
            Tab("Playback", systemImage: "play.circle") { PlaybackSettings() }
            Tab("Subtitles", systemImage: "captions.bubble") { SubtitleSettings() }
            Tab("Sources", systemImage: "antenna.radiowaves.left.and.right") { SourceSettings() }
            Tab("Library", systemImage: "rectangle.stack") { LibrarySettings() }
        }
        .frame(width: 520)
    }
}

private struct PlaybackSettings: View {
    @AppStorage(Prefs.defaultMode) private var mode: AudioMode = .sub
    @AppStorage(Prefs.preferredQuality) private var quality = QualityOption.best.rawValue
    @AppStorage(Prefs.autoplayNext) private var playsNext = true
    @AppStorage(Prefs.showSkipButtons) private var showsSkip = true
    @AppStorage(Prefs.autoSkipIntros) private var skipsByItself = false

    var body: some View {
        Form {
            Section {
                Picker("Audio", selection: $mode) {
                    Text("Japanese, with Subtitles").tag(AudioMode.sub)
                    Text("English Dub").tag(AudioMode.dub)
                }
                Picker("Quality", selection: $quality) { ForEach(QualityOption.allCases) { Text($0.label).tag($0.rawValue) } }
                Toggle("Play the next episode automatically", isOn: $playsNext)
            }
            Section {
                Toggle("Offer to skip openings and endings", isOn: $showsSkip)
                Toggle("Skip them automatically", isOn: $skipsByItself)
            } footer: {
                Note("Where they are comes from the AniSkip community, which doesn’t know every show.")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true) // (the window's as tall as it is)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SubtitleSettings: View {
    @AppStorage(Prefs.subtitlesEnabled) private var isOn = true
    @AppStorage(Prefs.subtitleScale) private var scale = 1.0

    var body: some View {
        Form {
            Section {
                Toggle("Show subtitles", isOn: $isOn)
                LabeledContent("Size") {
                    HStack(spacing: 8) {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                        Slider(value: $scale, in: 0.7...1.6, step: 0.1).labelsHidden().frame(width: 200)
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                    }
                }
                .disabled(!isOn)
            }
            Section {
                SubtitleText(text: "The quick brown fox jumps over the lazy dog.", scale: scale)
                    .frame(maxWidth: .infinity, minHeight: 96)
                    .background(LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.3), .black], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 10, style: .continuous))
                    .opacity(isOn ? 1 : 0.4)
            } footer: {
                Note("Shows whose subtitles are styled keep their own fonts and colours.")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true) // (the window's as tall as it is)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SourceSettings: View {
    @AppStorage(Prefs.preferredSource) private var preferred: Source = .hianime

    var body: some View {
        Form {
            Section {
                Picker("Preferred source", selection: $preferred) { ForEach(Source.allCases) { Text($0.name).tag($0) } }
            } footer: {
                Note("Shows play from this one first. The others take over when it doesn’t answer or doesn’t have a show.")
            }
            Section("Sites") { ForEach(Source.allCases) { Site(source: $0) } }
        }
        .formStyle(.grouped)
        .scrollDisabled(true) // (the window's as tall as it is)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Where a source is, the check it may want, and its cookies.
    private struct Site: View {
        let source: Source
        @AppStorage private var address: String
        @State private var draft = ""
        @State private var showsCheck = false
        @State private var isReset = false

        init(source: Source) {
            self.source = source
            _address = AppStorage(wrappedValue: "", SiteAddress.key(source))
        }

        var body: some View {
            LabeledContent(source.name) {
                HStack(spacing: 8) {
                    TextField(source.name, text: $draft, prompt: Text(source.defaultHost))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .frame(width: 190)
                        .onSubmit { SiteAddress.set(draft, for: source); draft = address }
                    Menu {
                        Button("Verify in Browser…") { showsCheck = true }
                        Button(isReset ? "Cookies Cleared" : "Clear Cookies") { SafariHTTPClient.clearCookies(for: SiteAddress.currentHost(for: source)); isReset = true }.disabled(isReset)
                        if !address.isEmpty { Button("Use the Usual Address") { SiteAddress.reset(source); draft = "" } }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
                }
            }
            .sheet(isPresented: $showsCheck) { CloudflareChallengeView(source: source, onSolved: {}) }
            .onAppear { draft = address }
            .onChange(of: address) { draft = address }
        }
    }
}

private struct LibrarySettings: View {
    @AppStorage(Prefs.seriesCovers) private var seriesCovers = true
    @Environment(DownloadStore.self) private var downloads
    @State private var asksToRemove = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    var body: some View {
        Form {
            Section {
                Toggle("One poster for every season of a series", isOn: $seriesCovers)
            } footer: {
                Note("From TheTVDB. Turned off, lists show each season’s poster from the site it’s on.")
            }
            Section("Downloads") {
                LabeledContent("Storage used") {
                    HStack(spacing: 10) {
                        Text(ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file)).foregroundStyle(.secondary)
                        Button("Remove All…") { asksToRemove = true }.disabled(downloads.items.isEmpty)
                    }
                }
            }
            Section { LabeledContent("Version", value: version) } footer: {
                Note("SciRoo hosts nothing: it plays what the sites serve.")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true) // (the window's as tall as it is)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Remove all downloads?", isPresented: $asksToRemove) { Button("Remove All", role: .destructive) { downloads.removeAll() } }
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
}
#endif
