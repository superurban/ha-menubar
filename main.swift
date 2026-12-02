import SwiftUI
import AppKit
import ServiceManagement
import Security

// MARK: - Data model

struct HAState: Decodable, Identifiable, Hashable {
    let entity_id: String
    let state: String
    let attributes: Attr
    var id: String { entity_id }

    struct Attr: Decodable, Hashable {
        let friendly_name: String?
        let unit_of_measurement: String?
        let device_class: String?
        let brightness: Int?
    }

    var name: String { attributes.friendly_name ?? entity_id }
    var domain: String { String(entity_id.prefix(while: { $0 != "." })) }
    static let switchDomains: Set<String> = ["light", "switch", "input_boolean"]
    static func isSwitchable(_ id: String) -> Bool {
        switchDomains.contains(String(id.prefix(while: { $0 != "." })))
    }
    var isSwitchable: Bool { HAState.isSwitchable(entity_id) }
    var isOn: Bool { state == "on" }
    /// Brightness in percent (only dimmable lights that are on)
    var brightnessPercent: Int? {
        guard domain == "light", isOn, let b = attributes.brightness else { return nil }
        return Int((Double(b) / 255 * 100).rounded())
    }
    func withState(_ s: String) -> HAState { HAState(entity_id: entity_id, state: s, attributes: attributes) }
    var isUnavailable: Bool { state == "unavailable" || state == "unknown" }

    var value: String {
        if isUnavailable { return "–" }
        if isSwitchable {
            if !isOn { return String(localized: "Off") }
            return brightnessPercent.map { "\($0) %" } ?? String(localized: "On")
        }
        if entity_id.hasPrefix("binary_sensor.") { return state == "on" ? String(localized: "On") : String(localized: "Off") }
        if let d = Double(state) {
            let f = NumberFormatter()
            let digits = abs(d) >= 100 ? 0 : 1
            f.maximumFractionDigits = digits
            let p = pow(10.0, Double(digits))
            var r = (d * p).rounded() / p
            if r == 0 { r = 0 }   // -0 → 0
            return f.string(from: NSNumber(value: r)) ?? state
        }
        return state
    }
    var unit: String { isUnavailable ? "" : (attributes.unit_of_measurement ?? "") }
    var display: String { unit.isEmpty ? value : "\(value) \(unit)" }

    /// SF Symbol matching the device_class
    var symbol: String {
        if isSwitchable {
            if domain == "light" { return isOn ? "lightbulb.fill" : "lightbulb" }
            return "power"
        }
        switch attributes.device_class ?? "" {
        case "temperature": return "thermometer.medium"
        case "humidity", "moisture": return "humidity.fill"
        case "power", "apparent_power": return "bolt.fill"
        case "energy": return "bolt.circle.fill"
        case "battery":
            // Fill level in quarters; binary battery sensors have no number
            let level = Double(state).map { min(100, max(0, Int(($0 / 25).rounded()) * 25)) } ?? 100
            return "battery.\(level)percent"
        case "illuminance": return "sun.max.fill"
        case "pressure", "atmospheric_pressure": return "gauge.with.dots.needle.33percent"
        case "co2", "carbon_dioxide", "volatile_organic_compounds", "pm25", "pm10", "aqi": return "aqi.medium"
        case "voltage", "current": return "powerplug.fill"
        case "door", "garage_door", "opening": return "door.left.hand.open"
        case "window": return "window.vertical.open"
        case "motion", "occupancy", "presence": return "figure.walk"
        case "gas": return "flame.fill"
        case "water": return "drop.fill"
        case "wind_speed": return "wind"
        case "precipitation", "precipitation_intensity": return "cloud.rain.fill"
        case "monetary": return "eurosign"
        case "signal_strength": return "wifi"
        case "duration": return "timer"
        case "timestamp", "date": return "calendar"
        default: return entity_id.hasPrefix("binary_sensor.") ? "circle.lefthalf.filled" : "sensor.fill"
        }
    }
}

enum ConnectionStatus: Equatable {
    case unknown, connecting, connected, failed(String)
}

// MARK: - Keychain

