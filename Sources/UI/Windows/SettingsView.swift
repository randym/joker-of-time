import SwiftUI
import AppKit
import AppCore

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var credentials = CredentialsManager.shared
    @ObservedObject private var settingsWindow = SettingsWindowController.shared
    @State private var credentialsUsername: String = ""
    @State private var credentialsPassword: String = ""
    @State private var loginFromRead = false
    @FocusState private var credentialsUsernameFocused: Bool

    private var workdayHoursBinding: Binding<Double> {
        Binding(
            get: { settings.workdayHours },
            set: { newValue in
                let clamped = min(12, max(4, newValue))
                let rounded = (clamped * 2).rounded() / 2
                settings.workdayHours = rounded
                settings.save()
                SessionManager.shared.workdayChanged()
            }
        )
    }

    private var appIcon: NSImage? {
        var icon: NSImage?
        if let url = Bundle.main.url(forResource: "JokerOfTime", withExtension: "icns"),
           let img = NSImage(contentsOf: url) { icon = img }
        if icon == nil, AppEnvironment.isLocal {
            let devPaths = [
                FileManager.default.currentDirectoryPath + "/assets/JokerOfTime.icns",
                (Bundle.main.bundlePath as NSString).deletingLastPathComponent + "/../../assets/JokerOfTime.icns",
            ]
            for p in devPaths {
                let url = URL(fileURLWithPath: (p as NSString).standardizingPath)
                if FileManager.default.fileExists(atPath: url.path), let img = NSImage(contentsOf: url) {
                    icon = img
                    break
                }
            }
        }
        if icon == nil { icon = NSImage(named: "JokerOfTime") ?? NSImage(named: "AppIcon") }
        return icon ?? NSApplication.shared.applicationIconImage
    }

    private let headerIconSize: CGFloat = 48

    private func applyPendingFocus(_ proxy: ScrollViewProxy) {
        guard settingsWindow.credentialsFocusPending else { return }
        settingsWindow.credentialsFocusPending = false
        credentialsUsernameFocused = true
        withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo("credentialsSection") }
    }

    /// The fields as Settings appears: both empty, then the login from a fresh read once one succeeds, marked as read; a
    /// failed read fills nothing. The read can wait on a keychain prompt: a login typed meanwhile is kept, unmarked.
    private func fillCredentials() {
        credentialsUsername = ""
        credentialsPassword = ""
        loginFromRead = false
        publishCredentials()
        CredentialsManager.shared.load { read in
            guard let login = read.loginToShow, credentialsUsername.isEmpty else { return }
            credentialsUsername = login
            loginFromRead = true
            publishCredentials()
        }
    }

    private func publishCredentials() {
        SettingsWindowController.shared.setCurrentCredentials(
            username: credentialsUsername, password: credentialsPassword, loginFromRead: loginFromRead
        )
    }

    /// Only an app bundle can be opened again: `yarn start` runs the bare binary, started again by hand.
    private var canRestart: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    /// Quits, and a shell opens the bundle again once this process has ended: the launch's single-instance check would
    /// quit a copy opened while this one still runs. A shell that can't start leaves the app running.
    private func restart() {
        AppLogger.info("User: Settings Restart now")
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = [
            "-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
            Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier)
        ]
        do {
            try relaunch.run()
        } catch {
            AppLogger.error("Settings: restart could not start its shell: \(error)")
            return
        }
        NSApplication.shared.terminate(nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                if let img = appIcon {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: headerIconSize, height: headerIconSize)
                        .clipShape(RoundedRectangle(cornerRadius: headerIconSize * 0.2237))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.string("settings.title"))
                        .font(.title2)
                        .bold()
                    Text(L10n.string("settings.subtitle"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 24)
            .padding(.horizontal, 28)
            .padding(.bottom, 16)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Account (production + local)
                        GroupBox(L10n.string("settings.section.account")) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L10n.string("credentials.title"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(L10n.string("settings.credentials_help"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(L10n.string("credentials.login_id"))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    TextField(L10n.string("credentials.login_id"), text: $credentialsUsername)
                                        .textFieldStyle(.roundedBorder)
                                        .focused($credentialsUsernameFocused)
                                        .onChange(of: credentialsUsername) { _ in publishCredentials() }
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(L10n.string("credentials.password"))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    SecureField(L10n.string("credentials.password"), text: $credentialsPassword, prompt: Text(credentials.hasStoredCredentials ? L10n.string("credentials.masked") : L10n.string("credentials.password")))
                                        .textFieldStyle(.roundedBorder)
                                        .onChange(of: credentialsPassword) { _ in publishCredentials() }
                                }
                                if let status = credentials.keychainErrorMessage {
                                    Text(status)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onAppear { fillCredentials() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("credentialsSection")

                        // Automation (production + local)
                        GroupBox(L10n.string("settings.section.automation")) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L10n.string("settings.hours_per_day"))
                                    .font(.subheadline)
                                HStack(alignment: .center, spacing: 8) {
                                    Text(L10n.string("format.hours", settings.workdayHours))
                                        .frame(minWidth: 36, alignment: .trailing)
                                    Stepper("", value: workdayHoursBinding, in: 4...12, step: 0.5)
                                }
                                Text(L10n.string("settings.workday_help"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        // App (production + local)
                        GroupBox(L10n.string("settings.section.app")) {
                            VStack(alignment: .leading, spacing: 6) {
                                Toggle(isOn: Binding(
                                    get: { settings.runOnLogin },
                                    set: { newValue in
                                        settings.runOnLogin = newValue
                                        settings.save()
                                        if !AppEnvironment.isLocal {
                                            LoginItemManager.shared.setEnabled(newValue)
                                        }
                                    }
                                )) {
                                    Text(L10n.string("settings.launch_at_login"))
                                }
                                Text(L10n.string("settings.launch_at_login_help"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        // Language (production + local)
                        GroupBox(L10n.string("settings.section.language")) {
                            VStack(alignment: .leading, spacing: 6) {
                                Picker(L10n.string("settings.section.language"), selection: Binding(
                                    get: { settings.language },
                                    set: { newValue in
                                        AppLogger.info("User: Settings language \(newValue.rawValue)")
                                        settings.language = newValue
                                        settings.save()
                                    }
                                )) {
                                    ForEach(LanguageChoice.allCases, id: \.self) { choice in
                                        Text(L10n.string("settings.language.\(choice.rawValue)")).tag(choice)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .fixedSize()
                                Text(L10n.string("settings.language_restart_help"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if canRestart {
                                    Button(L10n.string("settings.restart_now")) { restart() }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if AppEnvironment.isLocal {
                            GroupBox(L10n.string("settings.diagnostics")) {
                                Picker(L10n.string("settings.log_level"), selection: Binding(
                                    get: { settings.logLevel },
                                    set: { newValue in
                                        settings.logLevel = newValue
                                        settings.save()
                                    }
                                )) {
                                    ForEach(LogLevel.allCases) { level in
                                        Text(L10n.string("settings.log_level.\(level.rawValue)")).tag(level)
                                    }
                                }
                                .pickerStyle(.menu)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                    .onAppear { applyPendingFocus(proxy) }
                    .onChange(of: settingsWindow.credentialsFocusPending) { _ in applyPendingFocus(proxy) }
                }
            }

            Divider()

            HStack {
                Spacer()
                Button(L10n.string("settings.close")) {
                    AppLogger.info("User: Settings Close tapped")
                    NSApplication.shared.keyWindow?.close()
                }
                .keyboardShortcut(.cancelAction)
                .padding(12)
                .padding(.trailing, 12)
            }
        }
        .frame(minWidth: 480, minHeight: 380)
    }
}

