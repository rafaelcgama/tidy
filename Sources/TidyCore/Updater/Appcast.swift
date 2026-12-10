import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// One release in a Sparkle appcast.
public struct AppcastItem: Equatable, Sendable {
    /// Compared with the app's CFBundleVersion.
    public let version: String
    public let shortVersion: String?
    public let downloadURL: URL?
    public let releaseNotesURL: URL?
    public let minimumSystemVersion: String?
    /// Non-nil for beta or other opt-in channels.
    public let channel: String?

    public var displayVersion: String { shortVersion ?? version }
}

public enum AppcastParser {
    public static func parse(_ data: Data) -> [AppcastItem] {
        guard data.count <= 2 * 1024 * 1024 else { return [] }
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse() else { return [] }
        return delegate.items
    }

    /// The newest release this Mac can run, from the default channel.
    public static func latest(in items: [AppcastItem], osVersion: String) -> AppcastItem? {
        items
            .filter { $0.channel == nil }
            .filter { $0.minimumSystemVersion.map { !VersionComparator.isNewer($0, than: osVersion) } ?? true }
            .max { VersionComparator.compare($0.version, $1.version) == .orderedAscending }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var items: [AppcastItem] = []
        private var inItem = false
        private var fields: [String: String] = [:]
        private var enclosure: [String: String] = [:]
        private var text = ""

        private static func httpsURL(_ text: String) -> URL? {
            guard let url = URL(string: text), url.scheme?.lowercased() == "https",
                  url.host != nil, url.user == nil, url.password == nil else { return nil }
            return url
        }

        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
            parser.abortParsing()
        }

        func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
            parser.abortParsing()
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            text = ""
            if elementName == "item" {
                inItem = true
                fields = [:]
                enclosure = [:]
            } else if inItem, elementName == "enclosure" {
                enclosure = attributeDict
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard text.utf8.count + string.utf8.count <= 64 * 1024 else { parser.abortParsing(); return }
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            guard inItem else { return }
            if elementName == "item" {
                inItem = false
                let version = fields["sparkle:version"] ?? enclosure["sparkle:version"]
                guard let version, !version.isEmpty, items.count < 500 else { parser.abortParsing(); return }
                items.append(AppcastItem(
                    version: version,
                    shortVersion: fields["sparkle:shortVersionString"] ?? enclosure["sparkle:shortVersionString"],
                    downloadURL: enclosure["url"].flatMap(Self.httpsURL),
                    releaseNotesURL: fields["sparkle:releaseNotesLink"].flatMap(Self.httpsURL),
                    minimumSystemVersion: fields["sparkle:minimumSystemVersion"],
                    channel: fields["sparkle:channel"]))
            } else {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { fields[elementName] = value }
            }
            text = ""
        }
    }
}