/// The access token lives in the login keychain. Only if the keychain is refused does
/// the app fall back to the unencrypted preferences (see Model.storeToken)
enum TokenStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "io.github.superurban.hamenubar",
         kSecAttrAccount as String: "access-token"]
    }

    enum LoadResult { case found(String), missing, denied }

    static func load() -> LoadResult {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(q as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data, let token = String(data: data, encoding: .utf8) else { return .missing }
            return .found(token)
        case errSecItemNotFound: return .missing
        default: return .denied
        }
    }

    /// Stores the token (an empty string removes it). Returns true on success.
    @discardableResult
    static func save(_ token: String) -> Bool {
        if token.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let value = [kSecValueData as String: Data(token.utf8)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }
}

// MARK: - Language

/// App language override. An empty code follows the system. Uses the same per-app
/// "AppleLanguages" preference as System Settings, which macOS reads at launch.
enum AppLanguage {
    static let all = [("en", "English"), ("zh-Hans", "简体中文"), ("es", "Español"), ("fr", "Français"), ("de", "Deutsch")]

    static var current: String {
        guard let id = Bundle.main.bundleIdentifier,
              let first = (UserDefaults.standard.persistentDomain(forName: id)?["AppleLanguages"] as? [String])?.first
        else { return "" }
        return all.first { first.hasPrefix($0.0.prefix(2)) }?.0 ?? ""
    }

    static func set(_ code: String) {
        if code.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
    }

    /// Reopens the app once this instance has quit
    @MainActor static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; open \"$0\"",
                       Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier)]
        guard (try? p.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}

// MARK: - Model

@MainActor
final class Model: ObservableObject {
    private let d = UserDefaults.standard

    @Published var url: String { didSet { d.set(url, forKey: "url") } }
    @Published var token: String { didSet { if token != oldValue { storeToken() } } }
    /// True while the token is kept unencrypted because the keychain was refused
    @Published var plainToken: Bool { didSet { d.set(plainToken, forKey: "plainToken") } }
    @Published var interval: Double { didSet { d.set(interval, forKey: "interval"); startTimer() } }
    @Published var selected: [String] { didSet { d.set(selected, forKey: "entities"); refresh() } }
    @Published var showIcon: Bool { didSet { d.set(showIcon, forKey: "showIcon") } }
    @Published var showUnits: Bool { didSet { d.set(showUnits, forKey: "showUnits") } }
    /// Only counts as configured once the setup assistant has been completed
    @Published var setupDone: Bool { didSet { d.set(setupDone, forKey: "setupDone") } }

    @Published var language = AppLanguage.current { didSet { AppLanguage.set(language) } }
    let launchLanguage = AppLanguage.current

    @Published var values: [String: HAState] = [:]
    @Published var allSensors: [HAState] = []
    @Published var status: ConnectionStatus = .unknown
    @Published var lastUpdate: Date?
    @Published var search = ""
    @Published var onlySelected = false
    @Published var setupStep = 0
    @Published var settingsTab = "general"

    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?

    init() {
        url = d.string(forKey: "url") ?? ""
        var denied = false
        let stored = d.string(forKey: "token")
        let plain = d.bool(forKey: "plainToken")
        plainToken = plain
        if plain {
            // Fallback chosen earlier: don't ask for the keychain on every launch
            token = stored ?? ""
        } else if let legacy = stored {
            // Versions up to 1.0 kept the token in the preferences: move it to the keychain,
            // and only delete the old copy once the keychain has accepted it
            token = legacy
            if TokenStore.save(legacy) { d.removeObject(forKey: "token") } else { denied = true }
        } else {
            switch TokenStore.load() {
            case .found(let t): token = t
            case .missing: token = ""
            case .denied: token = ""; denied = true
            }
        }
        let iv = d.double(forKey: "interval")
        interval = iv >= 5 ? iv : 30
        selected = d.stringArray(forKey: "entities") ?? []
        showIcon = d.object(forKey: "showIcon") as? Bool ?? true
        showUnits = d.object(forKey: "showUnits") as? Bool ?? true
        setupDone = d.bool(forKey: "setupDone")
        if denied { useFallback() }
        startTimer()
        refresh()
    }

    private func storeToken() {
        if !plainToken {
            if TokenStore.save(token) { d.removeObject(forKey: "token"); return }
            useFallback()
        }
        if token.isEmpty { d.removeObject(forKey: "token") } else { d.set(token, forKey: "token") }
    }

