import Foundation
import JavaScriptCore

enum Resources {
    /// Looks in the app bundle first, then next to the sources (for `swift run`).
    static func url(_ name: String, _ ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) { return url }
        let local = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/\(name).\(ext)")
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }
}

struct Paint: Codable, Identifiable, Hashable {
    var name: String
    var brand: String
    var hex: String
    var hue: String
    var value: Double
    var chroma: Double
    var id: String { brand + "|" + name }
}

struct PaintRecipe {
    var hex: String
    var parts: [(paint: Paint, percent: Int)]
    var deltaE: Double
    var text: String {
        parts.filter { $0.percent > 0 }.map { "\($0.paint.name) \($0.percent)%" }.joined(separator: " + ")
    }
}

/// Spectral (Kubelka-Munk) paint mixing using the bundled spectral.js and the
/// Gamblin / Winsor & Newton catalog from Notan Studio.
final class PaintMixer {
    static let shared = PaintMixer()

    let paints: [Paint]
    private let context: JSContext?
    private let queue = DispatchQueue(label: "lava.paintmixer")

    static let defaultOwned = ["Titanium White", "Cadmium Yellow Light", "Yellow Ochre", "Cadmium Red Light",
                               "Alizarin Crimson Permanent", "Burnt Sienna", "Burnt Umber", "Ultramarine Blue", "Ivory Black"]
        .map { "Gamblin|" + $0 }

    private init() {
        var loaded: [Paint] = []
        if let url = Resources.url("paints", "json"), let data = try? Data(contentsOf: url) {
            loaded = (try? JSONDecoder().decode([Paint].self, from: data)) ?? []
        }
        paints = loaded
        let ctx = JSContext()
        if let ctx, let spectral = Resources.url("spectral", "js"), let mixer = Resources.url("mixer", "js"),
           let spectralSource = try? String(contentsOf: spectral, encoding: .utf8), let mixerSource = try? String(contentsOf: mixer, encoding: .utf8),
           let paintsJSON = try? String(data: JSONEncoder().encode(loaded), encoding: .utf8) {
            ctx.exceptionHandler = { _, exception in NSLog("PaintMixer JS error: \(exception?.toString() ?? "?")") }
            ctx.evaluateScript("globalThis.PAINTS = \(paintsJSON);")
            ctx.evaluateScript(spectralSource)
            ctx.evaluateScript(mixerSource)
            context = ctx
        } else {
            context = nil
        }
    }

    var whiteIndex: Int { paints.lastIndex { $0.name == "Titanium White" && $0.brand == "Gamblin" } ?? -1 }

    func recipe(for rgb: [UInt8], owned: [String]) -> PaintRecipe? {
        queue.sync {
            guard let context else { return nil }
            let indices = owned.compactMap { id in paints.firstIndex { $0.id == id } }
            guard !indices.isEmpty,
                  let fn = context.objectForKeyedSubscript("closestOwnedRecipe"),
                  let result = fn.call(withArguments: [rgb.map { Int($0) }, indices, whiteIndex])?.toString(),
                  let data = result.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let hex = json["hex"] as? String,
                  let paint = json["paint"] as? Int, let second = json["second"] as? Int,
                  let ratio = (json["ratio"] as? NSNumber)?.doubleValue, let white = (json["white"] as? NSNumber)?.doubleValue,
                  let deltaE = (json["deltaE"] as? NSNumber)?.doubleValue else { return nil }
            let w = white / 100, t = ratio / 100
            var parts: [(Paint, Int)] = []
            if paint == second {
                parts.append((paints[paint], Int(((1 - w) * 100).rounded())))
            } else {
                parts.append((paints[paint], Int(((1 - t) * (1 - w) * 100).rounded())))
                parts.append((paints[second], Int((t * (1 - w) * 100).rounded())))
            }
            if w > 0, whiteIndex >= 0 { parts.append((paints[whiteIndex], Int((w * 100).rounded()))) }
            parts.sort { $0.1 > $1.1 }
            return PaintRecipe(hex: hex, parts: parts.map { (paint: $0.0, percent: $0.1) }, deltaE: deltaE)
        }
    }
}
