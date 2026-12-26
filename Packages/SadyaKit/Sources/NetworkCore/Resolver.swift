import Foundation

public enum Resolver {
    public enum Failure: Error, Equatable { case notFound, unavailable }

    /// The addresses for a name, the one the system would try first in front.
    public static func addresses(for host: String) async throws(Failure) -> [IPAddress] {
        if let address = IPAddress(host) { return [address] }
        let result: Result<[IPAddress], Failure> = await withCheckedContinuation { done in
            // This call blocks, so it stays off Swift's own threads.
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: look(up: host)) }
        }
        return try result.get()
    }

    private static func look(up host: String) -> Result<[IPAddress], Failure> {
        var hints = addrinfo()
        hints.ai_flags = AI_ADDRCONFIG
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        let code = getaddrinfo(host, nil, &hints, &list)
        guard code == 0 else { return .failure(code == EAI_NONAME || code == EAI_NODATA ? .notFound : .unavailable) }
        defer { freeaddrinfo(list) }
        var found: [IPAddress] = []
        for entry in sequence(first: list, next: { $0?.pointee.ai_next }) {
            if let raw = entry?.pointee.ai_addr, let address = IPAddress(raw), !found.contains(address) { found.append(address) }
        }
        return found.isEmpty ? .failure(.notFound) : .success(found)
    }
}
