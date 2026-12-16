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
        var pixels: Int? = nil
        /// Apple Vision feature print, for finding similar images (see Similarity).
        var featurePrint: Similarity.Vector? = nil
        /// How far the head is turned away, in degrees: 0 facing you, 90 profile, 180 the back of the head.
        var headTurn: Double? = nil
        var fullBody = false
        /// A person is what the picture is of (not a landscape, animal or cartoon with someone in it).
        var personSubject = false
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
    static let version = 6

    /// What the head-turn estimate looks at, pulled out so it can be tested on its own.
    struct HeadEvidence {
        /// Yaw of the largest face Vision found, in radians, or nil when no face was found.
        var faceYaw: Double?
        /// Nose or an eye seen clearly (pose confidence ≥ 0.3).
        var faceFeatures: Bool
        /// Both eyes seen clearly.
        var bothEyes: Bool = false
        /// An ear seen clearly.
        var ears: Bool
        /// Both ears seen clearly.
        var bothEars: Bool = false
        /// Neck or a shoulder seen clearly.
        var upperBody: Bool
        /// Tallest person box, as a share of the image height.
        var tallestHuman: Double
    }

    /// Estimated head turn in degrees (0 = facing you, 90 = profile, 135 = lost profile, 180 = back of
    /// the head), or nil when there's no person to judge.
    static func headTurn(_ e: HeadEvidence) -> Double? {
        if let yaw = e.faceYaw { return min(90, abs(yaw) * 180 / .pi) }
        // No face measured: judge by which features the pose finds. Both eyes means it's facing us
        // more than a profile does; a single eye or just the nose is a profile.
        if e.faceFeatures {
            if e.bothEyes { return e.bothEars ? 15 : 40 }
            return 90
        }
        if e.ears { return 135 }
        if e.upperBody || e.tallestHuman >= 0.45 { return 180 }
        return nil
    }

    /// The Back view setting: a person turned at least `from` degrees, not a full figure, goes to Not Used.
    static let defaultBackViewFrom = 120.0
    static func isBackView(headTurn: Double?, personSubject: Bool, fullBody: Bool, from: Double) -> Bool {
        guard personSubject, !fullBody, let headTurn else { return false }
        return headTurn >= from
    }

    /// Sub-tag for a head by how far it's turned.
    static func turnTag(_ degrees: Double) -> String {
        degrees < 17 ? "Front" : degrees < 43 ? "Three-quarter" : degrees <= 100 ? "Profile" : degrees < 160 ? "Lost profile" : "Back of head"
    }

    static func classify(url: URL) -> Result? {
        guard let image = ImageLoader.cgImage(at: url, maxEdge: 1024) else { return nil }
        var result = classify(image: image)
        result.pixels = Similarity.pixelCount(url)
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
        let printRequest = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([faceRequest, poseRequest, humanRequest, sceneRequest])
        // On its own so a failure here can't cost the sorting.
        try? handler.perform([printRequest])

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

        let upperBody = bodies.contains { $0.upper }
        let turn = headTurn(HeadEvidence(
            faceYaw: faces.first.map { $0.yaw?.doubleValue ?? 0 },
            faceFeatures: bodies.contains { $0.faceFeatures },
            bothEyes: bodies.contains { $0.bothEyes },
            ears: bodies.contains { $0.ears },
            bothEars: bodies.contains { $0.bothEars },
            upperBody: upperBody,
            tallestHuman: tallestHuman))
        let otherSubject = animal || cartoon || sceneScore >= 0.5
        let personSubject = !otherSubject && (faceArea >= 0.025 || upperBody || tallestHuman >= 0.45)
        // A head turned away with no face found: still a head, and the Back view setting decides if it's hidden.
        let turnedAway = personSubject && faces.isEmpty && fullBody == nil && (turn ?? 0) > 90

        if cartoon && flat {
            category = .animation; confidence = 0.85
        } else if animal && faceArea < 0.025 && fullBody == nil {
            category = .creature; confidence = has(artWords) ? 0.72 : 0.85
        } else if cartoon && faceArea < 0.10 {
            category = .animation; confidence = 0.6; tags.append("Animation?")
        } else if turnedAway && !bodies.contains(where: { $0.hip && $0.height >= 0.35 }) {
            category = .heads; confidence = upperBody ? 0.8 : 0.65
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
            if let turn { tags.append(turnTag(turn)) }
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
        let featurePrint = (printRequest.results?.first).flatMap(Similarity.vector)
        return Result(category: category, tags: tags, confidence: confidence, featurePrint: featurePrint, headTurn: turn,
                      fullBody: fullBody != nil, personSubject: personSubject)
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
        var ears = false
        var bothEyes = false
        var bothEars = false

        init(_ observation: VNHumanBodyPoseObservation) {
            let all = (try? observation.recognizedPoints(.all)) ?? [:]
            // Pose guesses a nose on the back of a head at low confidence, so only clear sightings count.
            faceFeatures = [.nose, .leftEye, .rightEye].contains { (all[$0]?.confidence ?? 0) >= 0.3 }
            ears = [.leftEar, .rightEar].contains { (all[$0]?.confidence ?? 0) >= 0.3 }
            bothEyes = [.leftEye, .rightEye].allSatisfy { (all[$0]?.confidence ?? 0) >= 0.3 }
            bothEars = [.leftEar, .rightEar].allSatisfy { (all[$0]?.confidence ?? 0) >= 0.3 }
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