    /// Switches to the unencrypted preferences and tells the user
    private func useFallback() {
        plainToken = true
        if !token.isEmpty { d.set(token, forKey: "token") }
        DispatchQueue.main.async { Model.warnAboutFallback() }
    }

    private static func warnAboutFallback() {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = String(localized: "Keychain access denied")
        a.informativeText = String(localized: "Your access token will be stored unencrypted in the app's preferences. If the token field is empty, enter it again. You can retry the keychain in Settings.")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    /// Moves the token back into the keychain, or reads the one already there
    func retryKeychain() {
        if token.isEmpty {
            switch TokenStore.load() {
            case .found(let t): plainToken = false; token = t; refresh()
            case .missing: plainToken = false
            case .denied: Model.warnAboutFallback()
            }
        } else if TokenStore.save(token) {
            plainToken = false
            d.removeObject(forKey: "token")
        } else {
            Model.warnAboutFallback()
        }
    }

    var isConfigured: Bool { setupDone && !token.isEmpty && !url.isEmpty }

    var baseURL: String {
        var base = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if !base.isEmpty && !base.lowercased().hasPrefix("http") { base = "http://" + base }
        return base
    }

    var statusText: String {
        switch status {
        case .connected:
            if let t = lastUpdate { return String(localized: "Updated \(t.formatted(date: .omitted, time: .shortened))") }
            return String(localized: "Connected")
        case .connecting: return String(localized: "Connecting …")
        case .failed: return String(localized: "Unreachable")
        case .unknown: return isConfigured ? String(localized: "Waiting for data …") : String(localized: "Not set up")
        }
    }

    var filteredSensors: [HAState] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return allSensors.filter {
            (!onlySelected || selected.contains($0.entity_id)) &&
            (q.isEmpty || $0.name.lowercased().contains(q) || $0.entity_id.contains(q)
             || ($0.attributes.device_class ?? "").contains(q))
        }
    }

    func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: max(5, interval), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)   // keeps firing while a menu is open
        timer = t
    }

    private func request(_ path: String, post body: [String: String]? = nil) async throws -> Data {
        guard !baseURL.isEmpty, let u = URL(string: baseURL + "/" + path) else { throw HAError(String(localized: "Invalid URL")) }
        var req = URLRequest(url: u)
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        req.setValue("Bearer \(token.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 10
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch let e as URLError {
            switch e.code {
            case .cannotFindHost, .dnsLookupFailed: throw HAError(String(localized: "Server not found"))
            case .cannotConnectToHost: throw HAError(String(localized: "Cannot connect to server"))
            case .timedOut: throw HAError(String(localized: "Request timed out"))
            case .notConnectedToInternet: throw HAError(String(localized: "No network connection"))
            case .secureConnectionFailed, .serverCertificateUntrusted: throw HAError(String(localized: "Invalid SSL certificate"))
            default: throw HAError(e.localizedDescription)
            }
        }
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            switch h.statusCode {
            case 401: throw HAError(String(localized: "Invalid access token"))
            case 404: throw HAError(String(localized: "Not found – is the URL correct?"))
            default: throw HAError(String(localized: "Server error (HTTP \(h.statusCode))"))
            }
        }
        return data
    }

    /// Connects and loads the entity list. Returns true on success.
    @discardableResult
    func connect() async -> Bool {
        url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        status = .connecting
        do {
            let states = try JSONDecoder().decode([HAState].self, from: try await request("api/states"))
            allSensors = states
                .filter { $0.entity_id.hasPrefix("sensor.") || $0.entity_id.hasPrefix("binary_sensor.") || $0.isSwitchable }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            for s in allSensors where selected.contains(s.entity_id) { values[s.entity_id] = s }
            status = .connected
            lastUpdate = Date()
            startTimer()
            return true
        } catch {
            status = .failed(error.localizedDescription)
            return false
        }
    }

    func refresh() {
        let ids = selected
        guard isConfigured, !ids.isEmpty else { return }
        refreshTask?.cancel()
        refreshTask = Task {
            var failure: String?
            for id in ids {
                do {
                    let s = try JSONDecoder().decode(HAState.self, from: try await request("api/states/\(id)"))
                    if Task.isCancelled { return }
                    values[id] = s
                } catch {
                    if Task.isCancelled { return }
                    failure = error.localizedDescription
                }
            }
            if Task.isCancelled { return }
            status = failure.map { .failed($0) } ?? .connected
            lastUpdate = Date()
        }
    }

    /// Toggles a light/switch (optimistically, then syncs with Home Assistant)
    func switchToggle(_ id: String) {
        guard let s = sensor(id), s.isSwitchable, !s.isUnavailable else { return }
        let service = s.isOn ? "turn_off" : "turn_on"
        values[id] = s.withState(s.isOn ? "off" : "on")
        Task {
            do {
                _ = try await request("api/services/\(s.domain)/\(service)", post: ["entity_id": id])
                try? await Task.sleep(for: .milliseconds(700))
            } catch {
                status = .failed(error.localizedDescription)
            }
            refresh()
        }
    }

    func toggle(_ id: String) {
        if let i = selected.firstIndex(of: id) { selected.remove(at: i) } else { selected.append(id) }
    }

    func sensor(_ id: String) -> HAState? { values[id] ?? allSensors.first { $0.entity_id == id } }

    func openInBrowser(_ entity: String? = nil) {
        var s = baseURL
        if let e = entity { s += "/history?entity_id=\(e)" }
        if let u = URL(string: s) { NSWorkspace.shared.open(u) }
    }
}

