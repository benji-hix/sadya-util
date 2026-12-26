import Foundation

/// Tidies what someone typed or pasted into a host field.
public enum HostInput {
    /// The host in a name, address or pasted web address. Nil when there is none.
    public static func host(from text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let bare = text.hasPrefix("[") && text.hasSuffix("]") ? String(text.dropFirst().dropLast()) : text
        if IPAddress(bare) != nil { return bare }
        guard let parts = URLComponents(string: text.contains("://") ? text : "//" + text),
              var host = parts.encodedHost, !host.isEmpty else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if IPAddress(host) != nil { return host }
        let labels = (host.hasSuffix(".") ? String(host.dropLast()) : host).split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.allSatisfy({ (1...63).contains($0.utf8.count) }),
              // Numbers alone are a mistyped address, not a name.
              !labels.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              host.utf8.allSatisfy({ $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { return nil }
        return host
    }
}

extension HostInput {
    /// Names ending in .local are found on the local network, so looking one
    /// up needs Apple's permission.
    public static func isLocalName(_ host: String) -> Bool {
        let name = host.lowercased()
        return (name.hasSuffix(".") ? String(name.dropLast()) : name).hasSuffix(".local")
    }
}

/// A list of ports such as `22, 80, 8000-8010`.
public enum PortInput {
    public static let limit = 100

    public enum Failure: Error, Equatable { case invalid(String), tooMany, empty }

    public static func ports(from text: String) throws(Failure) -> [UInt16] {
        var ports: Set<UInt16> = []
        for item in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let ends = item.split(separator: "-", omittingEmptySubsequences: false).map { UInt16($0) }
            guard ends.count <= 2, let first = ends[0], let last = ends[ends.count - 1], first > 0, first <= last else {
                throw .invalid(String(item))
            }
            guard Int(last) - Int(first) < limit else { throw .tooMany }
            ports.formUnion(first...last)
            guard ports.count <= limit else { throw .tooMany }
        }
        guard !ports.isEmpty else { throw .empty }
        return ports.sorted()
    }
}
