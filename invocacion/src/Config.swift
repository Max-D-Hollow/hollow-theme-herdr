import Foundation

struct Config {
    // Voz: vacía = la del idioma, elegida entre las del sistema.
    var language = "es"              // es | ca | en
    var voice = ""
    var rate = 190.0
    var colorUser = "#FF2D2D"
    var colorAgent = "#35E07A"
    var model = "models/ggml-small-q5_1.bin"
    // Fijos: el turno se corta al instante con ⌃fn; sin voz se cierra solo a los 10 s.
    var maxSeconds = 300.0
    var silenceSeconds = 10.0

    // Píldora
    var position = "cursor"          // cursor | follow | corner | free
    var scale = 1.0                  // 0.6 – 1.5, escala todo
    var transparent = false          // transparencia + desenfoque juntos
    var opacity = 1.0
    var blurRadius = 18.0
    var freeX = 0.0                  // 0 = sin posición guardada
    var freeY = 0.0

    // Sesión de invocación
    var refreshDays = 7              // 1 – 30 días

    // Señalización (fija; ya no se ajusta)
    var markerPreset = "ringLabel"   // ringLabel | ring | arrow
    var markerSeconds = 3.0

    static func load(_ p: Paths) -> Config {
        var c = Config()
        guard let d = try? Data(contentsOf: p.configFile),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            c.save(p)
            return c
        }
        if let v = o["voice"] as? String { c.voice = v }
        if let v = o["language"] as? String { c.language = v }
        // Configuración anterior al selector: la voz vuelve a Automática para seguir al idioma.
        else { c.voice = ""; c.save(p) }
        c.language = ["es", "ca", "en"].contains(c.language) ? c.language : "es"
        if let v = o["rate"] as? Double { c.rate = v }
        if let v = o["colorUser"] as? String { c.colorUser = v }
        if let v = o["colorAgent"] as? String { c.colorAgent = v }
        if let v = o["model"] as? String { c.model = v }
        if let v = o["position"] as? String { c.position = v }
        if let v = o["scale"] as? Double { c.scale = v }
        // `blur` era el interruptor antiguo: se hereda como «transparente».
        if let v = o["transparent"] as? Bool { c.transparent = v }
        else if let v = o["blur"] as? Bool { c.transparent = v }
        if let v = o["opacity"] as? Double { c.opacity = v }
        if let v = o["blurRadius"] as? Double { c.blurRadius = v }
        if let v = o["freeX"] as? Double { c.freeX = v }
        if let v = o["freeY"] as? Double { c.freeY = v }
        if let v = o["refreshDays"] as? Int { c.refreshDays = v }
        if let v = o["markerPreset"] as? String { c.markerPreset = v }
        if let v = o["markerSeconds"] as? Double { c.markerSeconds = v }
        c.scale = max(0.6, min(1.5, c.scale))
        c.refreshDays = max(1, min(30, c.refreshDays))
        return c
    }

    func save(_ p: Paths) {
        let o: [String: Any] = [
            "language": language, "voice": voice, "rate": rate, "colorUser": colorUser, "colorAgent": colorAgent,
            "model": model, "maxSeconds": maxSeconds, "silenceSeconds": silenceSeconds,
            "position": position, "scale": scale, "transparent": transparent,
            "opacity": opacity, "blurRadius": blurRadius, "freeX": freeX, "freeY": freeY,
            "refreshDays": refreshDays, "markerPreset": markerPreset, "markerSeconds": markerSeconds,
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted]) else { return }
        try? d.write(to: p.configFile, options: .atomic)
    }
}

struct Paths {
    let root: URL

    init() {
        // Ruta estable y compartible: ~/Library/Application Support/Invocacion
        root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Invocacion")
    }

    /// Dónde vivían los datos antes (junto al bundle). Solo para migrar una vez.
    var legacyRoot: URL {
        Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    var data: URL { root.appendingPathComponent("data") }
    var logs: URL { root.appendingPathComponent("logs") }
    var assets: URL { root.appendingPathComponent("assets") }
    var configFile: URL { data.appendingPathComponent("config.json") }
    var stateFile: URL { data.appendingPathComponent("state.json") }
    var sessionFile: URL { data.appendingPathComponent("session.json") }
    var voiceSessionFile: URL { data.appendingPathComponent("voice-session.txt") }
    var voiceCreatedFile: URL { data.appendingPathComponent("voice-session-created.txt") }
    var previewFile: URL { data.appendingPathComponent("preview.json") }
    var marks: URL { data.appendingPathComponent("marks") }
    var commandFile: URL { data.appendingPathComponent("command.txt") }
    var tmp: URL { data.appendingPathComponent("tmp") }
    var logFile: URL { logs.appendingPathComponent("invocacion.log") }

    func ensure() {
        let fm = FileManager.default
        for d in [data, logs, tmp] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        migrateIfNeeded(fm)
    }

    /// Primera ejecución en la ruta nueva: trae el config de la instalación antigua.
    private func migrateIfNeeded(_ fm: FileManager) {
        guard !fm.fileExists(atPath: configFile.path) else { return }
        let old = legacyRoot.appendingPathComponent("data/config.json")
        guard fm.fileExists(atPath: old.path), let d = try? Data(contentsOf: old) else { return }
        try? d.write(to: configFile, options: .atomic)
    }

    func modelURL(_ cfg: Config) -> URL {
        cfg.model.hasPrefix("/") ? URL(fileURLWithPath: cfg.model) : root.appendingPathComponent(cfg.model)
    }
}

enum Log {
    static var file: URL?

    static func write(_ msg: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \(msg)\n"
        guard let f = file, let d = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: f) {
            h.seekToEndOfFile(); h.write(d); try? h.close()
        } else {
            try? d.write(to: f)
        }
    }
}

struct StateDoc {
    var phase: String
    var transcript: String
    var reply: String

    static func save(_ p: Paths, phase: String, transcript: String = "", reply: String = "") {
        let o: [String: Any] = [
            "phase": phase,
            "transcript": transcript,
            "reply": reply,
            "at": Int(Date().timeIntervalSince1970),
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted]) else { return }
        try? d.write(to: p.stateFile, options: .atomic)
    }
}
