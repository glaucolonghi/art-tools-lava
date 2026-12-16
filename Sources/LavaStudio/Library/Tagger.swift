import Foundation
import Vision
import CoreGraphics

/// Sorts a reference into Heads, Figure, Landscape & City, Animation or Creature using Apple Vision
/// plus a flat-color measure for cel-shaded art, on device.
enum Tagger {
    struct Result {
        var category: RefCategory
        var tags: [String]
        var confidence: Double
        var fingerprint: String? = nil
        var pixels: Int? = nil
        var needsReview: Bool { confidence < 0.7 }
    }

    private static let cityWords = ["city", "street", "building", "skyscraper", "architecture", "bridge", "road", "urban",
                                    "tower", "house", "alley", "downtown", "plaza", "church", "cathedral", "castle", "harbor", "structure"]
    private static let sceneWords = ["landscape", "mountain", "sky", "land", "field", "forest", "tree", "shore", "beach", "ocean",
                                     "sea", "lake", "river", "water", "cliff", "desert", "hill", "valley", "sunset", "cloud",
                                     "grass", "outdoor", "canyon", "snow", "coast", "countryside"] + cityWords
    private static let waterWords = ["ocean", "sea", "lake", "river", "water", "shore", "beach", "coast", "harbor"]
    private static let stillLifeWords = ["food", "fruit", "flower", "vase", "bottle", "cup", "bowl", "plate", "vegetable", "still"]
    private static let artWords = ["painting", "drawing", "illustration", "sketch", "art", "sculpture", "statue"]
    private static let cartoonWords = ["cartoon", "anime", "animation", "comic", "illustration", "clip_art", "clipart", "toy"]
    private static let animalWords = ["animal", "mammal", "dog", "cat", "bird", "horse", "insect", "reptile", "fish", "wildlife",
                                      "lion", "tiger", "bear", "wolf", "fox", "deer", "elephant", "monkey", "ape", "owl", "eagle",
                                      "snake", "lizard", "frog", "shark", "whale", "octopus", "crab", "spider", "dinosaur", "dragon",
                                      "monster", "creature", "bull", "cow", "goat", "sheep", "rabbit", "rodent", "bat", "feline", "canine"]

    /// Bump when the rules change so auto-sorted references get sorted again.
    static let version = 4

    /// What the back-view rule looks at, pulled out so it can be tested on its own.
    struct BackViewEvidence {
        var faceCount: Int
        /// Neck or a shoulder seen clearly (pose confidence ≥ 0.3).
        var upperBody: Bool
        /// Nose or an eye seen at all (pose confidence ≥ 0.1).
        var faceFeatures: Bool
        var fullBody: Bool
        /// Tallest person box, as a share of the image height.
        var tallestHuman: Double
        /// Landscape, animal or cartoon labels say the person isn't the subject.
        var otherSubject: Bool
    }

    /// A head or bust seen from behind, with no face at all: confidence, or nil if it isn't one.
    static func backView(_ e: BackViewEvidence) -> Double? {
        guard e.faceCount == 0, !e.faceFeatures, !e.fullBody, !e.otherSubject else { return nil }
        if e.upperBody { return 0.75 }
        if e.tallestHuman >= 0.45 { return 0.6 }
        return nil
    }

    static func classify(url: URL) -> Result? {
        guard let image = ImageLoader.cgImage(at: url, maxEdge: 1024) else { return nil }
        var result = classify(image: image)
        result.fingerprint = Duplicates.fingerprint(image)
        result.pixels = Duplicates.pixelCount(url)
        return result
    }

