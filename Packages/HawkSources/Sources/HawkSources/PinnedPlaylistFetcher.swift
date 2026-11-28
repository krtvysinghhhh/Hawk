import Foundation
import Network
import Security
import Darwin
import HawkCore

/// Bounded HTTPS/1.1 transport for user-supplied playlist URLs. The exact numeric
/// address validated below is passed to NWConnection; TLS still verifies the
/// original DNS hostname. URLSession cannot bind a separate DNS preflight to its
/// subsequent connection and is intentionally not used for this trust boundary.
enum PinnedPlaylistFetcher {
    static func fetch(_ url: URL, visited: Set<URL> = []) async throws -> Data {
        guard visited.count < 5, !visited.contains(url),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let originalHost = url.host, url.fragment == nil,
              url.port == nil || url.port == 443 else {
            throw HawkError.networkError("Only public HTTPS playlist URLs on port 443 are supported")
        }
        let host = originalHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let address = try validatedAddress(host)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, host)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        let connection = NWConnection(host: NWEndpoint.Host(address), port: 443, using: parameters)
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let path = components?.percentEncodedPath.isEmpty == false ? components!.percentEncodedPath : "/"
        let target = path + (components?.percentEncodedQuery.map { "?" + $0 } ?? "")
        guard !target.contains("\r"), !target.contains("\n"), !host.contains("\r"), !host.contains("\n") else {
            throw HawkError.networkError("Invalid playlist request target")
        }
        let request = Data("GET \(target) HTTP/1.1\r\nHost: \(originalHost)\r\nAccept-Encoding: identity\r\nConnection: close\r\nUser-Agent: HAWK/1.4\r\n\r\n".utf8)
        let exchange = PinnedHTTPExchange(connection: connection)
        let raw = try await exchange.run(request)
        guard let split = raw.range(of: Data("\r\n\r\n".utf8)), split.lowerBound <= 65_536,
              let header = String(data: raw[..<split.lowerBound], encoding: .utf8) else {
            throw HawkError.decodeError("Invalid HTTP playlist headers")
        }
        let lines = header.components(separatedBy: "\r\n")
        guard let status = lines.first?.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else {
            throw HawkError.decodeError("Invalid HTTP status")
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].lowercased()
            guard headers[key] == nil else { throw HawkError.decodeError("Duplicate HTTP header") }
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if [301, 302, 303, 307, 308].contains(status) {
            guard let location = headers["location"], let next = URL(string: location, relativeTo: url)?.absoluteURL else {
                throw HawkError.networkError("Invalid playlist redirect")
            }
            return try await fetch(next, visited: visited.union([url]))
        }
        guard status == 200 else { throw HawkError.invalidResponse(status) }
        guard headers["content-encoding"] == nil || headers["content-encoding"] == "identity" else {
            throw HawkError.decodeError("Compressed playlist responses are not supported")
        }
        let body = Data(raw[split.upperBound...])
        if let transfer = headers["transfer-encoding"] {
            guard transfer.lowercased() == "chunked", headers["content-length"] == nil else {
                throw HawkError.decodeError("Ambiguous HTTP response framing")
            }
            return try decodeChunks(body)
        }
        if let declared = headers["content-length"] {
            guard let length = Int(declared), length >= 0, length == body.count else {
                throw HawkError.decodeError("Truncated or invalid playlist response")
            }
        }
        guard body.count <= UniversalPlaylistImporter.maxPayloadBytes else { throw HawkError.networkError("Playlist exceeds 5 MB") }
        return body
    }

    private static func validatedAddress(_ host: String) throws -> String {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &result) == 0, let first = result else {
            throw HawkError.networkError("Playlist host could not be resolved")
        }
        defer { freeaddrinfo(first) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        var selected: String?
        while let item = cursor {
            let info = item.pointee
            if info.ai_family == AF_INET {
                let address = info.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                guard !UniversalPlaylistImporter.isPrivateOrReservedIPv4(address) else { throw HawkError.networkError("Private playlist destination rejected") }
            } else if info.ai_family == AF_INET6 {
                let address = info.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                guard !UniversalPlaylistImporter.isPrivateOrReservedIPv6(address) else { throw HawkError.networkError("Private playlist destination rejected") }
            } else { throw HawkError.networkError("Unsupported destination address") }
            var numeric = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(info.ai_addr, info.ai_addrlen, &numeric, socklen_t(numeric.count), nil, 0, NI_NUMERICHOST) == 0 else {
                throw HawkError.networkError("Invalid destination address")
            }
            if selected == nil { selected = String(decoding: numeric.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
            cursor = info.ai_next
        }
        guard let selected else { throw HawkError.networkError("No public destination") }
        return selected
    }

    static func decodeChunks(_ data: Data) throws -> Data {
        var cursor = data.startIndex
        var output = Data()
        while cursor < data.endIndex {
            guard let end = data.range(of: Data("\r\n".utf8), in: cursor..<data.endIndex),
                  end.lowerBound - cursor < 128,
                  let line = String(data: data[cursor..<end.lowerBound], encoding: .ascii),
                  let token = line.split(separator: ";").first,
                  let size = Int(token, radix: 16), size >= 0 else { throw HawkError.decodeError("Malformed chunk size") }
            cursor = end.upperBound
            if size == 0 {
                guard data[cursor...].starts(with: Data("\r\n".utf8)) else { throw HawkError.decodeError("Missing chunk terminator") }
                return output
            }
            guard size <= UniversalPlaylistImporter.maxPayloadBytes - output.count,
                  size <= data.endIndex - cursor - 2 else { throw HawkError.decodeError("Truncated or oversized playlist chunk") }
            output.append(data[cursor..<(cursor + size)])
            cursor += size
            guard data[cursor] == 13, data[cursor + 1] == 10 else { throw HawkError.decodeError("Invalid chunk delimiter") }
            cursor += 2
        }
        throw HawkError.decodeError("Missing terminating playlist chunk")
    }
}

private final class PinnedHTTPExchange: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.hawk.playlist.https")
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?
    private var finished = false
    private var received = Data()

    init(connection: NWConnection) { self.connection = connection }

    func run(_ request: Data) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if finished { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation
                lock.unlock()
                connection.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.connection.send(content: request, completion: .contentProcessed { error in
                            if let error { self.finish(.failure(error)) } else { self.receive() }
                        })
                    case .failed(let error): self.finish(.failure(error))
                    case .cancelled: self.finish(.failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 15) { [weak self] in
                    self?.finish(.failure(HawkError.networkError("Playlist request timed out")))
                }
            }
        } onCancel: { self.finish(.failure(CancellationError())) }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32_768) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data {
                guard self.received.count + data.count <= UniversalPlaylistImporter.maxPayloadBytes + 65_536 else {
                    self.finish(.failure(HawkError.networkError("Playlist exceeds 5 MB"))); return
                }
                self.received.append(data)
            }
            if let error { self.finish(.failure(error)) }
            else if complete { self.finish(.success(self.received)) }
            else { self.receive() }
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
        connection.cancel()
    }
}