struct HAError: LocalizedError {
    let errorDescription: String?
    init(_ m: String) { errorDescription = m }
}

// MARK: - Reusable components

/// Replacement for @State (the Command Line Tools ship without the SwiftUI macro plugin)
final class Flag: ObservableObject { @Published var on = false }

/// Native macOS search field (NSSearchField)
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    var focusOnAppear = false

    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = prompt
        f.delegate = context.coordinator
        f.sendsSearchStringImmediately = true
        f.controlSize = .large
        f.font = .systemFont(ofSize: NSFont.systemFontSize)
        if focusOnAppear { DispatchQueue.main.async { f.window?.makeFirstResponder(f) } }
        return f
    }
    func updateNSView(_ f: NSSearchField, context: Context) {
        if f.stringValue != text { f.stringValue = text }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let parent: SearchField
        init(_ p: SearchField) { parent = p }
        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSSearchField { parent.text = f.stringValue }
        }
    }
}

struct StatusDot: View {
    let status: ConnectionStatus
    var color: Color {
        switch status {
        case .connected: return .green
        case .failed: return .red
        case .connecting: return .orange
        case .unknown: return .gray
        }
    }
    var body: some View {
        Circle().fill(color.gradient).frame(width: 8, height: 8)
            .shadow(color: color.opacity(0.5), radius: 2)
    }
}

/// Round icon badge as in the Control Center / Wi-Fi menus
struct IconBadge: View {
    let symbol: String
    var active = true
    var size: CGFloat = 26
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(active ? Color.white : Color.primary.opacity(0.7))
            .frame(width: size, height: size)
            .background(Circle().fill(active ? AnyShapeStyle(Color.accentColor.gradient)
                                             : AnyShapeStyle(Color.primary.opacity(0.1))))
    }
}

// MARK: - Menu bar popover (macOS system menu look)

/// Hover background like native menu items
struct HoverRow<Content: View>: View {
    @StateObject private var hover = Flag()
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    var body: some View {
        Button(action: action) {
            content()
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hover.on ? Color.primary.opacity(0.1) : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .padding(.horizontal, 5)
    }
}

struct MenuItem: View {
    let title: String
    var shortcut: String? = nil
    var key: KeyEquivalent? = nil
    let action: () -> Void
    var body: some View {
        let row = HoverRow(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let s = shortcut { Text(s).foregroundStyle(.tertiary) }
            }
            .font(.system(size: 13))
        }
        if let k = key { row.keyboardShortcut(k, modifiers: .command) } else { row }
    }
}

struct MenuSeparator: View {
    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
            .padding(.horizontal, 14).padding(.vertical, 5)
    }
}

struct MenuSectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PopoverView: View {
    @ObservedObject var m: Model

    func show(_ id: String) {
        StatusController.shared.closePopover()
        WindowManager.shared.show(id, m)
    }
    func openSettings() {
        if m.isConfigured { show("settings") } else { m.setupStep = 0; show("setup") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Home Assistant").font(.system(size: 13, weight: .semibold))
                    Text(m.statusText).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                StatusDot(status: m.status)
            }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)

            MenuSeparator()