    static func classify(image: CGImage) -> Result {
        let faceRequest = VNDetectFaceRectanglesRequest()
        if VNDetectFaceRectanglesRequest.supportedRevisions.contains(VNDetectFaceRectanglesRequestRevision3) {
            faceRequest.revision = VNDetectFaceRectanglesRequestRevision3
        }
        let poseRequest = VNDetectHumanBodyPoseRequest()
        let humanRequest = VNDetectHumanRectanglesRequest()
        humanRequest.upperBodyOnly = false
        let sceneRequest = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([faceRequest, poseRequest, humanRequest, sceneRequest])

        let faces = (faceRequest.results ?? []).sorted { area($0.boundingBox) > area($1.boundingBox) }
        let faceArea = faces.first.map { area($0.boundingBox) } ?? 0
        let bodies = (poseRequest.results ?? []).map(Body.init)
        let humans = humanRequest.results ?? []
        let tallestHuman = humans.map { $0.boundingBox.height }.max() ?? 0
        let labels = (sceneRequest.results ?? []).filter { $0.confidence >= 0.15 }.map { $0.identifier.lowercased() }
        func has(_ words: [String]) -> Bool { labels.contains { label in words.contains { label.contains($0) } } }
        let scored = (sceneRequest.results ?? []).map { ($0.identifier.lowercased(), $0.confidence) }
        func score(_ words: [String]) -> Float {
            scored.filter { pair in words.contains { pair.0.contains($0) } }.map { $0.1 }.max() ?? 0
        }

        var category: RefCategory
        var confidence: Double
        var tags: [String] = []
        let fullBody = bodies.filter { $0.hip && ($0.knee || $0.ankle) && $0.height >= 0.3 }.max { $0.height < $1.height }

        let cartoon = has(cartoonWords)
        let flat = flatness(image) > 0.62
        // An animal only counts when it is the subject: a few gulls over a beach should stay a landscape.
        let animalScore = score(animalWords)
        let sceneScore = score(sceneWords)
        let animal = animalScore >= 0.3 && animalScore >= sceneScore * 0.8

        let backView = Tagger.backView(BackViewEvidence(
            faceCount: faces.count,
            upperBody: bodies.contains { $0.upper },
            faceFeatures: bodies.contains { $0.faceFeatures },
            fullBody: fullBody != nil,
            tallestHuman: tallestHuman,
            otherSubject: animal || cartoon || sceneScore >= 0.5))

        if cartoon && flat {
            category = .animation; confidence = 0.85
        } else if animal && faceArea < 0.025 && fullBody == nil {
            category = .creature; confidence = has(artWords) ? 0.72 : 0.85
        } else if cartoon && faceArea < 0.10 {
            category = .animation; confidence = 0.6; tags.append("Animation?")
        } else if let backView {
            // Back of a head: no face to study, so it's set aside.
            category = .skip; confidence = backView
            tags.append(backView >= 0.7 ? "Back view" : "Back view?")
        } else if faceArea >= 0.10 {
            category = .heads; confidence = 0.95
        } else if let body = fullBody {
            category = .figure
            confidence = body.ankle ? 0.92 : 0.78
            if faceArea >= 0.05 { confidence = 0.6; tags.append("Head or figure?") }
        } else if faceArea >= 0.025 {
            category = .heads; confidence = faceArea >= 0.045 ? 0.88 : 0.68
        } else if bodies.contains(where: { $0.hip && $0.height >= 0.35 }) || tallestHuman >= 0.45 {
            category = .figure; confidence = 0.62; tags.append("Half figure")
        } else {
            category = .places
            if has(stillLifeWords) && !has(sceneWords) {
                confidence = 0.45; tags.append("Still life?")
            } else if has(sceneWords) {
                confidence = 0.9
            } else {
                confidence = (faces.isEmpty && bodies.isEmpty) ? 0.6 : 0.75
            }
        }

        switch category {
        case .heads:
            if let yaw = faces.first?.yaw?.doubleValue {
                let a = abs(yaw)
                tags.append(a < 0.3 ? "Front" : a < 0.75 ? "Three-quarter" : "Profile")
            }
            if faces.count > 1 { tags.append("Group") }
        case .figure:
            if let body = fullBody ?? bodies.max(by: { $0.height < $1.height }) {
                tags.append(body.seated ? "Seated" : "Standing")
                if body.armsRaised { tags.append("Arms raised") }
            }
            if max(bodies.count, humans.count) > 1 { tags.append("Several figures") }
        case .places:
            if has(cityWords) { tags.append("City") } else if has(sceneWords) { tags.append("Landscape") }
            if has(waterWords) { tags.append("Water") }
            if !bodies.isEmpty || !faces.isEmpty { tags.append("People") }
        case .animation:
            if !faces.isEmpty || !bodies.isEmpty { tags.append("Character") } else { tags.append("Background") }
            if flat { tags.append("Flat color") }
        case .creature:
            if has(["dragon", "dinosaur", "monster", "creature"]) { tags.append("Fantasy") }
            if has(["bird", "eagle", "owl"]) { tags.append("Bird") }
            if has(["insect", "spider", "crab", "octopus"]) { tags.append("Invertebrate") }
            if has(["reptile", "snake", "lizard", "frog"]) { tags.append("Reptile") }
            if has(["mammal", "dog", "cat", "horse", "lion", "tiger", "bear", "wolf", "fox", "deer", "elephant", "monkey", "ape", "bull", "cow", "goat", "sheep", "rabbit", "feline", "canine"]) { tags.append("Mammal") }
        default: break
        }
        if has(artWords) { tags.append("Artwork") }
        return Result(category: category, tags: tags, confidence: confidence)
    }

