import AppKit

// MARK: - Destinos

enum Destination {
    /// La sesión privada del modo voz (OpenCode con datos propios).
    case own
    /// Una sesión tuya de OpenCode, en su proyecto.
    case session(id: String, directory: String, title: String)
    /// Un agente vivo en un terminal de Herdr.
    case agent(address: String, name: String)

    var label: String {
        switch self {
        case .own: return "K3N0S · esta sesión"
        case .session(_, _, let title): return title
        case .agent(_, let name): return name
        }
    }
}

struct DestinationOption {
    let destination: Destination
    let title: String
    let detail: String
    let section: String?
}

// MARK: - De dónde salen

enum Destinations {
    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "ksh"]

    /// Sesiones del OpenCode real (el del usuario, no el aislado del modo voz).
    static func openCode(limit: Int = 8) -> [DestinationOption] {
        guard let opencode = Tools.opencode else { return [] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: opencode)
        p.arguments = ["session", "list", "--format", "json", "-n", String(limit)]
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "XDG_DATA_HOME")
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        return list.compactMap { item in
            guard let id = item["id"] as? String, let dir = item["directory"] as? String else { return nil }
            let title = (item["title"] as? String) ?? "Sin título"
            return DestinationOption(
                destination: .session(id: id, directory: dir, title: title),
                title: title,
                detail: (dir as NSString).abbreviatingWithTildeInPath,
                section: "SESIONES DE OPENCODE"
            )
        }
    }

    /// Agentes vivos en Herdr, para mandarles el texto tal cual.
    static func agents() -> [DestinationOption] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["hc", "ls", "--json"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let terminals = o["terminals"] as? [[String: Any]] else { return [] }
        return terminals.compactMap { t in
            guard let address = t["address"] as? String,
                  let agent = t["agent"] as? String,
                  !shells.contains(agent),
                  (t["state"] as? String) == "live" else { return nil }
            let where_ = (t["where"] as? String) ?? ""
            return DestinationOption(
                destination: .agent(address: address, name: agent),
                title: agent,
                detail: where_,
                section: "AGENTES EN HERDR"
            )
        }
    }
}

// MARK: - Panel

final class DestinationPicker {
    private var panel: NSPanel?
    private var view: PickerView?
    private var previousApp: NSRunningApplication?

    var isOpen: Bool { panel != nil }

    func present(prompt: String, completion: @escaping (Destination?) -> Void) {
        guard panel == nil else { return }
        previousApp = NSWorkspace.shared.frontmostApplication

        let v = PickerView(prompt: prompt)
        v.load()

        let height = v.preferredHeight
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: PickerView.width, height: height),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Por encima de la capa de dibujo (900) y de la píldora (1000).
        panel.level = NSWindow.Level(rawValue: 1100)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.contentView = v

        v.onPick = { [weak self] destination in
            self?.dismiss()
            completion(destination)
        }
        v.onCancel = { [weak self] in
            self?.dismiss()
            completion(nil)
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let vis = screen?.visibleFrame ?? .zero
        var x = mouse.x + 18
        var y = mouse.y - height - 18
        if x + PickerView.width > vis.maxX { x = mouse.x - PickerView.width - 18 }
        if y < vis.minY + 8 { y = mouse.y + 18 }
        x = max(vis.minX + 8, min(x, vis.maxX - PickerView.width - 8))
        y = max(vis.minY + 8, min(y, vis.maxY - height - 8))
        panel.setFrameOrigin(NSPoint(x: x, y: y))

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(v)
        NSApp.activate(ignoringOtherApps: true)

        self.panel = panel
        self.view = v
    }

    private func dismiss() {
        panel?.orderOut(nil)
        panel = nil
        view = nil
        previousApp?.activate(options: [])
        previousApp = nil
    }
}

final class PickerView: NSView {
    static let width: CGFloat = 430
    private static let pad: CGFloat = 12
    private static let row: CGFloat = 34
    private static let sectionRow: CGFloat = 24
    private static let header: CGFloat = 46

    private let prompt: String
    private var rows: [DestinationOption] = []
    private var selected = 0
    private(set) var preferredHeight: CGFloat = 200

    var onPick: ((Destination) -> Void)?
    var onCancel: (() -> Void)?

