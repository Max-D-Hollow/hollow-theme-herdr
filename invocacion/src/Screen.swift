import AppKit
import Vision
import ApplicationServices

// MARK: - Captura y OCR

enum Capture {
    /// La captura la hace `screencapture`: el permiso de Grabación de pantalla recae en
    /// esta app una sola vez y no hay que pelearse con APIs deprecadas.
    static func screen(_ screen: NSScreen, to url: URL) -> NSImage? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -R limita el disparo a ese monitor (píxeles lógicos, origen arriba-izquierda).
        let f = screen.frame
        let top = NSScreen.screens[0].frame.height
        let rect = "\(Int(f.minX)),\(Int(top - f.maxY)),\(Int(f.width)),\(Int(f.height))"
        task.arguments = ["-x", "-t", "png", "-R", rect, url.path]
        task.standardError = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        return NSImage(contentsOf: url)
    }

    /// Texto reconocido dentro de un rectángulo de la imagen (píxeles de imagen, origen arriba-izquierda).
    static func ocr(_ image: NSImage, crop: CGRect? = nil) -> [String] {
        var rect = CGRect(origin: .zero, size: image.size)
        guard var cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return [] }
        if let crop, let cut = cg.cropping(to: crop) { cg = cut }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["es-ES", "en-US"]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([request])
        guard let results = request.results else { return [] }
        return results.compactMap { $0.topCandidates(1).first?.string }
    }
}

// MARK: - Localizar un elemento por su texto

enum Locator {
    enum Source: String { case accessibility = "accesibilidad", ocr = "ocr" }

    struct Hit {
        let rect: NSRect        // coordenadas AppKit globales
        let label: String
        let source: Source
    }

    static func find(_ needle: String) -> Hit? {
        let wanted = normalize(needle)
        guard !wanted.isEmpty else { return nil }
        if let hit = byAccessibility(wanted) { return hit }
        return byOCR(wanted)
    }

    private static func normalize(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func byAccessibility(_ wanted: String) -> Hit? {
        let top = NSScreen.screens[0].frame.height
        let own = ProcessInfo.processInfo.processIdentifier

        for pid in orderedPIDs() where pid != own {
            let root = AXUIElementCreateApplication(pid)
            var queue: [AXUIElement] = [root]
            var visited = 0

            while !queue.isEmpty && visited < 1200 {
                let node = queue.removeFirst()
                visited += 1

                for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute] {
                    var value: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(node, attr as CFString, &value) == .success,
                          let text = value as? String, !text.isEmpty else { continue }
                    guard normalize(text).contains(wanted) else { continue }
                    guard let rect = frame(of: node) else { continue }
                    return Hit(rect: NSRect(x: rect.minX, y: top - rect.maxY,
                                            width: rect.width, height: rect.height),
                               label: text, source: .accessibility)
                }

                var children: CFTypeRef?
                if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children) == .success,
                   let list = children as? [AXUIElement] {
                    queue.append(contentsOf: list.prefix(300))
                }
            }
        }
        return nil
    }

    /// PIDs de las ventanas en pantalla, de delante a atrás: la app que tiene foco primero.
    private static func orderedPIDs() -> [pid_t] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        var seen = Set<pid_t>()
        var pids: [pid_t] = []
        for window in list {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            if seen.insert(pid).inserted { pids.append(pid) }
        }
        return pids
    }

    private static func frame(of node: AXUIElement) -> CGRect? {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(node, "AXFrame" as CFString, &value) == .success,
           let ref = value, CFGetTypeID(ref) == AXValueGetTypeID() {
            var rect = CGRect.zero
            if AXValueGetValue(unsafeBitCast(ref, to: AXValue.self), .cgRect, &rect),
               rect.width > 1, rect.height > 1 { return rect }
        }

        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(node, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let p = posRef, let s = sizeRef,
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &point)
        AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size)
        guard size.width > 1, size.height > 1 else { return nil }
        return CGRect(origin: point, size: size)
    }

    private static func byOCR(_ wanted: String) -> Hit? {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("invocacion-locate.png")
        guard let image = Capture.screen(screen, to: url) else { return nil }
        defer { try? FileManager.default.removeItem(at: url) }

        var rect = CGRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["es-ES", "en-US"]
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        guard let results = request.results else { return nil }

        for observation in results {
            guard observation.topCandidates(1).first?.string.isEmpty == false,
                  let text = observation.topCandidates(1).first?.string,
                  normalize(text).contains(wanted) else { continue }
            let bb = observation.boundingBox   // normalizado, origen abajo-izquierda
            let screenRect = NSRect(x: screen.frame.minX + bb.minX * screen.frame.width,
                                    y: screen.frame.minY + bb.minY * screen.frame.height,
                                    width: bb.width * screen.frame.width,
                                    height: bb.height * screen.frame.height)
            return Hit(rect: screenRect, label: text, source: .ocr)
        }
        return nil
    }
}

// MARK: - Señalización

final class MarkerOverlay {
    private var windows: [NSWindow] = []
    private var view: MarkerView?

