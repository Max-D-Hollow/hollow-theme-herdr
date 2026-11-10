import Foundation
import AVFoundation
import AppKit

enum Tools {
    static func find(_ name: String, fallbacks: [String]) -> String? {
        for f in fallbacks where FileManager.default.isExecutableFile(atPath: f) { return f }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v \(name)"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return out.isEmpty ? nil : out
    }

    static let say = "/usr/bin/say"
    static let opencode = find("opencode", fallbacks: ["/opt/homebrew/bin/opencode", "/Users/maxasum/.local/bin/opencode"])
    static let whisper = find("whisper-cli", fallbacks: ["/Users/maxasum/.local/bin/whisper-cli", "/opt/homebrew/bin/whisper-cli"])
    static let sox = find("sox", fallbacks: ["/opt/homebrew/bin/sox"])
}

// MARK: - Recorder

final class Recorder {
    private let engine = AVAudioEngine()
    private var samples: [Float] = []
    private var rate: Double = 48000
    private(set) var running = false
    var onLevel: ((Float) -> Void)?
    private var smooth: Float = 0
    private var tapInstalled = false

    func start() throws {
        guard !running else { return }
        samples.removeAll(keepingCapacity: true)
        smooth = 0
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw RecError.noInput }
        rate = fmt.sampleRate
        samples.reserveCapacity(Int(rate) * 90)

        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            guard let self, let ch = buf.floatChannelData?[0] else { return }
            let n = Int(buf.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n { let v = ch[i]; sum += v * v }
            let rms = (sum / Float(n)).squareRoot()
            let lvl = min(1, rms * 14)
            self.smooth = max(lvl, self.smooth * 0.72)
            self.samples.append(contentsOf: UnsafeBufferPointer(start: ch, count: n))
            let shown = self.smooth
            DispatchQueue.main.async { self.onLevel?(shown) }
        }
        tapInstalled = true
        engine.prepare()
        try engine.start()
        running = true
    }

    private func teardown() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if engine.isRunning { engine.stop() }
        running = false
    }

    func cancel() {
        teardown()
        samples.removeAll(keepingCapacity: false)
    }

    /// Stops, writes a WAV at the native rate and returns it (16 kHz mono is done by sox).
    func stopAndWrite(to url: URL) throws -> URL {
        teardown()
        guard !samples.isEmpty else { throw RecError.empty }
        try Wav.write(samples: samples, sampleRate: rate, to: url)
        samples.removeAll(keepingCapacity: false)
        return url
    }

    var duration: Double { Double(samples.count) / rate }
}

enum RecError: Error { case noInput, empty }

enum Wav {
    static func write(samples: [Float], sampleRate: Double, to url: URL) throws {
        let n = samples.count
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!)
        u32(UInt32(36 + n * 2))
        d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!)
        u32(UInt32(n * 2))
        var pcm = [Int16](repeating: 0, count: n)
        for i in 0..<n {
            pcm[i] = Int16(max(-1, min(1, samples[i])) * 32767)
        }
        pcm.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        try d.write(to: url)
    }
}

// MARK: - Speaker

/// Cola de frases: habla la primera en cuanto existe mientras el resto se genera.
// MARK: - Voces del sistema

/// Las voces que `say` ve: nombre, locale (`es_ES`, `ca_ES`, `en_US`…) y género.
enum Voices {
    struct Item { let name: String; let lang: String; let gender: String }

