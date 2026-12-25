import Foundation

/// Share on the workout page sends the website's short link (review round 2, U4): the app opens it
/// where it is installed, the website everywhere else. Same rule as the web's `linkFor`.
enum WorkoutLink {
    /// What JavaScript's `encodeURIComponent` leaves as it is, so both apps send the same link.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")

    static func url(id: String) -> URL? {
        id.addingPercentEncoding(withAllowedCharacters: unreserved)
            .flatMap { URL(string: "https://tigerworkouts.com/#/w/\($0)") }
    }
}

extension Runsheet {
    /// Opens for anyone who has its link: listed publicly, or shared by link.
    var opensByLink: Bool { isPublic == true || unlisted == true }
}

extension Store {
    /// Whether Share can be offered: a workout of yours (Share opens it up), a catalogue one, or
    /// someone else's that its link already opens. A coach's private workout is not yours to share.
    func canShare(_ r: Runsheet) -> Bool {
        isMine(r) || catalogue.contains { $0.key == r.key } || (workout(id: r.key)?.opensByLink ?? false)
    }

    /// The link, once it opens for whoever gets it: a workout of yours has to be on the server as
    /// public or shared by link first. Nil when it could not be put there.
    func shareLink(id: String) async -> URL? {
        guard myWorkouts.contains(where: { $0.key == id }) else { return WorkoutLink.url(id: id) }
        await pushWorkouts()
        let sent = !pendingWorkouts.contains { $0.key == id }
            && (myWorkouts.first { $0.key == id }?.opensByLink ?? false)
        // An edit still queued does not close a link the server already opens.
        guard await cloudSignedIn(), sent || syncedWorkouts[id]?.sheet.opensByLink == true else { return nil }
        return WorkoutLink.url(id: id)
    }
}