    func show(at rect: NSRect, label: String, preset: String, seconds: Double) -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) else { return false }
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.ignoresMouseEvents = true

        let v = MarkerView(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.hit = NSRect(x: rect.minX - screen.frame.minX, y: rect.minY - screen.frame.minY,
                       width: rect.width, height: rect.height)
        v.label = label
        v.preset = preset
        v.anchor = NSPoint(x: NSEvent.mouseLocation.x - screen.frame.minX,
                           y: NSEvent.mouseLocation.y - screen.frame.minY)
        window.contentView = v
        window.orderFrontRegardless()

        windows = [window]
        view = v
        v.start()

        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.hide()
        }
        return true
    }

    func hide() {
        view?.stop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        view = nil
    }
}

final class MarkerView: NSView {
    var hit: NSRect = .zero
    var label = ""
    var preset = "ringLabel"
    var anchor: NSPoint = .zero
    private var phase: CGFloat = 0
    private var timer: Timer?

    func start() {
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.phase += 1.0 / 30.0
            self.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor(calibratedRed: 0.208, green: 0.878, blue: 0.478, alpha: 1)
        let pulse = 0.55 + 0.45 * CGFloat((sin(phase * 4) + 1) / 2)
        let ring = hit.insetBy(dx: -6, dy: -6)

        if preset != "arrow" {
            accent.withAlphaComponent(0.85 * pulse).setStroke()
            let path = NSBezierPath(roundedRect: ring, xRadius: min(14, ring.height / 2),
                                    yRadius: min(14, ring.height / 2))
            path.lineWidth = 2.5
            path.stroke()
            accent.withAlphaComponent(0.15 * pulse).setFill()
            path.fill()
        }

        if preset != "ring" {
            let from = anchor
            let target = NSPoint(x: hit.midX, y: hit.midY)
            let angle = atan2(target.y - from.y, target.x - from.x)
            let start = NSPoint(x: target.x - cos(angle) * (hit.width / 2 + 34),
                                y: target.y - sin(angle) * (hit.height / 2 + 34))
            let path = NSBezierPath()
            path.move(to: start)
            path.line(to: NSPoint(x: target.x - cos(angle) * (hit.width / 2 + 8),
                                  y: target.y - sin(angle) * (hit.height / 2 + 8)))
            path.lineWidth = 2
            accent.withAlphaComponent(0.9).setStroke()
            path.stroke()

            let head = NSBezierPath()
            let tip = NSPoint(x: target.x - cos(angle) * (hit.width / 2 + 6),
                              y: target.y - sin(angle) * (hit.height / 2 + 6))
            let left = angle + .pi * 0.82, right = angle - .pi * 0.82
            head.move(to: tip)
            head.line(to: NSPoint(x: tip.x + cos(left) * 11, y: tip.y + sin(left) * 11))
            head.line(to: NSPoint(x: tip.x + cos(right) * 11, y: tip.y + sin(right) * 11))
            head.close()
            accent.setFill()
            head.fill()
        }

        if preset == "ringLabel", !label.isEmpty {
            let font = NSFont.systemFont(ofSize: 11, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: NSColor.white,
            ]
            let text = NSString(string: String(label.prefix(48)))
            let size = text.size(withAttributes: attrs)
            let pad: CGFloat = 7
            let bubble = NSRect(x: hit.midX - size.width / 2 - pad, y: hit.minY - size.height - pad * 2 - 8,
                                width: size.width + pad * 2, height: size.height + pad * 1.4)
            NSColor(calibratedWhite: 0.05, alpha: 0.9).setFill()
            NSBezierPath(roundedRect: bubble, xRadius: 6, yRadius: 6).fill()
            accent.withAlphaComponent(0.9).setStroke()
            let border = NSBezierPath(roundedRect: bubble, xRadius: 6, yRadius: 6)
            border.lineWidth = 1
            border.stroke()
            text.draw(at: NSPoint(x: bubble.minX + pad, y: bubble.minY + pad * 0.7), withAttributes: attrs)
        }
    }
}

// MARK: - Lápiz

/// Capa transparente sobre la pantalla. Cada trazo se compone sobre una captura
/// del instante en que empezó (como HEX): la imagen marcada viaja al modelo y la
/// tinta desaparece, así no se queda pegada al mover o scrollear la ventana.
final class PencilOverlay {
    private var window: NSWindow?
    private var view: PencilView?
    private var screen: NSScreen?
    private var app = "?"
    private var markURLs: [URL] = []
    var marksDirectory: URL?

    var hasStrokes: Bool { !markURLs.isEmpty }
    var markFiles: [URL] { markURLs }
    var appName: String { app }
    /// true mientras la capa dibuja (con el ratón capturado o suelto).
    var isActive: Bool { window != nil }
    /// true mientras la capa captura el ratón (modo dibujo activo).
    var isInteractive: Bool { window != nil && window?.ignoresMouseEvents == false }

