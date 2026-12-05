import Foundation

struct EmbyItemCounts: Decodable {
    let movieCount: Int?
    let seriesCount: Int?

    enum CodingKeys: String, CodingKey {
        case movieCount = "MovieCount"
        case seriesCount = "SeriesCount"
    }
}

