import Foundation

enum FilterError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(message) = self { return message }; return nil }
}

enum Profile: String, Codable, CaseIterable {
    case fast = "YOLO26 Nano", detail = "YOLO26 Small", vision = "Vision Fast", reference = "Proxy reference"
}
enum Target: String, Codable, CaseIterable { case both = "People and skin", people = "People", skin = "Exposed skin" }
enum Style: String, Codable, CaseIterable { case solid = "Solid", blur = "Blur", pixelate = "Pixelate" }
enum Shape: String, Codable, CaseIterable { case silhouette = "Silhouette", rectangle = "Rectangle" }

struct Policy: Codable, Equatable {
    let schema, revision: Int
    let personConfidence, skinSeed, skinEdge: Double
    let minimumSkinPixels: Int
    let unanchoredSkinSeed: Double?
    var standaloneSeed: Double { max(skinSeed,unanchoredSkinSeed ?? 0.95) }

    static func parse(_ data: Data) throws -> Policy {
        guard data.count <= 8192 else { throw FilterError.message("The filter configuration is too large.") }
        let p = try JSONDecoder().decode(Self.self, from: data)
        guard p.schema == 1, p.revision > 0, (0.05...0.95).contains(p.personConfidence),
              (0.5...0.99).contains(p.skinSeed), (0.2...p.skinSeed).contains(p.skinEdge),
              (1...1024).contains(p.minimumSkinPixels), (0.5...0.999).contains(p.unanchoredSkinSeed ?? 0.95) else {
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
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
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
    var target = Target.both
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
        style = try values.decode(Style.self, forKey: .style)
        shape = try values.decode(Shape.self, forKey: .shape)
        strength = try values.decode(Double.self, forKey: .strength)
        pixelSize = try values.decode(Double.self, forKey: .pixelSize)
        margin = try values.decode(Double.self, forKey: .margin)
        color = try values.decode(String.self, forKey: .color)
        fastVideoFiltration = try values.decodeIfPresent(Bool.self, forKey: .fastVideoFiltration) ?? false
    }
    var environment: [String: String] {
        ["FILTER_STYLE":style.rawValue, "FILTER_SHAPE":shape.rawValue, "FILTER_STRENGTH":String(strength),
         "FILTER_PIXEL_SIZE":String(pixelSize), "FILTER_MARGIN":String(margin), "FILTER_COLOR":color]
    }
}
