import Foundation

enum FilterError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(message) = self { return message }; return nil }
}

enum Profile: String, Codable, CaseIterable {
    case fast = "YOLO26 Nano", detail = "YOLO26 Small", medium = "YOLO26 Medium"
    case large = "YOLO26 Large", extraLarge = "YOLO26 Extra Large"
    case vision = "Vision Fast", reference = "Proxy reference"

    var modelName: String? {
        switch self {
        case .fast: return "yolo26n-seg"
        case .detail: return "yolo26s-seg"
        case .medium: return "yolo26m-seg"
        case .large: return "yolo26l-seg"
        case .extraLarge: return "yolo26x-seg"
        case .vision, .reference: return nil
        }
    }
}
enum Target: String, Codable, CaseIterable {
    case both = "People and skin", people = "People", skin = "Exposed skin"
    var label: String {
        switch self {
        case .both: return "Entire person and isolated skin"
        case .people: return "Entire person"
        case .skin: return "Skin only"
        }
    }
}
enum Style: String, Codable, CaseIterable { case solid = "Solid", blur = "Blur", pixelate = "Pixelate" }
enum Shape: String, Codable, CaseIterable { case silhouette = "Silhouette", extended = "Extended silhouette", rectangle = "Rectangle" }

struct Policy: Codable, Equatable {
    let schema, revision: Int
    let personConfidence, skinSeed, skinEdge: Double
    let minimumSkinPixels: Int
    let unanchoredSkinSeed: Double?
    let adultThreshold, adultReviewFraction: Double?
    let ageBoundaryMarginYears, ageGroupMinimumProbability, appearanceMinimumProbability, minimumFacePixels: Double?
    var attributeAgeMargin: Double { ageBoundaryMarginYears ?? 5 }
    var attributeAgeConfidence: Double { ageGroupMinimumProbability ?? 0.80 }
    var attributeAppearanceConfidence: Double { appearanceMinimumProbability ?? 0.90 }
    var attributeMinFacePixels: Double { minimumFacePixels ?? 32 }
    var standaloneSeed: Double { max(skinSeed,unanchoredSkinSeed ?? 0.95) }
    var adultCutoff: Double { adultThreshold ?? 0.5 }
    var reviewFraction: Double { adultReviewFraction ?? 0.5 }

    static func parse(_ data: Data) throws -> Policy {
        guard data.count <= 8192 else { throw FilterError.message("The filter configuration is too large.") }
        let p = try JSONDecoder().decode(Self.self, from: data)
        guard p.schema == 1, p.revision > 0, (0.05...0.95).contains(p.personConfidence),
              (0.5...0.99).contains(p.skinSeed), (0.2...p.skinSeed).contains(p.skinEdge),
              (1...1024).contains(p.minimumSkinPixels), (0.5...0.999).contains(p.unanchoredSkinSeed ?? 0.95),
              (0.01...0.99).contains(p.adultCutoff), (0.05...1).contains(p.reviewFraction),
              (1...12).contains(p.attributeAgeMargin), (0.55...0.99).contains(p.attributeAgeConfidence),
              (0.55...0.99).contains(p.attributeAppearanceConfidence), (16...96).contains(p.attributeMinFacePixels) else {
            throw FilterError.message("This configuration has unsupported values or requires a newer app.")
        }
        return p
    }
    static var localURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Filter Only/filter.json")
    }
    static func current() throws -> Policy {
        let builtIn = try parse(Data(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("filter.json")))
        if let data = try? Data(contentsOf: localURL), let cached = try? parse(data), cached.revision > builtIn.revision { return cached }
        return builtIn
    }
    static func refresh() async throws -> String {
        let url = URL(string: "https://raw.githubusercontent.com/pmeir99/Filter-Only/main/Configuration/filter.json")!
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.bytes(for: req, delegate: TransferMetrics.shared)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FilterError.message("GitHub could not supply the configuration.") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 8192 else { throw FilterError.message("The configuration exceeds 8 KiB.") }
            data.append(byte)
        }
        let fresh = try parse(data)
        return try await PolicyCache.shared.apply(fresh,data:data)
    }
}

private actor PolicyCache {
    static let shared = PolicyCache()
    func apply(_ fresh: Policy, data: Data) throws -> String {
        let current = try Policy.current()
        guard fresh.revision > current.revision else { return "Configuration r\(current.revision) is current." }
        try FileManager.default.createDirectory(at: Policy.localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: Policy.localURL, options: .atomic)
        return "Configuration r\(fresh.revision) is ready for the next scan."
    }
}

struct Settings: Codable, Equatable {
    var profile = Profile.fast
    var target = Target.both {
        didSet { if target != .skin { includeIsolatedSkin = target == .both } }
    }
    private(set) var includeIsolatedSkin = true
    var skinOnly: Bool {
        get { target == .skin }
        set { target = newValue ? .skin : (includeIsolatedSkin ? .both : .people) }
    }
    var workflowModel: WorkflowModel?
    var checksAdult: Bool { workflowModel.map { $0 == .adult } ?? nsfwBlock }
    var estimatesPeople: Bool { workflowModel.map { $0 == .attributes } ?? personDetails }
    var coverageLabel: String { workflowModel?.coverage ?? target.label }
    var automaticRouting = true
    var artworkRecovery = true
    var nsfwBlock = true
    var personDetails = false
    var style = Style.solid
    var shape = Shape.silhouette
    var strength = 0.35, pixelSize = 0.35, margin = 0.0
    var color = "222222"
    var fastVideoFiltration = false

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        profile = try values.decode(Profile.self, forKey: .profile)
        target = try values.decode(Target.self, forKey: .target)
        if target == .skin {
            includeIsolatedSkin = try values.decodeIfPresent(Bool.self, forKey: .includeIsolatedSkin) ?? true
        } else {
            includeIsolatedSkin = target == .both
        }
        workflowModel = try values.decodeIfPresent(WorkflowModel.self, forKey: .workflowModel)
        automaticRouting = try values.decodeIfPresent(Bool.self, forKey: .automaticRouting) ?? (profile == .fast)
        artworkRecovery = try values.decodeIfPresent(Bool.self, forKey: .artworkRecovery) ?? true
        nsfwBlock = try values.decodeIfPresent(Bool.self, forKey: .nsfwBlock) ?? true
        personDetails = try values.decodeIfPresent(Bool.self, forKey: .personDetails) ?? false
        style = try values.decode(Style.self, forKey: .style)
        shape = try values.decode(Shape.self, forKey: .shape)
        strength = try values.decode(Double.self, forKey: .strength)
        pixelSize = try values.decode(Double.self, forKey: .pixelSize)
        margin = try values.decode(Double.self, forKey: .margin)
        color = try values.decode(String.self, forKey: .color)
        fastVideoFiltration = try values.decodeIfPresent(Bool.self, forKey: .fastVideoFiltration) ?? false
    }
    var environment: [String: String] {
        let skinMask = workflowModel.map { $0 == .exposedSkin } ?? skinOnly
        let geometry = workflowModel?.boxes == true ? Shape.rectangle : (skinMask ? .silhouette : shape)
        return ["FILTER_STYLE":style.rawValue, "FILTER_SHAPE":geometry.rawValue, "FILTER_STRENGTH":String(strength),
         "FILTER_PIXEL_SIZE":String(pixelSize), "FILTER_MARGIN":skinMask ? "0" : String(margin), "FILTER_COLOR":color]
    }
}
