/// The Bonjour services a scan asks for. iOS lets an app browse only the types
/// listed under NSBonjourServices, so `Config/Info.plist` must match. Asking for
/// every type needs an entitlement that Apple has to approve.
public enum BonjourTypes {
    public static let titles: [String: String] = [
        "_adisk._tcp": "Time Machine",
        "_airplay._tcp": "AirPlay",
        "_companion-link._tcp": "Apple device link",
        "_googlecast._tcp": "Google Cast",
        "_hap._tcp": "HomeKit",
        "_home-assistant._tcp": "Home Assistant",
        "_http._tcp": "Web page",
        "_ipp._tcp": "Printer (IPP)",
        "_ipps._tcp": "Printer (secure IPP)",
        "_matter._tcp": "Matter",
        "_mqtt._tcp": "MQTT",
        "_nfs._tcp": "File sharing (NFS)",
        "_pdl-datastream._tcp": "Printer (raw)",
        "_raop._tcp": "AirPlay audio",
        "_rfb._tcp": "Screen sharing",
        "_scanner._tcp": "Scanner",
        "_sftp-ssh._tcp": "File transfer (SFTP)",
        "_smb._tcp": "File sharing (SMB)",
        "_sonos._tcp": "Sonos",
        "_spotify-connect._tcp": "Spotify Connect",
        "_ssh._tcp": "Remote login (SSH)",
        "_workstation._tcp": "Workstation",
    ]
    public static var all: [String] { titles.keys.sorted() }

    /// Services that carry the device's own name, the best first.
    static let namedAfterDevice = ["_airplay._tcp", "_companion-link._tcp", "_smb._tcp", "_rfb._tcp", "_ssh._tcp", "_ipps._tcp", "_ipp._tcp"]
}
