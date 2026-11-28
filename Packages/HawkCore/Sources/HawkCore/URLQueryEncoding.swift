import Foundation

public extension CharacterSet {
    /// RFC 3986 unreserved characters for one query value. Delimiters such as
    /// ampersand, equals and plus must be encoded rather than injected as syntax.
    static let hawkQueryValueAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
