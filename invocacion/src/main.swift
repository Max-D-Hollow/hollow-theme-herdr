import AppKit
import AVFoundation
import ApplicationServices

// MARK: - Global hotkey (ctrl + fn)

final class HotkeyMonitor {
    var onToggle: (() -> Void)?
    private var global: Any?
    private var local: Any?
    private var comboDown = false

    /// Monitores de teclado en vez de un CGEvent tap: en esta app macOS creaba el tap
    /// desactivado (necesita Input Monitoring) y no había forma de revivirlo. Los monitores
    /// usan el permiso de Accesibilidad que ya tenemos.
    func start() -> Bool {
        guard global == nil else { return true }
        global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged]) { [weak self] e in
            self?.handle(e)
        }
        local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] e in
            self?.handle(e)
            return e
        }
        return global != nil
    }

    private func handle(_ event: NSEvent) {
        let f = event.modifierFlags
        let both = f.contains(.control) && f.contains(.function)
        if both && !comboDown {
            comboDown = true
            DispatchQueue.main.async { self.onToggle?() }
        } else if !both {
            comboDown = false
        }
    }
}

// MARK: - Transcription

enum Transcribe {
    static func run(wav: URL, model: URL, tmp: URL, language: String) -> Result<String, Error> {
        guard let whisper = Tools.whisper else { return .failure(NSError(domain: "invocacion", code: 1)) }
        var source = wav
        if let sox = Tools.sox {
            let sixteen = tmp.appendingPathComponent("16k.wav")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: sox)
            p.arguments = [wav.path, "-r", "16000", "-c", "1", "-b", "16", sixteen.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            if p.terminationStatus == 0 { source = sixteen }
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: whisper)
        p.arguments = ["-m", model.path, "-f", source.path, "-l", language, "-nt", "-np", "-t", "6"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(error) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var text = String(data: data, encoding: .utf8) ?? ""
        text = text.replacingOccurrences(of: "[BLANK_AUDIO]", with: "")
        text = text.replacingOccurrences(of: "(music)", with: "")
        text = text.replacingOccurrences(of: "(silence)", with: "")
        let lines = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return .success(lines.joined(separator: " "))
    }
}

// MARK: - Brain (OpenCode)

/// El idioma de la respuesta; los términos técnicos se quedan en inglés.
func languageClause(_ language: String) -> String {
    switch language {
    case "ca":
        return "sempre en català, encara que l'àudio vingui en una altra llengua o amb soroll; "
            + "deixa en anglès els termes tècnics i els noms propis"
    case "en":
        return "always in English, even if the audio comes in another language or with noise; "
            + "keep technical terms and proper names as they are"
    default:
        return "siempre en castellano de España aunque el audio venga en otro idioma o con ruido; "
            + "deja en inglés los términos técnicos y los nombres propios"
    }
}

final class Brain {
    private let paths: Paths
    private var proc: Process?
    /// La sesión se crea una vez con un `run` normal y se guarda su id. Con `--session <id nuevo>`
    /// OpenCode no hereda el contexto de la cuenta y el modelo gratuito responde 429.
    private lazy var sessionFile = paths.data.appendingPathComponent("voice-session.txt")

    init(paths: Paths) {
        self.paths = paths
    }

    func cancel() {
        proc?.terminate()
        proc = nil
    }

