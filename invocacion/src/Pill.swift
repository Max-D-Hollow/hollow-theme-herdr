import AppKit

enum Phase: String {
    case idle, listening, transcribing, thinking, speaking, error
}

final class PillView: NSView {
    var phase: Phase = .idle {
        didSet { needsDisplay = true }
    }
    var waveColor = NSColor.systemRed
    var accentColor = NSColor(calibratedRed: 1, green: 0.78, blue: 0.35, alpha: 1)
    var levels = [Float](repeating: 0, count: 26)
    var frameIndex = 0
    var avatar: NSImage?
    var errorFlash = false
    /// Opacidad del fondo (solo el fondo; avatar, onda y lápiz van siempre a plena).
    var backgroundAlpha: CGFloat = 1
    /// Escala 0.6 – 1.5: la ventana crece y el dibujo se escala con ella.
    var scale: CGFloat = 1 {
        didSet { needsDisplay = true }
    }
    var onDragEnd: ((NSPoint) -> Void)?
    var onPencil: (() -> Void)?
    /// Modo dibujo activo (el lápiz se enciende).
    var drawing = false {
        didSet { needsDisplay = true }
    }

    let columns = 26
    let rows = 7
    /// Geometría de referencia; la escala se aplica al contexto de dibujo.
    let baseSize = NSSize(width: 322, height: 62)

    private var dragStart: NSPoint?
    private var pencilPressed = false
    private var pencilHover = false
    private var tracking: NSTrackingArea?

    /// Lápiz (modo dibujo), a la derecha de la onda.
    private var pencilRect: NSRect {
        NSRect(x: baseSize.width - 78, y: (baseSize.height - 30) / 2, width: 30, height: 30)
    }

    /// Punto del ratón en la geometría de referencia.
    private func basePoint(_ event: NSEvent) -> NSPoint {
        let p = convert(event.locationInWindow, from: nil)
        return NSPoint(x: p.x / scale, y: p.y / scale)
    }

    private func scaled(_ r: NSRect) -> NSRect {
        NSRect(x: r.minX * scale, y: r.minY * scale,
               width: r.width * scale, height: r.height * scale)
    }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func push(_ level: Float) {
        levels.removeFirst()
        levels.append(max(0, min(1, level)))
    }

