import Foundation
import HawkCore

public enum ProviderSearchFailureKind: String, Sendable, Equatable {
    case offline
    case timeout
    case authentication
    case server
    case parsing
    case unavailable

    public static func classify(_ error: Error) -> Self {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return .offline
            case .timedOut:
                return .timeout
            case .userAuthenticationRequired, .userCancelledAuthentication:
                return .authentication
            default:
                return .unavailable
            }
        }
        guard let hawkError = error as? HawkError else { return .unavailable }
        switch hawkError {
        case .unauthorized, .authRequired:
            return .authentication
        case .invalidResponse(let status) where status == 401 || status == 403:
            return .authentication
        case .invalidResponse(let status) where status >= 500:
            return .server
        case .decodeError:
            return .parsing
        case .sourceUnavailable:
            return .unavailable
        case .networkError(let detail):
            let normalized = detail.lowercased()
            if normalized.contains("offline") || normalized.contains("not connected") { return .offline }
            if normalized.contains("timed out") || normalized.contains("timeout") { return .timeout }
            return .unavailable
        default:
            return .unavailable
        }
    }

    public static func classifyCombined(_ failures: [Self]) -> Self {
        for priority in [Self.offline, .authentication, .timeout, .server, .parsing, .unavailable] {
            if failures.contains(priority) { return priority }
        }
        return .unavailable
    }

    public var userMessage: String {
        switch self {
        case .offline: return "You’re offline. Local results are still available."
        case .timeout: return "The music service timed out. Try again."
        case .authentication: return "The music service needs authentication. Check its connection in Settings."
        case .server: return "The music service is temporarily unavailable."
        case .parsing: return "The music service returned an unsupported response."
        case .unavailable: return "The music service could not complete the search."
        }
    }
}

public struct ProviderSearchFailure: Sendable, Equatable {
    public let providerName: String
    public let kind: ProviderSearchFailureKind

    public init(providerName: String, error: Error) {
        self.providerName = providerName
        self.kind = ProviderSearchFailureKind.classify(error)
    }

    public var userMessage: String { "\(providerName): \(kind.userMessage)" }
}

public struct ProviderSearchResponse: Sendable, Equatable {
    public let providerName: String
    public let songs: [Song]
    public let failure: ProviderSearchFailure?

    public static func success(providerName: String, songs: [Song]) -> Self {
        Self(providerName: providerName, songs: songs, failure: nil)
    }

    public static func failed(providerName: String, error: Error) -> Self {
        Self(providerName: providerName, songs: [], failure: ProviderSearchFailure(providerName: providerName, error: error))
    }
}

public struct ProviderSearchSummary: Sendable, Equatable {
    public let songs: [Song]
    public let failures: [ProviderSearchFailure]

    public static func merge(localSongs: [Song], responses: [ProviderSearchResponse]) -> Self {
        Self(
            songs: TrackDeduplicator.deduplicate(localSongs + responses.flatMap(\.songs)),
            failures: responses.compactMap(\.failure)
        )
    }
}

public struct SearchRequestSequence: Sendable {
    private var latest: UInt64 = 0

    public init() {}

    public mutating func begin() -> UInt64 {
        latest &+= 1
        return latest
    }

    public func accepts(_ request: UInt64) -> Bool { request == latest }
}
