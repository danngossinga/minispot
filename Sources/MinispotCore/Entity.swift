public enum EntityKind: String, Sendable, Equatable {
    case track, episode, artist, album, playlist, show, ad, unknown
}

public struct Entity: Sendable, Equatable {
    public var uri: String
    public var kind: EntityKind
    public var name: String
    public var coverURL: String?
    public var parentName: String?
    public var parentURI: String?
    public var creators: [Creator]
    public var durationMs: Int?
    public var explicit: Bool

    public struct Creator: Sendable, Equatable {
        public var uri: String?
        public var name: String
        public init(uri: String?, name: String) { self.uri = uri; self.name = name }
    }

    public init(uri: String, kind: EntityKind, name: String, coverURL: String? = nil,
                parentName: String? = nil, parentURI: String? = nil, creators: [Creator] = [],
                durationMs: Int? = nil, explicit: Bool = false) {
        self.uri = uri; self.kind = kind; self.name = name; self.coverURL = coverURL
        self.parentName = parentName; self.parentURI = parentURI; self.creators = creators
        self.durationMs = durationMs; self.explicit = explicit
    }
}
