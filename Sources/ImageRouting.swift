import CoreGraphics
import Foundation

enum ImageRoute: String, Codable { case photo, drawing, texture, pixel, mixed }
struct RoutePrompt: Decodable {
    let route: ImageRoute, prompt: String, vector: [Float]
}
struct RouteChoice {
    let route: ImageRoute, prompt: String
    let score: Float
    var description: String {
        "Automatic · " + route.rawValue + " · “" + prompt + "”"
    }
}
enum ImageRouting {
    private static let prompts = Result { () throws -> [RoutePrompt] in
        guard let url = Bundle.main.url(forResource: "RouterPrompts", withExtension: "json") else { throw ScanFailure.unsupported }
        let rows = try JSONDecoder().decode([RoutePrompt].self, from: Data(contentsOf: url))
        guard Set(rows.map(\.route)).count == 4, rows.allSatisfy({ $0.vector.count == 512 }) else { throw ScanFailure.unsupported }
        return rows
    }
    static func choose(_ image: CGImage) throws -> RouteChoice {
        let v = try styleEmbedding(image)
        let rows = try prompts.get()
        let ranked = rows.map { row in (row, zip(row.vector,v).reduce(Float(0)) { $0 + $1.0 * $1.1 }) }
            .sorted { $0.1 > $1.1 }
        let best = ranked[0]
        let rival = ranked.first { $0.0.route != best.0.route }!
        return RouteChoice(route: best.1 - rival.1 >= 0.018 ? best.0.route : .mixed,
                           prompt: best.0.prompt, score: best.1)
    }
}