    /// Capa transparente sobre la pantalla: sin tinte, sin captura y sin congelar nada.
    func begin() {
        if window != nil { resume(); return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.main else { return }
        if markURLs.isEmpty { app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?" }

        let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = NSWindow.Level(rawValue: 900)   // encima de todo, debajo de la píldora
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.ignoresMouseEvents = false

        let v = PencilView(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.onCaptureBackdrop = { [weak self] in self?.captureBelow() }
        v.onStroke = { [weak self] points, rect, backdrop in
            self?.save(points: points, rect: rect, backdrop: backdrop)
        }
        w.contentView = v
        w.orderFrontRegardless()

        window = w
        view = v
        self.screen = screen
    }

    /// Devuelve el ratón a las apps: se puede clicar, escrollear y cambiar de pestaña.
    func pause() { window?.ignoresMouseEvents = true }
    func resume() { window?.ignoresMouseEvents = false }

    func reset() {
        view?.clear()
        window?.orderOut(nil)
        window = nil
        view = nil
        screen = nil
        app = "?"
        markURLs.removeAll()
        if let dir = marksDirectory { try? FileManager.default.removeItem(at: dir) }
    }

    /// La pantalla tal cual está debajo de la capa (sin la capa).
    private func captureBelow() -> CGImage? {
        guard let window, let screen else { return nil }
        if let cg = PencilOverlay.windowImageBelow(CGWindowID(window.windowNumber), screen: screen) {
            return cg
        }
        // Respaldo si el sistema no deja capturar directamente: apartar la capa un instante.
        window.orderOut(nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("invocacion-backdrop.png")
        let img = Capture.screen(screen, to: url)
        window.orderFrontRegardless()
        var rect = CGRect(origin: .zero, size: img?.size ?? .zero)
        return img?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// `CGWindowListCreateImage` está obsoleto en el SDK pero sigue en el sistema; se llama
    /// por símbolo para capturar justo lo que hay debajo de la capa sin esconderla.
    private typealias CreateImageFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let createImage: CreateImageFn? = {
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let s = dlsym(h, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(s, to: CreateImageFn.self)
    }()

    private static func windowImageBelow(_ id: CGWindowID, screen: NSScreen) -> CGImage? {
        guard let fn = createImage else { return nil }
        let top = NSScreen.screens[0].frame.height
        let r = screen.frame
        let rect = CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
        return fn(rect, 1 << 2, id, 1 << 3)?.takeRetainedValue()
    }

    private func save(points: [NSPoint], rect: NSRect, backdrop: CGImage?) {
        guard let screen, let backdrop, rect.width > 4, rect.height > 4 else {
            Log.write("marca: sin captura")
            return
        }
        let scale = CGFloat(backdrop.width) / screen.frame.width
        let w = backdrop.width, h = backdrop.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.draw(backdrop, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setStrokeColor(CGColor(red: 1, green: 0.22, blue: 0.22, alpha: 1))
        ctx.setLineWidth(3.5 * scale)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        for (i, p) in points.enumerated() {
            let x = p.x * scale, y = p.y * scale
            if i == 0 { ctx.move(to: CGPoint(x: x, y: y)) } else { ctx.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.strokePath()

        // Recorte en píxeles; CGImage cuenta desde arriba.
        let crop = CGRect(x: rect.minX * scale,
                          y: (screen.frame.height - rect.maxY) * scale,
                          width: rect.width * scale,
                          height: rect.height * scale)
        guard let full = ctx.makeImage(), let cut = full.cropping(to: crop),
              let dir = marksDirectory else { return }
        let rep = NSBitmapImageRep(cgImage: cut)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("mark-\(markURLs.count + 1).png")
        guard (try? data.write(to: url)) != nil else { return }
        markURLs.append(url)
        Log.write("marca \(markURLs.count): \(Int(cut.width))x\(Int(cut.height)) px")
    }
}

final class PencilView: NSView {
    private var strokes: [[NSPoint]] = []
    private var tracking = false
    private var backdrop: CGImage?

    var onCaptureBackdrop: (() -> CGImage?)?
    var onStroke: (([NSPoint], NSRect, CGImage?) -> Void)?

    func clear() {
        strokes = []
        backdrop = nil
        needsDisplay = true
    }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 1, green: 0.22, blue: 0.22, alpha: 0.95).setStroke()
        for stroke in strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.move(to: stroke[0])
            for p in stroke.dropFirst() { path.line(to: p) }
            path.lineWidth = 3.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        backdrop = onCaptureBackdrop?()
        tracking = true
        strokes.append([convert(event.locationInWindow, from: nil)])
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard tracking, !strokes.isEmpty else { return }
        strokes[strokes.count - 1].append(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard tracking else { return }
        tracking = false
        guard var stroke = strokes.last, stroke.count > 1 else {
            strokes.removeAll()
            backdrop = nil
            needsDisplay = true
            return
        }
        stroke.append(convert(event.locationInWindow, from: nil))
        strokes.removeAll()
        needsDisplay = true

        var box = NSRect(origin: stroke[0], size: .zero)
        for p in stroke { box = box.union(NSRect(origin: p, size: .zero)) }
        box = box.insetBy(dx: -18, dy: -18).intersection(bounds)
        onStroke?(stroke, box, backdrop)
        backdrop = nil
    }
}