    private static func area(_ r: CGRect) -> Double { Double(r.width * r.height) }

    /// Share of pixels covered by the 12 most common coarse colors. Cel-shaded art scores high, photos low.
    static func flatness(_ image: CGImage) -> Double {
        guard let small = PixelImage(cgImage: image, maxEdge: 96) else { return 0 }
        var bins = [Int](repeating: 0, count: 4096)
        for i in 0..<small.count {
            let r = Int(small.rgba[i * 4] >> 4), g = Int(small.rgba[i * 4 + 1] >> 4), b = Int(small.rgba[i * 4 + 2] >> 4)
            bins[(r << 8) | (g << 4) | b] += 1
        }
        let top = bins.sorted(by: >).prefix(12).reduce(0, +)
        return Double(top) / Double(max(1, small.count))
    }

    private struct Body {
        var hip = false, knee = false, ankle = false
        var height = 0.0
        var seated = false
        var armsRaised = false
        var upper = false
        var faceFeatures = false

        init(_ observation: VNHumanBodyPoseObservation) {
            let all = (try? observation.recognizedPoints(.all)) ?? [:]
            faceFeatures = [.nose, .leftEye, .rightEye].contains { (all[$0]?.confidence ?? 0) >= 0.1 }
            let points = all.filter { $0.value.confidence > 0.3 }
            upper = points[.neck] != nil || points[.leftShoulder] != nil || points[.rightShoulder] != nil
            func y(_ joint: VNHumanBodyPoseObservation.JointName) -> Double? { points[joint].map { Double($0.location.y) } }
            hip = y(.leftHip) != nil || y(.rightHip) != nil
            knee = y(.leftKnee) != nil || y(.rightKnee) != nil
            ankle = y(.leftAnkle) != nil || y(.rightAnkle) != nil
            let ys = points.values.map { Double($0.location.y) }
            height = (ys.max() ?? 0) - (ys.min() ?? 0)
            if let hipY = y(.leftHip) ?? y(.rightHip), let kneeY = y(.leftKnee) ?? y(.rightKnee), height > 0 {
                seated = abs(hipY - kneeY) < 0.12 * height
            }
            if let shoulder = y(.leftShoulder) ?? y(.rightShoulder), let wrist = [y(.leftWrist), y(.rightWrist)].compactMap({ $0 }).max() {
                armsRaised = wrist > shoulder + 0.02
            }
        }
    }
}