    private func sessionID(in env: [String: String], opencode: String) -> String? {
        if let id = currentSessionID() { return id }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: opencode)
        p.arguments = ["run", "--format", "json", "--title", "Invocación", "Hola"]
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            guard let d = line.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let id = o["sessionID"] as? String, id.hasPrefix("ses_") else { continue }
            try? id.write(to: sessionFile, atomically: true, encoding: .utf8)
            try? "\(Date().timeIntervalSince1970)".write(to: paths.voiceCreatedFile,
                                                         atomically: true, encoding: .utf8)
            return id
        }
        return nil
    }

    private func currentSessionID() -> String? {
        guard let raw = try? String(contentsOf: sessionFile, encoding: .utf8) else { return nil }
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    var hasSession: Bool { currentSessionID() != nil }

    /// Tira la sesión de voz y crea otra con su historial vacío.
    func rotateSession(completion: @escaping (String?) -> Void) {
        guard let opencode = Tools.opencode else {
            completion(nil)
            return
        }
        let old = currentSessionID()
        let env = ProcessInfo.processInfo.environment
        DispatchQueue.global(qos: .utility).async {
            if let old {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: opencode)
                p.arguments = ["session", "delete", old]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                p.waitUntilExit()
            }
            try? FileManager.default.removeItem(at: self.sessionFile)
            self.proc?.terminate()
            self.proc = nil
            let id = self.sessionID(in: env, opencode: opencode)
            DispatchQueue.main.async { completion(id) }
        }
    }

    func ask(_ text: String, to destination: Destination, files: [URL] = [], language: String,
             onSentence: @escaping (String) -> Void,
             completion: @escaping (Result<String, Error>) -> Void) {
        if case .agent(let address, _) = destination {
            sendToAgent(text, address: address, completion: completion)
            return
        }

        guard let opencode = Tools.opencode else {
            completion(.failure(NSError(domain: "invocacion", code: 2)))
            return
        }

        let prompt = "[modo voz] Responde en una o dos frases, sin markdown ni listas, \(languageClause(language)). No expliques lo que vas a hacer. Petición: \(text)"
        var args = ["run", "--format", "json"]
        var env = ProcessInfo.processInfo.environment
        var cwd = NSHomeDirectory()

        switch destination {
        case .own:
            // En la base de datos de siempre: así la sesión de invocación aparece en su lista.
            if let id = sessionID(in: env, opencode: opencode) { args += ["--session", id] }
        case .session(let id, let directory, _):
            // Sesión del usuario: sin aislar, y en la carpeta de su proyecto.
            env.removeValue(forKey: "XDG_DATA_HOME")
            args += ["--session", id]
            cwd = directory
        case .agent:
            return
        }
        for file in files {
            args += ["--file", file.path]
        }
        args.append(prompt)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: opencode)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        p.environment = env

        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice

        let stream = StreamParser(onSentence: onSentence)
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { stream.feed(d) }
        }

        p.terminationHandler = { _ in
            out.fileHandleForReading.readabilityHandler = nil
            let reply = stream.finish()
            DispatchQueue.main.async {
                if reply.isEmpty {
                    completion(.failure(NSError(domain: "invocacion", code: 3)))
                } else {
                    completion(.success(reply))
                }
            }
        }

        do {
            try p.run()
            proc = p
        } catch {
            completion(.failure(error))
            return
        }

        DispatchQueue.global().asyncAfter(deadline: .now() + 150) { [weak p] in
            if let p, p.isRunning { p.terminate() }
        }
    }

    /// Le escribe al terminal de un agente de Herdr, como si lo tecleases tú.
    private func sendToAgent(_ text: String, address: String,
                             completion: @escaping (Result<String, Error>) -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["hc", "send", address, text]
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { _ in
            DispatchQueue.main.async { completion(.success("")) }
        }
        do {
            try p.run()
            proc = p
        } catch {
            completion(.failure(error))
        }
    }
}

/// Lee el JSON por líneas de `opencode run` y suelta frases completas en cuanto llegan,
/// para que la voz empiece antes de que termine la respuesta.
final class StreamParser {
    private let lock = NSLock()
    private var lineBuffer = ""
    private var pending = ""
    private var spoken = ""
    private(set) var sessionID: String?
    private let onSentence: (String) -> Void

    init(onSentence: @escaping (String) -> Void) {
        self.onSentence = onSentence
    }