            if !m.isConfigured {
                HoverRow(action: openSettings) {
                    HStack(spacing: 10) {
                        IconBadge(symbol: "link")
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Connect Home Assistant …").font(.system(size: 13))
                            Text("Enter URL and access token").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else if m.selected.isEmpty {
                HoverRow(action: { m.settingsTab = "sensors"; show("settings") }) {
                    HStack(spacing: 10) {
                        IconBadge(symbol: "plus", active: false)
                        Text("Add entities …").font(.system(size: 13))
                    }
                    .padding(.vertical, 4)
                }
            } else {
                MenuSectionHeader(title: String(localized: "Entities"))
                ForEach(m.selected, id: \.self) { id in
                    HoverRow(action: {
                        if HAState.isSwitchable(id) { m.switchToggle(id) } else { m.openInBrowser(id) }
                    }) {
                        HStack(spacing: 10) {
                            IconBadge(symbol: m.sensor(id)?.symbol ?? "sensor.fill",
                                      active: HAState.isSwitchable(id) ? (m.sensor(id)?.isOn ?? false)
                                                                       : !(m.sensor(id)?.isUnavailable ?? true), size: 24)
                            Text(m.sensor(id)?.name ?? id).font(.system(size: 13))
                                .lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 8)
                            if let s = m.sensor(id) {
                                HStack(alignment: .firstTextBaseline, spacing: 2) {
                                    Text(s.value).font(.system(size: 13, weight: .medium)).monospacedDigit()
                                    if !s.unit.isEmpty { Text(s.unit).font(.system(size: 11)) }
                                }
                                .foregroundStyle(.secondary)
                            } else {
                                ProgressView().controlSize(.mini)
                            }
                        }
                        .frame(height: 34)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .help(HAState.isSwitchable(id) ? String(localized: "Click to toggle") : String(localized: "Open history in Home Assistant"))
                }
            }

            if case .failed(let e) = m.status {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(e).foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
                .padding(.horizontal, 14).padding(.top, 6)
            }

            MenuSeparator()

            if m.isConfigured {
                MenuItem(title: String(localized: "Refresh Now"), shortcut: "⌘R", key: "r") { m.refresh() }
                MenuSeparator()
            }
            MenuItem(title: String(localized: "Settings …"), shortcut: "⌘,", key: ",") { openSettings() }
            MenuSeparator()
            MenuItem(title: String(localized: "Quit HA MenuBar"), shortcut: "⌘Q", key: "q") { NSApp.terminate(nil) }
        }
        .padding(.bottom, 5)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Entity picker (setup + settings)

struct SensorPicker: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SearchField(text: $m.search, prompt: String(localized: "Search name, entity or type"), focusOnAppear: true)
                Picker("", selection: $m.onlySelected) {
                    Text("All").tag(false)
                    Text("Selected (\(m.selected.count))").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(12)

            Divider()

            if m.allSensors.isEmpty {
                ContentUnavailableView {
                    if case .connecting = m.status { ProgressView() }
                    else { Label("No Entities", systemImage: "sensor") }
                } description: {
                    Text("Connect to Home Assistant to load entities.")
                }
                .frame(maxHeight: .infinity)
            } else if m.filteredSensors.isEmpty {
                ContentUnavailableView.search(text: m.search).frame(maxHeight: .infinity)
            } else {
                List(m.filteredSensors) { s in
                    let on = m.selected.contains(s.entity_id)
                    Button { m.toggle(s.entity_id) } label: {
                        HStack(spacing: 10) {
                            IconBadge(symbol: s.symbol, active: on, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.name).lineLimit(1)
                                Text(s.entity_id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(s.display).monospacedDigit().foregroundStyle(.secondary)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17))
                                .foregroundStyle(on ? Color.accentColor : Color.secondary.opacity(0.5))
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
    }
}

// MARK: - Keychain warning

struct PlainTokenWarning: View {
    @ObservedObject var m: Model
    var body: some View {
        HStack {
            Label("Keychain access denied: the token is stored unencrypted.", systemImage: "lock.open.fill")
                .foregroundStyle(.orange).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Try Keychain Again") { m.retryKeychain() }
        }
    }
}

// MARK: - Setup assistant

struct SetupView: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(spacing: 0) {
            if m.setupStep == 0 { connectStep } else { sensorStep }
        }
        .frame(width: 560, height: 560)
        .background(.background)
    }

    var connectStep: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Image(systemName: "house.fill")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.65, blue: 0.96),
                                                      Color(red: 0.09, green: 0.45, blue: 0.85)],
                                             startPoint: .top, endPoint: .bottom))
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 3))
                Text("Connect to Home Assistant").font(.title2.weight(.semibold))
                Text("Enter your server address and a long-lived access token.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.top, 36).padding(.horizontal, 40)

            Form {
                Section {
                    TextField("Server URL", text: $m.url, prompt: Text("http://homeassistant.local:8123"))
                    SecureField("Access Token", text: $m.token, prompt: Text("eyJhbGciOi…"))
                } footer: {
                    Text("Create the token in Home Assistant under **Profile → Security → Long-lived access tokens**.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 170)
            .padding(.horizontal, 20)

            if m.plainToken { PlainTokenWarning(m: m).padding(.horizontal, 40).padding(.bottom, 8) }

            if case .failed(let e) = m.status {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).font(.callout)
            }

            Spacer()
            Divider()
            HStack {
                Spacer()
                if case .connecting = m.status { ProgressView().controlSize(.small).padding(.trailing, 6) }
                Button("Continue") {
                    Task { if await m.connect() { m.search = ""; m.setupStep = 1 } }
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(m.url.trimmingCharacters(in: .whitespaces).isEmpty || m.token.isEmpty || m.status == .connecting)
            }
            .padding(16)
        }
    }

    var sensorStep: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Choose Entities").font(.title2.weight(.semibold))
                Text("Sensors show their value. Lights and switches get their own icon you can click.")
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24).padding(.bottom, 8)

            SensorPicker(m: m)

            Divider()
            HStack {
                Button("Back") { m.setupStep = 0 }.controlSize(.large)
                Spacer()
                Text("\(m.selected.count) selected").foregroundStyle(.secondary)
                Button("Done") {
                    m.setupDone = true
                    m.search = ""; m.onlySelected = false
                    m.refresh()
                    WindowManager.shared.close("setup")
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(m.selected.isEmpty)
            }
            .padding(16)
        }
    }
}

