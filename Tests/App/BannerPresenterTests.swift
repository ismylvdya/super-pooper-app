import Foundation
import Testing
@testable import SuperPooperApp

/// The app state's events in words: the text, the style, the elements under the text and the page a tap opens.
@MainActor
struct BannerPresenterTests {
    private func banner(_ event: AppEvent) -> BannerCenter.Banner { BannerPresenter.banner(for: event) }

    /// Select mode: the text counts the notes, each named on its own line under it, never joined in one line.
    @Test func aBatchUndoBannerCountsTheNotes() {
        let offer = UndoOffer(id: UUID(), action: .delete, names: ["Milk", "Bank"], along: ["Draft"])
        let batch = banner(.undoable(offer))
        #expect(batch.text == "Moved 2 tasks to trash.")
        #expect(batch.items == ["Milk", "Bank", "Draft"])
        #expect(batch.undo == offer.id)
        #expect(banner(.undoable(UndoOffer(id: UUID(), action: .done, names: ["Milk"]))).text == "Marked “Milk” done.")
    }

    /// The conflict banner opens the conflicts page of the Settings tab; other banners open nothing.
    @Test func aConflictOpensTheConflictsPage() {
        let conflict = banner(.conflictsFound(["A", "B"]))
        #expect(conflict.opens == BannerTarget(tab: .settings, routes: [.conflicts]))
        #expect(conflict.items == ["A", "B"])
        #expect(conflict.style == .warning)
        #expect(banner(.promoted(["A"])).opens == nil)
    }

    @Test func clashingFieldsAreListedInWords() {
        let clash = banner(.fieldsClashed(note: "Task", fields: [.due, .status]))
        #expect(clash.text == L10n.format("banner.conflictSameKey", "Task"))
        #expect(clash.items == [TaskFieldText.title(.due), TaskFieldText.title(.status)])
    }

    @Test func aFailureIsAProblemInTheAppsWords() {
        let failure = banner(.failure(.nameTaken("Task")))
        #expect(failure.style == .problem)
        #expect(failure.text == L10n.format("error.rename.taken", "Task"))
        #expect(banner(.failure(.system(domain: "NSCocoaErrorDomain", code: 257))).text
            == L10n.format("error.generic", "NSCocoaErrorDomain", 257))
    }

    @Test func shortSuccessesStayQuietWhileUndoAndWarningsAreShown() {
        let center = BannerCenter()
        let presenter = BannerPresenter(banners: center)
        presenter.send(.descriptionSaved("A"))
        presenter.send(.promoted(["A"]))
        #expect(center.current == nil)
        let offer = UndoOffer(id: UUID(), action: .done, names: ["A"])
        presenter.send(.undoable(offer))
        #expect(center.current?.undo == offer.id)
        presenter.send(.wholeVaultChosen)
        #expect(center.current?.style == .warning)
    }

    @Test func doneThingsAreSuccesses() {
        for event: AppEvent in [.created("A"), .renamed("A"), .archived("A"), .deleted("A"), .restored("A"),
                                .deletedForever("A"), .conflictResolved("A"), .promoted(["A"])] {
            #expect(banner(event).style == .success)
        }
    }
}
