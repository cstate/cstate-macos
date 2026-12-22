import Foundation

struct AppLink: Equatable {
    let title: String
    let url: URL
    let symbolName: String
}

enum AppLinks {
    static let menuTitle = "Support & Creator"
    static let menuSymbolName = "heart"

    static var currentVersionTitle: String {
        versionTitle(
            version: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String,
            build: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String
        )
    }

    static func versionTitle(version: String?, build: String?) -> String {
        let version = version.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown"
        guard let build, !build.isEmpty else {
            return "Version \(version)"
        }
        return "Version \(version) (\(build))"
    }

    /// What cooling control needs, and which version of cState has it.
    static let cooling = URL(string: "https://cstate.app/docs/cooling/")!

    static let uncascadeWebsite = AppLink(
        title: "Uncascade Website",
        url: URL(string: "https://www.uncascade.com/")!,
        symbolName: "globe"
    )
    static let uncascadeYouTube = AppLink(
        title: "Uncascade on YouTube",
        url: URL(string: "https://www.youtube.com/@uncascade")!,
        symbolName: "play.rectangle"
    )
    static let reportFeedback = AppLink(
        title: "Report a Bug / Submit Feedback",
        url: URL(string: "https://github.com/cstate/cstate-macos/issues")!,
        symbolName: "exclamationmark.bubble"
    )
    static let contactUncascade = AppLink(
        title: "Contact Uncascade",
        url: URL(string: "https://uncascade.com/contact/")!,
        symbolName: "envelope"
    )
    static let githubSponsors = AppLink(
        title: "Sponsor cState",
        url: URL(string: "https://github.com/mistermantas/sponsors")!,
        symbolName: "heart.circle"
    )

    static let groups: [[AppLink]] = [
        [uncascadeWebsite, uncascadeYouTube],
        [reportFeedback, contactUncascade]
    ]

    static func groups(includingSponsor: Bool) -> [[AppLink]] {
        guard includingSponsor else { return groups }
        return [
            [uncascadeWebsite, uncascadeYouTube],
            [githubSponsors],
            [reportFeedback, contactUncascade]
        ]
    }
}