// MARK: - Settings

struct GeneralTab: View {
    @ObservedObject var m: Model
    let presets: [Double] = [5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]
    func label(_ s: Double) -> String {
        Duration.seconds(s).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
    var body: some View {
        Form {
            Section {
                TextField("Server URL", text: $m.url, prompt: Text("http://homeassistant.local:8123"))
                SecureField("Access Token", text: $m.token, prompt: Text("Long-lived access token"))
            } header: {
                Text("Connection")
            } footer: {
                Text("Create a token: Home Assistant → Profile → Security → Long-lived access tokens.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if m.plainToken {
                Section { PlainTokenWarning(m: m) }
            }
            Section {
                LabeledContent {
                    HStack {
                        if case .connecting = m.status { ProgressView().controlSize(.small) }
                        Button("Connect") { Task { await m.connect(); m.refresh() } }
                            .disabled(m.url.isEmpty || m.token.isEmpty)
                    }
                } label: {
                    HStack(spacing: 8) {
                        StatusDot(status: m.status)
                        switch m.status {
                        case .connected: Text("Connected · \(m.allSensors.count) entities")
                        case .connecting: Text("Connecting …")
                        case .failed(let e): Text(e).foregroundStyle(.red)
                        case .unknown: Text("Not checked").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Updates") {
                Picker("Interval", selection: $m.interval) {
                    ForEach(presets, id: \.self) { Text(label($0)).tag($0) }
                    if !presets.contains(m.interval) { Text(label(m.interval)).tag(m.interval) }
                }
            }
            Section("Menu Bar") {
                Toggle("Show icon", isOn: $m.showIcon)
                Toggle("Show units", isOn: $m.showUnits)
            }
            Section {
                Picker("Language", selection: $m.language) {
                    Text("System default").tag("")
                    ForEach(AppLanguage.all, id: \.0) { Text(verbatim: $0.1).tag($0.0) }
                }
                if m.language != m.launchLanguage {
                    LabeledContent("Restart to apply the new language.") {
                        Button("Restart Now") { AppLanguage.relaunch() }
                    }
                }
            }
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        m.objectWillChange.send()
                    }))
            }
        }
        .formStyle(.grouped)
    }
}

struct SelectedTab: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Order in the menu bar").font(.headline)
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)
            if m.selected.isEmpty {
                Text("Nothing selected yet.").foregroundStyle(.secondary).padding(20)
            }
            List {
                ForEach(m.selected, id: \.self) { id in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        IconBadge(symbol: m.sensor(id)?.symbol ?? "sensor.fill", size: 24)
                        Text(m.sensor(id)?.name ?? id)
                        Spacer()
                        Text(m.sensor(id)?.display ?? "").monospacedDigit().foregroundStyle(.secondary)
                        Button { m.toggle(id) } label: {
                            Image(systemName: "minus.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .red)
                        }
                        .buttonStyle(.borderless).help("Remove from menu bar")
                    }
                    .padding(.vertical, 2)
                }
                .onMove { m.selected.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            Text("Drag to reorder. Add more in the Entities tab. Right-click a menu bar icon to reach Settings.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 20).padding(.vertical, 10)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var m: Model
    var body: some View {
        TabView(selection: $m.settingsTab) {
            GeneralTab(m: m).tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            SensorPicker(m: m).tabItem { Label("Entities", systemImage: "sensor") }.tag("sensors")
            SelectedTab(m: m).tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }.tag("bar")
        }
        .frame(width: 580, height: 620)
        .onAppear { if m.isConfigured && m.allSensors.isEmpty { Task { await m.connect() } } }
    }
}

// MARK: - Windows

@MainActor
final class WindowManager {
    static let shared = WindowManager()
    private var windows: [String: NSWindow] = [:]

    func show(_ id: String, _ m: Model) {
        if windows[id] == nil {
            let w: NSWindow
            if id == "setup" {
                w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(m: m)))
                w.styleMask = [.titled, .closable, .fullSizeContentView]
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
            } else {
                w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(m: m)))
                w.styleMask = [.titled, .closable]
                w.title = String(localized: "Settings")
            }
            w.isReleasedWhenClosed = false
            w.center()
            windows[id] = w
        }
        NSApp.activate(ignoringOtherApps: true)
        windows[id]?.makeKeyAndOrderFront(nil)
    }
    func close(_ id: String) { windows[id]?.close() }
}

