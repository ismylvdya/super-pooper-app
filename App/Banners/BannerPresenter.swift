import Foundation

/// Puts what the app state reports into banners: the words, the style, the counts and notes under the text, and the
/// page a tap opens. The only place that knows how an event looks.
@MainActor
final class BannerPresenter: AppEventSink {
    private let banners: BannerCenter

    init(banners: BannerCenter) {
        self.banners = banners
    }

    func send(_ event: AppEvent) {
        let banner = Self.banner(for: event)
        if banner.undo != nil || !banner.style.isGood { banners.show(banner) }
    }

    static func banner(for event: AppEvent) -> BannerCenter.Banner {
        switch event {
        case .created(let name): success("banner.created", name)
        case .renamed(let name): success("banner.renamed", name)
        case .descriptionSaved(let name): success("banner.descriptionSaved", name)
        case .archived(let name): success("banner.archived", name)
        case .deleted(let name): success("banner.deleted", name)
        case .restored(let name): success("banner.restored", name)
        case .returned(let name): success("banner.returned", name)
        case .deletedForever(let name): success("banner.deletedForever", name)
        case .undoable(let offer): undoable(offer)
        case .conflictResolved(let name): success("banner.conflictResolved", name)
        case .promoted(let names):
            BannerCenter.Banner(text: L10n.string("banner.promoted"), style: .success, items: names)
        case .fieldsClashed(let name, let fields):
            BannerCenter.Banner(text: L10n.format("banner.conflictSameKey", name), style: .warning,
                                items: fields.map(TaskFieldText.title))
        case .conflictsFound(let names):
            BannerCenter.Banner(text: L10n.string("banner.conflict"), style: .warning,
                                opens: BannerTarget(tab: .settings, routes: [.conflicts]), items: names)
        case .problemsFound(let count):
            BannerCenter.Banner(text: L10n.format("banner.problems", count), style: .problem)
        case .wholeVaultChosen:
            BannerCenter.Banner(text: L10n.string("banner.wholeVault"), style: .warning)
        case .dayTurnSimulated:
            BannerCenter.Banner(text: L10n.string("banner.dayTurnSimulated"), style: .success)
        case .dayTurnPending:
            BannerCenter.Banner(text: L10n.string("banner.dayTurnPending"), style: .warning)
        case .nameRejected(let problem, let name):
            BannerCenter.Banner(text: NoteNameProblemText.describe(problem, name: name), style: .problem)
        case .notificationImageFailed:
            BannerCenter.Banner(text: L10n.string("banner.notificationImageFailed"), style: .warning)
        case .dropRefused(let refusal):
            BannerCenter.Banner(text: dropRefused(refusal), style: .warning)
        case .failure(let failure):
            BannerCenter.Banner(text: FailureText.describe(failure), style: .problem)
        }
    }

    private static func dropRefused(_ refusal: DropRefusal) -> String {
        let place: String
        switch refusal.target {
        case .pool: place = L10n.string("banner.dropRefused.pool")
        case .timeline: place = L10n.string("banner.dropRefused.timeline")
        case .list(let title): place = L10n.string(title)
        }
        return L10n.format(refusal.isHabit ? "banner.dropRefused.habit" : "banner.dropRefused.task", refusal.name, place)
    }

    private static func success(_ key: String, _ name: String) -> BannerCenter.Banner {
        BannerCenter.Banner(text: L10n.format(key, name), style: .success)
    }

    /// One note named in the text; several (Select mode) counted, and each named on its own line under it.
    private static func undoable(_ offer: UndoOffer) -> BannerCenter.Banner {
        let key = String("banner.undoable.") + offer.action.rawValue
        guard offer.names.count > 1 else {
            return BannerCenter.Banner(text: L10n.format(key, offer.name), style: .success, items: offer.along, undo: offer.id)
        }
        return BannerCenter.Banner(text: L10n.format(String("banner.undoable.many.") + offer.action.rawValue, offer.names.count),
                                   style: .success, items: offer.names + offer.along, undo: offer.id)
    }
}