    func setLevels(_ v: [Float]) {
        levels = Array(v.suffix(columns))
        while levels.count < columns { levels.insert(0, at: 0) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        let h = baseSize.height
        let pill = NSBezierPath(roundedRect: NSRect(origin: .zero, size: baseSize).insetBy(dx: 1, dy: 1),
                                xRadius: h / 2, yRadius: h / 2)

        // Solo el fondo obedece a transparencia/desenfoque.
        NSColor(calibratedWhite: 0.06, alpha: backgroundAlpha).setFill()
        pill.fill()

        let border = errorFlash ? NSColor.systemRed.withAlphaComponent(0.9)
                                : NSColor.white.withAlphaComponent(0.10)
        border.setStroke()
        pill.lineWidth = 1
        pill.stroke()

        drawAvatar()
        drawMatrix()
        drawPencil()
        ctx.restoreGState()
    }

    private func drawPencil() {
        let r = pencilRect
        // Sin caja: solo un halo suave cuando el puntero está encima.
        if pencilHover || pencilPressed {
            NSColor.white.withAlphaComponent(pencilPressed ? 0.20 : 0.11).setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
        }
        let tint = drawing ? waveColor : NSColor.white.withAlphaComponent(pencilHover ? 0.95 : 0.66)
        guard let icon = PillView.symbol("pencil", size: 13, color: tint) else { return }
        let s = icon.size
        icon.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2,
                             width: s.width, height: s.height))
    }

    /// SF Symbol teñido a un color, para no depender de glifos de texto.
    static func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil),
              let img = base.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: size, weight: .regular)) else { return nil }
        let out = NSImage(size: img.size)
        out.lockFocus()
        img.draw(in: NSRect(origin: .zero, size: img.size))
        color.set()
        NSRect(origin: .zero, size: img.size).fill(using: .sourceAtop)
        out.unlockFocus()
        out.isTemplate = false
        return out
    }

    private func drawAvatar() {
        let side: CGFloat = 36
        let rect = NSRect(x: 12, y: (baseSize.height - side) / 2, width: side, height: side)
        guard let img = avatar else { return }
        NSGraphicsContext.saveGraphicsState()
        let circle = NSBezierPath(ovalIn: rect)
        circle.addClip()
        NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
        circle.fill()

        let src = img.size
        let scale = max(rect.width / src.width, rect.height / src.height)
        let w = src.width * scale, hh = src.height * scale
        let drawRect = NSRect(x: rect.midX - w / 2, y: rect.midY - hh / 2, width: w, height: hh)
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.18).setStroke()
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        ring.lineWidth = 1
        ring.stroke()
    }

    private func drawMatrix() {
        let left: CGFloat = 58
        let right = baseSize.width - 86
        let width = right - left
        guard width > 20 else { return }
        let colGap = width / CGFloat(columns)
        let rowGap: CGFloat = 6.4
        let midY = baseSize.height / 2
        let radius: CGFloat = 1.9

        var tint = waveColor
        var values = levels

        switch phase {
        case .thinking:
            tint = accentColor
            values = (0..<columns).map { i in
                let t = Double(i) * 0.42 - Double(frameIndex) * 0.16
                return Float(0.10 + 0.42 * (0.5 + 0.5 * sin(t)))
            }
        case .transcribing:
            tint = accentColor
            values = levels.map { $0 * 0.55 }
        case .listening:
            tint = waveColor
        case .speaking:
            tint = waveColor
        case .idle, .error:
            values = levels.map { $0 * 0.3 }
        }

        for c in 0..<columns {
            let a = CGFloat(max(0, min(1, values[c])))
            let cx = left + colGap * (CGFloat(c) + 0.5)
            for r in 0..<rows {
                let distance = abs(CGFloat(r) - CGFloat(rows - 1) / 2) / (CGFloat(rows - 1) / 2)
                let lit = max(0, a - distance * 0.85)
                let alpha = 0.10 + lit * 0.92
                let rr = radius * (0.75 + 0.35 * lit)
                let cy = midY + (CGFloat(r) - CGFloat(rows - 1) / 2) * rowGap
                tint.withAlphaComponent(alpha).setFill()
                NSBezierPath(ovalIn: NSRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2)).fill()
            }
        }
    }

    // MARK: arrastre

    override func mouseDown(with event: NSEvent) {
        let point = basePoint(event)
        if pencilRect.contains(point) {
            pencilPressed = true
            needsDisplay = true
            return
        }
        dragStart = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard !pencilPressed, let start = dragStart, let win = window else { return }
        let now = NSEvent.mouseLocation
        win.setFrameOrigin(NSPoint(x: win.frame.origin.x + (now.x - start.x),
                                   y: win.frame.origin.y + (now.y - start.y)))
        dragStart = now
    }

    override func mouseUp(with event: NSEvent) {
        if pencilPressed {
            pencilPressed = false
            needsDisplay = true
            if pencilRect.contains(basePoint(event)) {
                onPencil?()
            }
            return
        }
        dragStart = nil
        onDragEnd?(window?.frame.origin ?? .zero)
    }

    override func resetCursorRects() {
        addCursorRect(scaled(pencilRect), cursor: .pointingHand)
        addCursorRect(bounds, cursor: .openHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let ph = pencilRect.contains(basePoint(event))
        if ph != pencilHover {
            pencilHover = ph
            needsDisplay = true
        }
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseExited(with event: NSEvent) {
        if pencilHover {
            pencilHover = false
            needsDisplay = true
        }
    }
}

final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PillController {
    private let window: PillPanel
    private let blurView = NSVisualEffectView()
    let view = PillView()
    private var timer: Timer?
    private var followTimer: Timer?
    private var previewTimer: Timer?
    private var envelope: VoiceEnvelope?
    private var envIndex = 0
    private var currentPhase: Phase = .idle

    private let base = NSSize(width: 322, height: 62)
    private var scale: CGFloat = 1
    var size: NSSize {
        NSSize(width: (base.width * scale).rounded(), height: (base.height * scale).rounded())
    }

    init() {
        let s0 = NSSize(width: 322, height: 62)
        window = PillPanel(contentRect: NSRect(origin: .zero, size: s0),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.ignoresMouseEvents = false
        window.hidesOnDeactivate = false

        blurView.frame = NSRect(origin: .zero, size: s0)
        blurView.material = .hudWindow
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.wantsLayer = true
        blurView.layer?.cornerRadius = s0.height / 2
        blurView.layer?.masksToBounds = true
        blurView.autoresizingMask = [.width, .height]

        let container = NSView(frame: NSRect(origin: .zero, size: s0))
        container.addSubview(blurView)
        view.frame = NSRect(origin: .zero, size: s0)
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        window.contentView = container

        view.avatar = NSImage(contentsOf: assetURL("avatar.png"))
        window.alphaValue = 0
    }

    private func assetURL(_ name: String) -> URL {
        if let r = Bundle.main.resourceURL {
            let u = r.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return Bundle.main.bundleURL
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("assets/\(name)")
    }

    func apply(_ cfg: Config, userColor: NSColor, agentColor: NSColor) {
        style(cfg, userColor: userColor, agentColor: agentColor)
        // Un cambio de ajustes a mitad de respuesta no devuelve la onda al color de escucha.
        if currentPhase == .speaking { view.waveColor = agentColor }
        resize(cfg)
        if cfg.position == "follow" && currentPhase != .idle { startFollow(cfg) } else { stopFollow() }
    }

    /// Fondo, escala y desenfoque. No toca el alfa de la ventana: así solo cambia el fondo.
    private func style(_ cfg: Config, userColor: NSColor, agentColor: NSColor) {
        view.waveColor = userColor
        view.accentColor = agentColor
        view.scale = CGFloat(max(0.6, min(1.5, cfg.scale)))
        view.backgroundAlpha = cfg.transparent ? CGFloat(max(0.05, min(1, cfg.opacity))) : 1
        blurView.isHidden = !cfg.transparent
        blurView.alphaValue = CGFloat(max(0, min(1, cfg.blurRadius / 40)))
    }

    private func resize(_ cfg: Config) {
        scale = CGFloat(max(0.6, min(1.5, cfg.scale)))
        let s = size
        if window.frame.size != s {
            var f = window.frame
            f.size = s
            window.setFrame(f, display: true)
        }
        blurView.layer?.cornerRadius = s.height / 2
    }

    func present(_ phase: Phase, cfg: Config, userColor: NSColor, agentColor: NSColor,
                 envelope: VoiceEnvelope? = nil) {
        previewTimer?.invalidate()
        previewTimer = nil
        currentPhase = phase
        view.phase = phase
        view.errorFlash = phase == .error
        style(cfg, userColor: userColor, agentColor: agentColor)
        // Después de `style`, que vuelve a poner el color de escucha: hablar es del agente.
        view.waveColor = phase == .speaking ? agentColor : userColor
        resize(cfg)
        self.envelope = envelope
        envIndex = 0
        if phase == .idle {
            hide()
            return
        }
        place(cfg)
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            window.animator().alphaValue = 1
        }
        if cfg.position == "follow" { startFollow(cfg) } else { stopFollow() }
        startTimer()
    }

    /// Muestra la píldora real unos instantes con un ajuste provisional (sliders y posición).
    func preview(_ cfg: Config, userColor: NSColor, agentColor: NSColor) {
        guard currentPhase == .idle else { return }
        view.phase = .idle
        view.errorFlash = false
        view.drawing = false
        view.setLevels((0..<view.columns).map { i in
            Float(0.3 + 0.35 * sin(Double(i) * 0.55))
        })
        style(cfg, userColor: userColor, agentColor: agentColor)
        resize(cfg)
        place(cfg)
        window.alphaValue = 1
        window.orderFrontRegardless()
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in
            guard let self, self.currentPhase == .idle else { return }
            self.hide()
        }
    }

    /// Nueva frase del asistente: reinicia la envolvente sin reanimar la ventana.
    func speech(_ env: VoiceEnvelope) {
        envelope = env
        envIndex = 0
        currentPhase = .speaking
        view.phase = .speaking
    }

    func hide() {
        previewTimer?.invalidate()
        previewTimer = nil
        currentPhase = .idle
        stopTimer()
        stopFollow()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            window.animator().alphaValue = 0
        } completionHandler: {
            if self.window.alphaValue < 0.05 { self.window.orderOut(nil) }
        }
    }

    func push(_ level: Float) {
        guard currentPhase == .listening else { return }
        view.push(level)
    }

    private func screenFor(_ point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    private func place(_ cfg: Config) {
        switch cfg.position {
        case "free":
            if cfg.freeX != 0 || cfg.freeY != 0 {
                let origin = NSPoint(x: cfg.freeX, y: cfg.freeY)
                let screen = screenFor(NSPoint(x: cfg.freeX + size.width / 2, y: cfg.freeY + size.height / 2))
                if let vis = screen?.visibleFrame, vis.intersects(NSRect(origin: origin, size: size)) {
                    window.setFrameOrigin(origin)
                    return
                }
            }
            placeNearCursor()
        case "corner":
            guard let vis = NSScreen.main?.visibleFrame else { return }
            window.setFrameOrigin(NSPoint(x: vis.midX - size.width / 2, y: vis.minY + 24))
        default:
            placeNearCursor()
        }
    }

    private func placeNearCursor() {
        let mouse = NSEvent.mouseLocation
        guard let vis = screenFor(mouse)?.visibleFrame else { return }
        var x = mouse.x + 18
        var y = mouse.y - size.height - 18
        if x + size.width > vis.maxX { x = mouse.x - size.width - 18 }
        if y < vis.minY + 8 { y = mouse.y + 18 }
        x = max(vis.minX + 8, min(x, vis.maxX - size.width - 8))
        y = max(vis.minY + 8, min(y, vis.maxY - size.height - 8))
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func startFollow(_ cfg: Config) {
        guard followTimer == nil, currentPhase != .idle, cfg.position == "follow" else { return }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, self.currentPhase != .idle else { return }
            self.placeNearCursor()
        }
        RunLoop.main.add(t, forMode: .common)
        followTimer = t
    }

    private func stopFollow() {
        followTimer?.invalidate()
        followTimer = nil
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.view.frameIndex += 1
            if self.currentPhase == .speaking, let env = self.envelope, !env.values.isEmpty {
                if self.envIndex < env.values.count {
                    self.view.push(env.values[self.envIndex])
                    self.envIndex += 1
                } else {
                    self.view.push(0.03)
                }
            }
            self.view.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