    func feed(_ data: Data) {
        let text = String(data: data, encoding: .utf8) ?? ""
        guard !text.isEmpty else { return }
        lock.lock()
        lineBuffer += text
        var lines: [String] = []
        while let idx = lineBuffer.firstIndex(of: "\n") {
            lines.append(String(lineBuffer[lineBuffer.startIndex..<idx]))
            lineBuffer = String(lineBuffer[lineBuffer.index(after: idx)...])
        }
        var chunks: [String] = []
        for line in lines { chunks.append(contentsOf: ingest(line)) }
        lock.unlock()
        for c in chunks { emit(c) }
    }

    /// Devuelve el texto completo al cerrar el proceso, soltando lo que quedara pendiente.
    func finish() -> String {
        lock.lock()
        var chunks: [String] = []
        if !lineBuffer.isEmpty {
            chunks.append(contentsOf: ingest(lineBuffer))
            lineBuffer = ""
        }
        if !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(pending)
            pending = ""
        }
        let reply = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.unlock()
        for c in chunks { emit(c) }
        return reply
    }

    private func ingest(_ line: String) -> [String] {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let d = trimmed.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [] }
        if let s = o["sessionID"] as? String, sessionID == nil { sessionID = s }
        guard (o["type"] as? String) == "text",
              let part = o["part"] as? [String: Any],
              let t = part["text"] as? String, !t.isEmpty else { return [] }
        spoken += t
        pending += t
        return takeSentences()
    }

    private func takeSentences() -> [String] {
        var out: [String] = []
        let terminators: Set<Character> = [".", "!", "?", "…", "\n"]
        while true {
            var cut: String.Index? = nil
            var i = pending.startIndex
            while i < pending.endIndex {
                let c = pending[i]
                let next = pending.index(after: i)
                let boundary = next == pending.endIndex
                    || pending[next] == " " || pending[next] == "\n" || pending[next] == "\""
                if terminators.contains(c), boundary,
                   pending.distance(from: pending.startIndex, to: i) >= 12 {
                    cut = next
                    break
                }
                i = next
            }
            guard let end = cut else { break }
            let chunk = String(pending[pending.startIndex..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            pending = String(pending[end...])
            if !chunk.isEmpty { out.append(chunk) }
        }
        return out
    }

    private func emit(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        DispatchQueue.main.async { self.onSentence(clean) }
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate {
    let paths = Paths()
    lazy var config = Config.load(paths)
    let pill = PillController()
    let recorder = Recorder()
    let speaker = Speaker()
    let pencil = PencilOverlay()
    let marker = MarkerOverlay()
    let picker = DestinationPicker()
    lazy var brain = Brain(paths: paths)
    var hotkey = HotkeyMonitor()

    var statusItem: NSStatusItem?
    var phase: Phase = .idle {
        didSet { updateStatus() }
    }
    var token = 0
    var lastVoice = Date()
    var watch: Timer?
    var permissionTimer: Timer?
    var lastTranscript = ""
    var lastReply = ""
    var configStamp = ""
    var configWatch: Timer?
    var previewStamp = ""
    var housekeeping: Timer?
    var toggleSignal: DispatchSourceSignal?
    var pencilSignal: DispatchSourceSignal?
    var commandStamp = ""
    var rotating = false

    var colorUser: NSColor { NSColor(hexString: config.colorUser) ?? .systemRed }
    var colorAgent: NSColor { NSColor(hexString: config.colorAgent) ?? .systemGreen }

    func applicationDidFinishLaunching(_ notification: Notification) {
        paths.ensure()
        // Inventario para la ventana de ajustes: nombre real, idioma y género.
        Voices.dump(to: paths.data.appendingPathComponent("voices.json"))
        // Marcas de un turno anterior que no llegó a cerrarse.
        try? FileManager.default.removeItem(at: paths.marks)
        Log.file = paths.logFile
        Log.write("arranque  root=\(paths.root.path)")
        Log.write("opencode=\(Tools.opencode ?? "NO")  whisper=\(Tools.whisper ?? "NO")  sox=\(Tools.sox ?? "NO")")
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()
        StateDoc.save(paths, phase: "idle")

        speaker.onIdle = { [weak self] in
            guard let self, self.phase == .speaking else { return }
            self.setPhase(.idle)
        }
        speaker.onSentence = { [weak self] sentence in
            guard let self, self.phase == .speaking else { return }
            self.pill.speech(VoiceEnvelope.from(sentence))
        }
        pill.view.onDragEnd = { [weak self] origin in
            guard let self else { return }
            self.config.position = "free"
            self.config.freeX = Double(origin.x)
            self.config.freeY = Double(origin.y)
            self.config.save(self.paths)
            self.configStamp = Self.stamp(self.paths.configFile)
            Log.write("píldora movida a \(Int(origin.x)),\(Int(origin.y))")
        }
        pill.view.onPencil = { [weak self] in
            guard let self else { return }
            self.toggleDraw()
        }
        pencil.marksDirectory = paths.marks
        applyConfig()
        startConfigWatch()
        startHousekeeping()
        startToggleSignal()
        startPencilSignal()

        hotkey.onToggle = { [weak self] in self?.toggle() }
        if hotkey.start() {
            Log.write("atajo ⌃fn activo (accesibilidad=\(AXIsProcessTrusted()))")
        } else {
            Log.write("sin atajo: pidiendo permiso de Accesibilidad")
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard let self else { return }
                if AXIsProcessTrusted(), self.hotkey.start() {
                    Log.write("Accessibility concedida; atajo activo")
                    self.permissionTimer?.invalidate()
                    self.permissionTimer = nil
                    self.statusItem?.button?.title = "◈"
                }
            }
        }
        statusItem?.button?.title = "◈"
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancelAll()
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "◇"
        let menu = NSMenu()
        let invoke = NSMenuItem(title: "Invocar (⌃fn)", action: #selector(menuInvoke), keyEquivalent: "")
        invoke.target = self
        menu.addItem(invoke)
        let pencil = NSMenuItem(title: "Lápiz: dibujar en pantalla", action: #selector(menuPencil), keyEquivalent: "")
        pencil.target = self
        menu.addItem(pencil)
        menu.addItem(NSMenuItem.separator())
        let out = NSMenuItem(title: "Salir", action: #selector(menuQuit), keyEquivalent: "q")
        out.target = self
        menu.addItem(out)
        item.menu = menu
        statusItem = item
    }

    private func updateStatus() {
        statusItem?.button?.title = phase == .idle ? "◈" : "◉"
    }

    @objc private func menuInvoke() { toggle() }
    @objc private func menuPencil() { openPencil() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    func toggle() {
        switch phase {
        case .idle, .error: startListening()
        case .listening: finishListening()
        case .transcribing: break
        case .thinking, .speaking: cancelAll()
        }
    }

    // MARK: flow

    private func startListening() {
        guard phase == .idle || phase == .error else { return }
        guard ensureMic() else { return }
        token += 1
        lastVoice = Date()
        let t = token
        recorder.onLevel = { [weak self] level in
            guard let self else { return }
            self.pill.push(level)
            if level > 0.06 { self.lastVoice = Date() }
        }
        do {
            try recorder.start()
        } catch {
            Log.write("error micrófono: \(error)")
            fail("No puedo abrir el micrófono")
            return
        }
        play("Tink")
        lastTranscript = ""
        lastReply = ""
        setPhase(.listening)
        startWatch(t)
    }

    private func startWatch(_ t: Int) {
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.token == t, self.phase == .listening else { return }
            // Con el lápiz fuera no cuenta el silencio: se puede anotar sin hablar.
            if self.pencil.isActive {
                self.lastVoice = Date()
                return
            }
            if self.recorder.duration > self.config.maxSeconds {
                Log.write("corte por duración")
                self.finishListening()
            } else if Date().timeIntervalSince(self.lastVoice) > self.config.silenceSeconds {
                Log.write("corte por silencio")
                self.finishListening()
            }
        }
    }

    private func stopWatch() {
        watch?.invalidate()
        watch = nil
    }

    private func finishListening() {
        guard phase == .listening else { return }
        stopWatch()
        let t = token
        let wav = paths.tmp.appendingPathComponent("take.wav")
        do {
            _ = try recorder.stopAndWrite(to: wav)
        } catch {
            Log.write("error grabación: \(error)")
            fail("No he grabado nada")
            return
        }
        play("Pop")
        setPhase(.transcribing)

        let model = paths.modelURL(config)
        guard FileManager.default.fileExists(atPath: model.path) else {
            fail("Falta el modelo de whisper")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Transcribe.run(wav: wav, model: model, tmp: self.paths.tmp, language: self.config.language)
            DispatchQueue.main.async {
                guard self.token == t else { return }
                switch result {
                case .failure(let e):
                    Log.write("error whisper: \(e)")
                    self.fail("No te he entendido")
                case .success(let text):
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    Log.write("dicho: \(clean)")
                    guard !clean.isEmpty else {
                        self.fail("No te he oído")
                        return
                    }
                    if let target = App.markTarget(clean) {
                        self.token += 1
                        self.setPhase(.idle)
                        self.mark(target)
                        return
                    }
                    self.lastTranscript = clean
                    // Solo si se ha dibujado se pregunta a qué sesión va.
                    if self.pencil.hasStrokes {
                        let marks = self.pencil.markFiles
                        Log.write("dibujo: \(marks.count) marca(s)")
                        let prompt = "[pantalla] En la app \(self.pencil.appName) he marcado \(marks.count) zona(s) con el lápiz. "
                            + "Cada imagen adjunta muestra una marca sobre lo que había en pantalla. "
                            + "Petición hablada: \(clean)"
                        self.lastTranscript = prompt
                        self.pencil.pause()   // que se pueda usar el ratón mientras eliges
                        self.picker.present(prompt: prompt) { [weak self] destination in
                            guard let self, self.token == t else { return }
                            guard let destination else {
                                Log.write("destino cancelado")
                                self.setPhase(.idle)
                                return
                            }
                            Log.write("destino: \(destination.label)")
                            self.setPhase(.thinking)
                            self.ask(prompt, to: destination, files: marks, token: t)
                        }
                        return
                    }
                    self.setPhase(.thinking)
                    self.ask(clean, token: t)
                }
            }
        }
    }

    private func ask(_ text: String, token t: Int) {
        ask(text, to: .own, files: [], token: t)
    }

    private func ask(_ text: String, to destination: Destination, files: [URL] = [], token t: Int) {
        if case .agent(_, let name) = destination {
            // A otro agente: se le deja el texto tecleado y se confirma en voz.
            brain.ask(text, to: destination, files: files, language: config.language, onSentence: { _ in }, completion: { [weak self] result in
                guard let self, self.token == t else { return }
                switch result {
                case .failure(let e):
                    Log.write("error hc: \(e)")
                    self.fail("No he podido enviarlo")
                case .success:
                    Log.write("enviado a \(name)")
                    self.say("Enviado a \(name).", token: t)
                }
            })
            return
        }
        brain.ask(text, to: destination, files: files, language: config.language, onSentence: { [weak self] sentence in
            guard let self, self.token == t else { return }
            if self.phase != .speaking { self.setPhase(.speaking) }
            self.speaker.enqueue(App.speakable(sentence))
        }, completion: { [weak self] result in
            guard let self, self.token == t else { return }
            switch result {
            case .failure(let e):
                Log.write("error opencode: \(e)")
                if self.phase == .speaking { self.speaker.stopAll() }
                self.fail("No he podido pensar")
            case .success(let reply):
                Log.write("respuesta: \(reply)")
                self.lastReply = reply
                StateDoc.save(self.paths, phase: self.phase.rawValue,
                              transcript: self.lastTranscript, reply: reply)
            }
        })
    }

    private func cancelAll() {
        token += 1
        stopWatch()
        recorder.cancel()
        speaker.stopAll()
        brain.cancel()
        if phase != .idle {
            setPhase(.idle)
        }
    }

    private func fail(_ message: String) {
        Log.write("fallo: \(message)")
        play("Basso")
        setPhase(.error)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, self.phase == .error else { return }
            self.setPhase(.idle)
        }
    }

    func setPhase(_ p: Phase, envelope: VoiceEnvelope? = nil) {
        phase = p
        StateDoc.save(paths, phase: p.rawValue, transcript: lastTranscript, reply: lastReply)
        switch p {
        case .idle:
            pill.hide()
            // El dibujo pertenece al turno: al terminar, se va con él.
            pencil.reset()
            pill.view.drawing = false
        case .listening, .transcribing, .thinking, .speaking, .error:
            pill.present(p, cfg: config, userColor: colorUser, agentColor: colorAgent, envelope: envelope)
            if p != .listening && p != .speaking { pill.view.setLevels([]) }
        }
    }

    // MARK: ajustes en vivo

    private func applyConfig() {
        // Voz fija si la hay; si no, la del idioma elegido (Mónica, Montse, Samantha…).
        let auto = Voices.pick(config.language)
        speaker.voice = config.voice.isEmpty ? (auto ?? "Mónica") : config.voice
        speaker.rate = config.rate
        Log.write("voz \(speaker.voice) · idioma \(config.language)")
        pill.apply(config, userColor: colorUser, agentColor: colorAgent)
    }

    private func startConfigWatch() {
        configStamp = Self.stamp(paths.configFile)
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Self.stamp(self.paths.configFile)
            if now != self.configStamp {
                self.configStamp = now
                self.config = Config.load(self.paths)
                self.applyConfig()
                Log.write("configuración recargada")
            }
            self.checkCommand()
        }
        RunLoop.main.add(t, forMode: .common)
        configWatch = t
        startPreviewWatch()
    }

    /// Los ajustes escriben aquí mientras se arrastra un slider; se pinta la píldora real.
    private func startPreviewWatch() {
        previewStamp = Self.stamp(paths.previewFile)
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.checkPreview()
        }
        RunLoop.main.add(t, forMode: .common)
    }

    private func checkPreview() {
        let now = Self.stamp(paths.previewFile)
        guard now != previewStamp else { return }
        previewStamp = now
        guard phase == .idle || phase == .error else { return }
        guard let d = try? Data(contentsOf: paths.previewFile),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        var c = config
        if let v = o["scale"] as? Double { c.scale = max(0.6, min(1.5, v)) }
        if let v = o["transparent"] as? Bool { c.transparent = v }
        if let v = o["opacity"] as? Double { c.opacity = v }
        if let v = o["blurRadius"] as? Double { c.blurRadius = v }
        if let v = o["position"] as? String { c.position = v }
        if let v = o["freeX"] as? Double { c.freeX = v }
        if let v = o["freeY"] as? Double { c.freeY = v }
        pill.preview(c, userColor: colorUser, agentColor: colorAgent)
    }

    private func startHousekeeping() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.checkSessionAge()
        }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.checkSessionAge()
        }
        RunLoop.main.add(t, forMode: .common)
        housekeeping = t
    }

    /// Retención del historial: la sesión de voz se renueva sola al cumplir los días.
    private func checkSessionAge() {
        guard !rotating, brain.hasSession else { return }
        let raw = (try? String(contentsOf: paths.voiceCreatedFile, encoding: .utf8)) ?? ""
        let created = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        if created == 0 {
            try? "\(Date().timeIntervalSince1970)".write(to: paths.voiceCreatedFile,
                                                         atomically: true, encoding: .utf8)
            return
        }
        if Date().timeIntervalSince1970 - created > Double(config.refreshDays) * 86400 {
            Log.write("sesión con más de \(config.refreshDays) días: refrescando")
            refreshOwnSession()
        }
    }

    private func refreshOwnSession() {
        guard !rotating else { return }
        rotating = true
        if phase != .idle { cancelAll() }
        brain.rotateSession { [weak self] id in
            guard let self else { return }
            self.rotating = false
            Log.write(id == nil ? "refresco de sesión: error" : "sesión de invocación renovada")
            self.lastTranscript = ""
            self.lastReply = ""
            StateDoc.save(self.paths, phase: "idle")
        }
    }

    /// Canal para Herdr: `mark <texto>` señala un elemento, `pencil` abre el lienzo.
    private func checkCommand() {
        let now = Self.stamp(paths.commandFile)
        guard now != commandStamp else { return }
        commandStamp = now
        guard let text = try? String(contentsOf: paths.commandFile, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: paths.commandFile)
        commandStamp = ""
        let cmd = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        Log.write("comando: \(cmd)")
        if cmd == "pencil" {
            openPencil()
        } else if cmd == "refresh-session" {
            refreshOwnSession()
        } else if cmd.hasPrefix("mark ") {
            mark(String(cmd.dropFirst(5)))
        }
    }

    private func startPencilSignal() {
        signal(SIGUSR2, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        src.setEventHandler { [weak self] in
            Log.write("lápiz por señal")
            self?.openPencil()
        }
        src.resume()
        pencilSignal = src
    }

    // MARK: pantalla

    private func mark(_ target: String) {
        let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
        Log.write("señalar: \(clean)")
        guard let hit = Locator.find(clean) else {
            say("No encuentro «\(clean)» en pantalla.", token: token)
            return
        }
        Log.write("señalado por \(hit.source.rawValue) en \(Int(hit.rect.minX)),\(Int(hit.rect.minY))")
        _ = marker.show(at: hit.rect, label: hit.label, preset: config.markerPreset,
                        seconds: config.markerSeconds)
        say("Ahí lo tienes.", token: token)
    }

    private func openPencil() {
        toggleDraw()
    }

    /// El lápiz es un interruptor dentro del turno: dibuja, o devuelve el ratón a las apps.
    private func toggleDraw() {
        if phase == .idle || phase == .error {
            startListening()
            guard phase == .listening else { return }
        }
        guard phase == .listening || phase == .transcribing else { return }
        if pencil.isInteractive {
            pencil.pause()
            pill.view.drawing = false
            Log.write("lápiz: cursor libre")
        } else {
            pencil.begin()
            pill.view.drawing = true
            Log.write("lápiz: dibujando")
        }
    }

    /// Respuesta breve sin pasar por OpenCode (confirmaciones de pantalla).
    private func say(_ text: String, token t: Int) {
        guard phase == .idle || phase == .error else { return }
        setPhase(.speaking)
        speaker.enqueue(text)
    }

    /// «señala el botón Guardar» → objetivo, sin pasar por el cerebro.
    static func markTarget(_ text: String) -> String? {
        let lowered = text.lowercased()
        for prefix in ["señálame ", "señalame ", "señala ", "muéstrame ", "muestrame ",
                       "point at ", "point to "] {
            if lowered.hasPrefix(prefix) {
                let target = String(text.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return target.isEmpty ? nil : target
            }
        }
        return nil
    }

    private static func stamp(_ url: URL) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mod = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (a?[.size] as? NSNumber)?.intValue ?? 0
        return "\(mod)-\(size)"
    }

    private func startToggleSignal() {
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [weak self] in
            Log.write("toggle por señal")
            self?.toggle()
        }
        src.resume()
        toggleSignal = src
    }

    private func play(_ name: String) {
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func ensureMic() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    if granted { self.startListening() } else { self.fail("Micrófono denegado") }
                }
            }
            return false
        default:
            fail("Micrófono denegado")
            return false
        }
    }

    static func speakable(_ text: String) -> String {
        var t = text
        for ch in ["*", "`", "#", ">"] { t = t.replacingOccurrences(of: ch, with: "") }
        t = t.replacingOccurrences(of: "\n", with: " ")
        if t.count > 320 { t = String(t.prefix(320)) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension NSColor {
    convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(calibratedRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }
}

FileHandle.standardError.write("DBG top-level ok\n".data(using: .utf8)!)
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.run()