    init(prompt: String) {
        self.prompt = prompt
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 200))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// La sesión del bot siempre está; el resto llega del disco cuando está.
    func load() {
        rows = [DestinationOption(destination: .own, title: "K3N0S · esta sesión", detail: "modo voz", section: nil)]
        recompute()
        DispatchQueue.global(qos: .userInitiated).async {
            let sessions = Destinations.openCode()
            let agents = Destinations.agents()
            DispatchQueue.main.async {
                self.rows = [self.rows[0]] + sessions + agents
                self.recompute()
                self.needsDisplay = true
                self.window?.setContentSize(NSSize(width: Self.width, height: self.preferredHeight))
            }
        }
    }

    private func recompute() {
        var h = Self.header
        var last: String?
        for r in rows {
            if let s = r.section, s != last { h += Self.sectionRow; last = s }
            h += Self.row
        }
        preferredHeight = h + Self.pad
    }

    private func frames() -> [(NSRect, DestinationOption)] {
        var out: [(NSRect, DestinationOption)] = []
        var y = Self.header
        var last: String?
        for r in rows {
            if let s = r.section, s != last {
                last = s
                y += Self.sectionRow
            }
            out.append((NSRect(x: Self.pad, y: y, width: Self.width - Self.pad * 2, height: Self.row), r))
            y += Self.row
        }
        return out
    }

    // MARK: pintura

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.055, alpha: 0.97).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        NSColor.white.withAlphaComponent(0.10).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        border.lineWidth = 1
        border.stroke()

        let head: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.42),
        ]
        NSString(string: "ENVIAR A").draw(at: NSPoint(x: Self.pad, y: 10), withAttributes: head)

        let preview: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.white.withAlphaComponent(0.55),
        ]
        let one = prompt.replacingOccurrences(of: "\n", with: " ")
        NSString(string: String(one.prefix(72))).draw(at: NSPoint(x: Self.pad, y: 24), withAttributes: preview)

        var lastSection: String?
        for (i, (rect, option)) in frames().enumerated() {
            if let s = option.section, s != lastSection {
                lastSection = s
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 9.5, weight: .semibold),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.32),
                ]
                NSString(string: s).draw(at: NSPoint(x: rect.minX + 8, y: rect.minY - 19), withAttributes: attrs)
            }

            let isSelected = i == selected
            if isSelected {
                NSColor(calibratedRed: 0.208, green: 0.878, blue: 0.478, alpha: 0.18).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
                NSColor(calibratedRed: 0.208, green: 0.878, blue: 0.478, alpha: 0.95).setFill()
                NSBezierPath(roundedRect: NSRect(x: rect.minX + 2, y: rect.minY + 8, width: 2.5,
                                                 height: rect.height - 16),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }

            let title: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: isSelected ? .medium : .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(isSelected ? 1 : 0.82),
            ]
            let detail: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5),
                .foregroundColor: NSColor.white.withAlphaComponent(0.38),
            ]
            let t = NSString(string: option.title)
            let d = NSString(string: option.detail)
            let dw = d.size(withAttributes: detail).width
            let maxTitle = rect.width - 22 - min(dw, rect.width * 0.45)
            var trimmed = option.title
            while NSString(string: trimmed).size(withAttributes: title).width > maxTitle, trimmed.count > 4 {
                trimmed = String(trimmed.dropLast())
            }
            t.size(withAttributes: title)
            NSString(string: trimmed).draw(at: NSPoint(x: rect.minX + 10, y: rect.minY + 9), withAttributes: title)
            if dw > 0 {
                d.draw(at: NSPoint(x: rect.maxX - dw - 10, y: rect.minY + 11), withAttributes: detail)
            }
        }

        if rows.count == 1 {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5),
                .foregroundColor: NSColor.white.withAlphaComponent(0.32),
            ]
            NSString(string: "Buscando sesiones y agentes…")
                .draw(at: NSPoint(x: Self.pad + 8, y: Self.header + 34), withAttributes: attrs)
        }
    }

    // MARK: interacción

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for (i, (rect, _)) in frames().enumerated() where rect.contains(point) {
            selected = i
            needsDisplay = true
            pick()
            return
        }
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // escape
            onCancel?()
        case 36, 76: // return, enter
            pick()
        case 125: // abajo
            move(1)
        case 126: // arriba
            move(-1)
        default:
            super.keyDown(with: event)
        }
    }

    private func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selected = (selected + delta + rows.count) % rows.count
        needsDisplay = true
    }

    private func pick() {
        guard selected < rows.count else { return }
        onPick?(rows[selected].destination)
    }
}
