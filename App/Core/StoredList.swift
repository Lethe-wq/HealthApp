import Foundation

/// SwiftData sees these fields only as Data. Decode build 5's bare arrays
/// and write the current envelope only when a record is created or edited.
struct StoredList<Element: Codable>: Codable {
    let version: Int
    let items: [Element]

    init(_ items: [Element]) {
        version = 1
        self.items = items
    }

    init(from decoder: Decoder) throws {
        if let fields = try? decoder.container(keyedBy: CodingKeys.self) {
            let version = try fields.decode(Int.self, forKey: .version)
            guard version == 1 else {
                throw DecodingError.dataCorruptedError(forKey: .version, in: fields,
                                                       debugDescription: "Unsupported journal list version")
            }
            self.init(try fields.decode([Element].self, forKey: .items))
        } else {
            self.init(try [Element](from: decoder))
        }
    }
}
