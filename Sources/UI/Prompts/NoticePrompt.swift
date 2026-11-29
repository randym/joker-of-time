import AppCore

/// The one place a command's notice becomes its prompt.
@MainActor
enum NoticePrompt {
    static func present(_ notice: Notice) {
        switch notice {
        case .alreadyClockedIn: AlreadyClockedIn.present()
        case .notClockedIn: NotClockedIn.present()
        case .alreadyClockedOut: AlreadyClockedOut.present()
        case .loginFailed: LoginFailed.present()
        case .credentialsRequired: CredentialsRequired.present()
        case .cannotReachSite: CannotReachSite.present()
        case .networkOffline: NetworkOffline.present()
        case .somethingWentWrong: SomethingWentWrong.present()
        case .punchUnconfirmed(let timecard): PunchUnconfirmed.present(showing: timecard)
        }
    }
}
