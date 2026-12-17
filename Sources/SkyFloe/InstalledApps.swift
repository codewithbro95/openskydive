import Foundation

enum InstalledApps {
    static func discover(in directories: [URL]) -> [URL] {
        var applications = [URL]()
        for directory in directories {
            guard let entries = FileManager.default.enumerator(at: directory,
                includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in entries {
                if url.pathExtension.lowercased() == "app" {
                    applications.append(url)
                    entries.skipDescendants()
                } else if entries.level >= 4 {
                    entries.skipDescendants()
                }
            }
        }
        return applications
    }

    static func match(_ name: String, in applications: [URL]) -> URL? {
        let requested = normalize(name)
        guard !requested.isEmpty else { return nil }
        let unique = Set(applications.map { URL(fileURLWithPath: $0.resolvingSymlinksInPath().path, isDirectory: true) })
        let exact = unique.filter { normalize($0.deletingPathExtension().lastPathComponent) == requested }
        if exact.count == 1 { return exact.first }
        if !exact.isEmpty { return nil }
        let localized = unique.filter { url in
            let bundle = Bundle(url: url)
            let names = [bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                         bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String]
            return names.compactMap { $0 }.contains { normalize($0) == requested }
        }
        return localized.count == 1 ? localized.first : nil
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
}