    static let all: [Item] = {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Tools.say)
        p.arguments = ["-v", "?"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(data: data, encoding: .utf8) ?? "").map {
            Item(name: $0, lang: $1, gender: gender(of: $0))
        }
    }()

    /// Línea de `say -v ?`: `Nombre (Español (España))   es_ES    # comentario`.
    /// El nombre lleva espacios y paréntesis, así que el locale es la última palabra.
    private static func parse(_ text: String) -> [(String, String)] {
        var seen = Set<String>()
        return text.split(separator: "\n").compactMap { line in
            guard let hash = line.firstIndex(of: "#") else { return nil }
            let head = line[line.startIndex..<hash].trimmingCharacters(in: .whitespaces)
            var parts = head.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2, let lang = parts.popLast(), lang.contains("_") else { return nil }
            let name = parts.joined(separator: " ")
            guard seen.insert("\(name)|\(lang)").inserted else { return nil }
            return (name, String(lang))
        }
    }

    /// Género que declara macOS para cada nombre completo.
    private static let systemGender: [String: String] = {
        var map: [String: String] = [:]
        for id in NSSpeechSynthesizer.availableVoices {
            let a = NSSpeechSynthesizer.attributes(forVoice: id)
            guard let name = a[.name] as? String,
                  var g = a[.gender] as? String else { continue }
            g = g.replacingOccurrences(of: "VoiceGender", with: "").lowercased()
            if map[name] == nil || map[name] == "neuter" { map[name] = g }
        }
        return map
    }()

    /// Las voces Eloquence (Eddy, Grandma…) llegan como neutras, pero su nombre delata el género.
    private static let eloquenceFemale: Set<String> = ["Flo", "Grandma", "Sandy", "Shelley"]
    private static let eloquenceMale: Set<String> = ["Eddy", "Reed", "Rocko", "Grandpa"]

    private static func gender(of name: String) -> String {
        if let g = systemGender[name], g == "female" || g == "male" { return g }
        let base = name.split(separator: " (").first.map(String.init) ?? name
        if eloquenceFemale.contains(base) { return "female" }
        if eloquenceMale.contains(base) { return "male" }
        return "other"
    }

    /// La lista que lee la ventana de ajustes: nombre real, idioma y género.
    static func dump(to url: URL) {
        let rows = all.map { ["name": $0.name, "lang": $0.lang, "gender": $0.gender] }
        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Voces clásicas por idioma. macOS lista las nuevas con etiqueta (`Mónica (Spanish (Spain))`)
    /// y, sin esta lista, la automática caería en la primera de la tabla (Eddy) en vez de Mónica.
    private static let classic = [
        "es": ["Mónica", "Paulina", "Jorge", "Diego"],
        "ca": ["Montse"],
        "en": ["Samantha", "Alex", "Daniel"],
    ]

    /// La voz por defecto de un idioma: una clásica si existe; si no, la de su región principal.
    static func pick(_ language: String) -> String? {
        let locale = ["es": "es_ES", "ca": "ca_ES", "en": "en_US"][language]
        let own = all.filter { $0.lang.hasPrefix(language + "_") }
        for name in classic[language] ?? [] {
            if let v = own.first(where: { $0.name == name || $0.name.hasPrefix(name + " (") }) {
                return v.name
            }
        }
        if let locale, let v = own.first(where: { $0.lang == locale }) { return v.name }
        return own.first?.name
    }
}

// MARK: - Speaker

final class Speaker {
    private var queue: [String] = []
    private var proc: Process?
    private(set) var speaking = false
    var voice = "Mónica"
    var rate = 190.0
    var onIdle: (() -> Void)?
    var onSentence: ((String) -> Void)?

    func enqueue(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        queue.append(t)
        pump()
    }

    private func pump() {
        guard proc == nil else { return }
        guard !queue.isEmpty else {
            speaking = false
            onIdle?()
            return
        }
        let text = queue.removeFirst()
        onSentence?(text)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: Tools.say)
        p.arguments = ["-v", voice, "-r", String(Int(rate)), text]
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.proc = nil
                self?.pump()
            }
        }
        do {
            try p.run()
            proc = p
            speaking = true
        } catch {
            proc = nil
            pump()
        }
    }

    func stopAll() {
        queue.removeAll()
        proc?.terminate()
        proc = nil
        speaking = false
    }
}

// MARK: - Voice envelope

/// Approximate speaking envelope: one value every 1/30 s, derived from the text's
/// syllable rhythm, with real pauses at punctuation. The end is exact because the
/// `say` process owns it; only the interior rhythm is estimated.
struct VoiceEnvelope {
    var values: [Float] = []

    static func from(_ text: String) -> VoiceEnvelope {
        var seed = UInt64(truncatingIfNeeded: text.hashValue) | 1
        func rnd() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float((seed >> 33) % 1000) / 1000
        }
        let vowels = Set("aeiouáéíóúüAEIOUÁÉÍÓÚÜ")
        var out: [Float] = []
        func silence(_ seconds: Float) {
            let n = Int(seconds * 30)
            out.append(contentsOf: Array(repeating: 0.02, count: max(0, n)))
        }
        func syllable(_ amp: Float) {
            let n = max(3, Int((0.15 + 0.06 * rnd()) * 30))
            for i in 0..<n {
                let t = Float(i) / Float(n - 1)
                let shape = sinf(t * .pi)
                out.append(max(0.08, amp * (0.55 + 0.45 * shape)))
            }
            out.append(contentsOf: Array(repeating: 0.05, count: 1))
        }

        let words = text.split(whereSeparator: { $0 == " " || $0 == "\n" })
        for word in words {
            var groups = 0
            var prevVowel = false
            for ch in word {
                let v = vowels.contains(ch)
                if v && !prevVowel { groups += 1 }
                prevVowel = v
            }
            let syll = max(1, min(6, groups))
            for _ in 0..<syll { syllable(0.55 + 0.45 * rnd()) }
            if word.last == "," || word.last == ";" { silence(0.18) }
            else if word.last == "." || word.last == "?" || word.last == "!" { silence(0.34) }
            else { silence(0.05) }
        }
        if out.count < 12 { out.append(contentsOf: Array(repeating: 0.3, count: 24)) }
        return VoiceEnvelope(values: out)
    }
}
