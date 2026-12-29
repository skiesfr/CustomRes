import SwiftUI
import ServiceManagement

struct Preset: Identifiable, Hashable {
    let w: Int, h: Int
    var id: String { "\(w)x\(h)" }
}

let presets = [Preset(w: 960, h: 1280), Preset(w: 1080, h: 1280), Preset(w: 1280, h: 1280),
               Preset(w: 1280, h: 1080), Preset(w: 1920, h: 1440), Preset(w: 2560, h: 1440)]

enum Mode: String, CaseIterable, Identifiable {
    case stretch = "Stretch on monitor"
    case monitor = "Black bars on monitor"
    case builtin = "Black bars on MacBook"
    case extra = "Extra virtual screen"
    var id: String { rawValue }
    var flags: [String] {
        switch self {
        case .stretch: return ["--stretch"]
        case .monitor: return ["--monitor"]
        case .builtin: return ["--mirror"]
        case .extra: return []
        }
    }
}

// Runs the engine as a child process. Stopping it (Ctrl+C signal) restores the screens.
final class Engine: ObservableObject {
    @Published var running = false
    @Published var status = "Off"
    private var process: Process?

    func start(width: Int, height: Int, hz: Int, mode: Mode, hidpi: Bool) {
        guard process == nil, let url = Bundle.main.url(forAuxiliaryExecutable: "customres-engine") else {
            if process == nil { status = "Engine missing. Run build.sh again." }
            return
        }
        let p = Process()
        p.executableURL = url
        p.arguments = ["\(width)", "\(height)", "--hz", "\(hz)"] + mode.flags + (hidpi ? ["--hidpi"] : [])
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        var log = Data()
        pipe.fileHandleForReading.readabilityHandler = { log.append($0.availableData) }
        p.terminationHandler = { [weak self] done in
            pipe.fileHandleForReading.readabilityHandler = nil
            let last = String(decoding: log, as: UTF8.self)
                .split(separator: "\n").last.map(String.init) ?? ""
            DispatchQueue.main.async {
                self?.process = nil
                self?.running = false
                self?.status = done.terminationStatus == 0 ? "Off" : "Stopped: \(last)"
            }
        }
        do {
            try p.run()
            process = p
            running = true
            status = "Running \(width)x\(height)"
        } catch {
            status = error.localizedDescription
        }
    }

    func stop() { process?.interrupt() }

    func stopAndWait() {
        process?.interrupt()
        process?.waitUntilExit()
    }
}

struct ContentView: View {
    @ObservedObject var engine: Engine
    @AppStorage("width") private var width = "1280"
    @AppStorage("height") private var height = "1280"
    @AppStorage("hz") private var hz = 75
    @AppStorage("mode") private var mode = Mode.stretch
    @AppStorage("hidpi") private var hidpi = false

    @State private var login = SMAppService.mainApp.status == .enabled

    private var size: (Int, Int)? {
        guard let w = Int(width), let h = Int(height),
              (320...7680).contains(w), (240...4320).contains(h) else { return nil }
        return (w, h)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                ForEach(presets) { p in
                    Button {
                        width = "\(p.w)"; height = "\(p.h)"
                    } label: {
                        Text(p.id).frame(maxWidth: .infinity)
                    }
                    .tint(width == "\(p.w)" && height == "\(p.h)" ? .accentColor : nil)
                }
            }
            HStack {
                TextField("Width", text: $width)
                Text("×")
                TextField("Height", text: $height)
            }
            .textFieldStyle(.roundedBorder)

            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            Picker("Refresh", selection: $hz) {
                ForEach([60, 75, 120, 144], id: \.self) { Text("\($0) Hz").tag($0) }
            }
            Toggle("HiDPI (sharper, heavier)", isOn: $hidpi)

            Button {
                if engine.running {
                    engine.stop()
                } else if let s = size {
                    engine.start(width: s.0, height: s.1, hz: hz, mode: mode, hidpi: hidpi)
                }
            } label: {
                Text(engine.running ? "Stop" : "Apply").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!engine.running && size == nil)

            Toggle("Start at login and apply", isOn: Binding(get: { login }, set: { on in
                do {
                    if on { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                } catch {
                    engine.status = error.localizedDescription
                }
                login = SMAppService.mainApp.status == .enabled
            }))

            HStack {
                Text(engine.status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(18)
        .frame(width: 320)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = Engine()
    // With "Start at login" on, apply the saved settings shortly after launch.
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard SMAppService.mainApp.status == .enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [engine] in
            let d = UserDefaults.standard
            guard let w = Int(d.string(forKey: "width") ?? "1280"),
                  let h = Int(d.string(forKey: "height") ?? "1280") else { return }
            engine.start(width: w, height: h,
                         hz: d.object(forKey: "hz") as? Int ?? 75,
                         mode: Mode(rawValue: d.string(forKey: "mode") ?? "") ?? .stretch,
                         hidpi: d.bool(forKey: "hidpi"))
        }
    }

    func applicationWillTerminate(_ notification: Notification) { engine.stopAndWait() }
}

@main
struct CustomResApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    // Menu bar only: no window ever pops up.
    var body: some Scene {
        MenuBarExtra("CustomRes", systemImage: "display") {
            ContentView(engine: delegate.engine)
        }
        .menuBarExtraStyle(.window)
    }
}
