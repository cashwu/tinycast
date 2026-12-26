import Foundation

/// Content kept as files in a folder of its own, inside the synced folder once one is chosen.
enum ContentFolderKind: String, CaseIterable, Sendable {
    case snippets
    case notes

    var folderName: String {
        switch self {
        case .snippets: "Snippets"
        case .notes: "Notes"
        }
    }

    /// The name a file takes when its own is taken, spelled as the feature itself does.
    func alternative(to fileName: String, _ number: Int) -> String {
        let name = fileName as NSString
        let separator =
            switch self {
            case .snippets: "-"
            case .notes: " "
            }
        return "\(name.deletingPathExtension)\(separator)\(number).\(name.pathExtension)"
    }
}