// MARK: - Menu bar: one status item with all icons side by side

/// One segment inside the shared status item
final class Segment: NSButton {
    /// Clicks go to the status item view; segments are display only
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Custom status item view: no system highlight on click
final class BarView: NSView {
    var onLeft: ((CGFloat) -> Void)?
    var onRight: (() -> Void)?
    private func localX() -> CGFloat {
        guard let w = window else { return 0 }
        return convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil).x
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { onRight?() } else { onLeft?(localX()) }
    }
    override func rightMouseDown(with event: NSEvent) { onRight?() }
}

@MainActor
final class StatusController: NSObject {
    static let shared = StatusController()
    private var m: Model!
    private var item: NSStatusItem!
    private let barView = BarView()
    private var popover: NSPopover?
    private var cancel: Any?
    private var segments: [Segment] = []
    private var ids: [String?] = []   // nil = placeholder house icon

    func start(_ model: Model) {
        m = model
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        cancel = m.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.update() }
        }
        barView.onLeft = { [weak self] x in self?.leftClick(x) }
        barView.onRight = { [weak self] in self?.showMenu() }
        item.view = barView
        update()
    }

    func closePopover() { popover?.performClose(nil) }

    private func symbol(_ name: String) -> NSImage? {
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        img?.isTemplate = true
        return img
    }

    private func barTitle(_ t: String) -> NSAttributedString {
        NSAttributedString(string: t, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: NSColor.controlTextColor])
    }

    private func makeSegment(_ id: String?) -> Segment {
        let b = Segment()
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.imageHugsTitle = true
        let s = id.flatMap { m.sensor($0) }
        if let id, HAState.isSwitchable(id) {
            b.image = symbol(s?.symbol ?? "power")
            b.imagePosition = .imageOnly
            // bright = on, dimmed = off
            b.alphaValue = (s?.isUnavailable ?? true) ? 0.3 : ((s?.isOn ?? false) ? 1.0 : 0.4)
            b.toolTip = "\(s?.name ?? id): \(s?.value ?? "–")\n" + String(localized: "Click: toggle · Right-click: menu")
        } else if let id {
            // Every sensor gets its own icon next to its value
            let text = s.map { m.showUnits ? $0.display : $0.value } ?? "–"
            var failed = false
            if case .failed = m.status { failed = true }
            if m.showIcon || failed {
                b.image = symbol(failed ? "exclamationmark.triangle.fill" : s?.symbol ?? "sensor.fill")
                b.imagePosition = .imageLeft
                b.attributedTitle = barTitle(" " + text)
            } else {
                b.imagePosition = .noImage
                b.attributedTitle = barTitle(text)
            }
            b.toolTip = s?.name ?? id
        } else {
            b.image = symbol("house.fill"); b.imagePosition = .imageOnly
            b.toolTip = "Home Assistant"
        }
        return b
    }

    private func update() {
        let host = barView
        // One segment per entity, in the order set in Settings
        var order: [String?] = m.isConfigured ? m.selected.map { $0 } : []
        if order.isEmpty { order = [nil] }

        segments.forEach { $0.removeFromSuperview() }
        segments = order.map(makeSegment)
        ids = order

        var x: CGFloat = 0
        let h = NSStatusBar.system.thickness
        for (i, seg) in segments.enumerated() {
            seg.sizeToFit()
            let w = seg.frame.width + 6
            seg.frame = NSRect(x: x, y: 0, width: w, height: h)
            host.addSubview(seg)
            x += w
            if i < segments.count - 1 { x += 2 }
        }
        let width = max(x, 22)
        host.frame = NSRect(x: 0, y: 0, width: width, height: h)
        item.length = width
    }

    private func leftClick(_ x: CGFloat) {
        // Only a click directly on a light/switch icon toggles it
        guard let i = segments.firstIndex(where: { $0.frame.minX <= x && x < $0.frame.maxX }),
              let id = ids[i] else { return }
        m.switchToggle(id)
    }

    private func showMenu() {
        let menu = NSMenu()
        if m.isConfigured {
            for id in m.selected {
                guard let s = m.sensor(id) else { continue }
                let mi = NSMenuItem(title: "\(s.name)  –  \(s.display)", action: nil, keyEquivalent: "")
                mi.image = symbol(s.symbol)
                if s.isSwitchable {
                    mi.action = #selector(toggleEntity(_:)); mi.target = self
                    mi.representedObject = id
                    mi.state = s.isOn ? .on : .off
                } else {
                    mi.action = #selector(openHistory(_:)); mi.target = self
                    mi.representedObject = id
                }
                menu.addItem(mi)
            }
            if !m.selected.isEmpty { menu.addItem(.separator()) }
        }
        if m.isConfigured { menu.addItem(menuItem(String(localized: "Refresh Now"), #selector(refresh), nil)) }
        menu.addItem(menuItem(String(localized: "Settings …"), #selector(openSettings), nil, ","))
        menu.addItem(.separator())
        menu.addItem(menuItem(String(localized: "Quit HA MenuBar"), #selector(quit), nil, "q"))
        closePopover()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -2), in: barView)
    }

    private func menuItem(_ title: String, _ sel: Selector, _ rep: String?, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        i.representedObject = rep
        return i
    }

    @objc private func toggleEntity(_ s: NSMenuItem) { if let id = s.representedObject as? String { m.switchToggle(id) } }
    @objc private func openHistory(_ s: NSMenuItem) { m.openInBrowser(s.representedObject as? String) }
    @objc private func refresh() { m.refresh() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func openSettings() {
        if m.isConfigured { WindowManager.shared.show("settings", m) }
        else { m.setupStep = 0; WindowManager.shared.show("setup", m) }
    }

    private func togglePopover(_ b: NSView) {
        if let p = popover, p.isShown { p.performClose(nil); return }
        let host = NSHostingController(rootView: PopoverView(m: m))
        host.sizingOptions = .preferredContentSize
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = host
        popover = p
        p.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        p.contentViewController?.view.window?.makeKey()
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static let model = Model()

    @MainActor func applicationDidFinishLaunching(_ n: Notification) {
        let m = AppDelegate.model
        StatusController.shared.start(m)
        // Not configured yet → open the setup assistant right away
        if !m.isConfigured {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                m.setupStep = 0
                WindowManager.shared.show("setup", m)
            }
        }
    }
}

@main
struct HAMenuBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        Settings { EmptyView() }
    }
}
