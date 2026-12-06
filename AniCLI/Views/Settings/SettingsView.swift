import SwiftUI

struct SettingsView: View {
    @AppStorage(Prefs.defaultMode) private var defaultMode: AudioMode = .sub
    @AppStorage(Prefs.preferredQuality) private var preferredQuality = QualityOption.best.rawValue
    @AppStorage(Prefs.subtitlesEnabled) private var subtitlesEnabled = true
    @AppStorage(Prefs.subtitleScale) private var subtitleScale = 1.0
    @AppStorage(Prefs.autoplayNext) private var autoplayNext = true
    @AppStorage(Prefs.showSkipButtons) private var showSkipButtons = true
    @AppStorage(Prefs.autoSkipIntros) private var autoSkipIntros = false
    @AppStorage(Prefs.siteAddress) private var siteAddress = ""
    @State private var siteDraft = ""
    @State private var showChallenge = false
    @State private var cookiesCleared = false

    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Playback") {
                    Picker("Audio", selection: $defaultMode) {
                        ForEach(AudioMode.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Quality", selection: $preferredQuality) {
                        ForEach(QualityOption.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Toggle("Autoplay Next Episode", isOn: $autoplayNext)
                }

                Section {
                    Toggle("Show Skip Buttons", isOn: $showSkipButtons)
                    Toggle("Skip Automatically", isOn: $autoSkipIntros)
                        .disabled(!showSkipButtons)
                } header: {
                    Text("Openings & Endings")
                } footer: {
                    Text("Timestamps come from the AniSkip community database and aren’t available for every show.")
                }

                Section("Subtitles") {
                    Toggle("Show Subtitles", isOn: $subtitlesEnabled)
                    VStack(alignment: .leading) {
                        Text("Size")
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

                Section {
                    LabeledContent("Site") {
                        TextField(SiteAddress.defaultHost, text: $siteDraft)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit(applySiteDraft)
                    }
                    if !siteAddress.isEmpty {
                        Button("Use Default Site", systemImage: "arrow.uturn.backward") {
                            SiteAddress.reset()
                            siteDraft = ""
                        }
                    }
                    Button("Verify in Browser", systemImage: "checkmark.shield") { showChallenge = true }
                    Button("Reset Site Cookies", systemImage: "trash", role: .destructive) {
                        SafariHTTPClient.clearCookies(for: SiteAddress.currentHost)
                        cookiesCleared = true
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text(cookiesCleared
                         ? "Cookies cleared."
                         : "The app follows the site when it moves to a new domain. If it shows a Cloudflare check, verify once here: the app uses the same Safari network stack, so the clearance carries over.")
                }

                Section {
                    LabeledContent("Version", value: version)
                    LabeledContent("Provider", value: SiteAddress.currentHost)
                } header: {
                    Text("About")
                } footer: {
                    Text("AniCLI is a native port of the ani-cli scraper. It hosts no content; it only plays what the provider site serves.")
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showChallenge) {
                CloudflareChallengeView(onSolved: {})
            }
            .onAppear { siteDraft = siteAddress }
            .onChange(of: siteAddress) { _, newValue in siteDraft = newValue }
        }
    }

    private func applySiteDraft() {
        if let origin = SiteAddress.normalized(siteDraft), let host = origin.host() {
            siteAddress = origin.port.map { "\(host):\($0)" } ?? host
        } else {
            SiteAddress.reset()
        }
        siteDraft = siteAddress
    }
}
