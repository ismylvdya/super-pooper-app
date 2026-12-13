import Foundation
import Testing
@testable import SuperPooperApp

/// The text of a note on its page: a text that could not be read is never written over, what was typed is written
/// once typing stops and when the page closes.
@MainActor
struct NoteBodyTests {
    private let name = "Сдать отчёт"

    private func make(delay: Delay = NoDelay()) throws -> (model: AppModel, repository: InMemoryTaskStore) {
        let model = try #require(PreviewModel.make(delay: delay)).model
        return (model, try #require(model.parts.services.tasks as? InMemoryTaskStore))
    }

    /// The reported data loss: a text not downloaded (or with broken YAML) showed as an empty field, and the first
    /// keystroke wrote that field over the real text.
    @Test func aTextThatCannotBeReadIsNeverWrittenOver() async throws {
        let (model, repository) = try make()
        await repository.setBodyReadable(false, of: name)
        await model.openBody(of: name)
        #expect(model.noteBody(name)?.state == .unavailable)

        model.editBody("x", of: name)
        #expect(model.noteBody(name)?.text == "")
        model.closeBody(of: name)
        await model.flushBody(of: name)
        #expect(await repository.bodyWrites.isEmpty)
    }

    /// Pull to refresh on the page reads a text that could not be read before.
    @Test func anUnreadableTextIsReadAgainAfterASync() async throws {
        let (model, repository) = try make()
        await repository.setBodyReadable(false, of: name)
        await model.openBody(of: name)
        await repository.setBodyReadable(true, of: name)
        await model.sync()
        #expect(model.noteBody(name) == .read("Заметка к задаче."))
    }

    @Test func reopeningAnActiveDescriptionDoesNotResetTheEditor() async throws {
        let (model, repository) = try make()
        await model.openBody(of: name)
        let opened = try #require(model.noteBody(name))
        await repository.setBodyReadable(false, of: name)

        await model.openBody(of: name)
        #expect(model.noteBody(name) == opened)

        model.closeBody(of: name)
        await model.openBody(of: name)
        #expect(model.noteBody(name)?.state == .unavailable)
    }

    @Test func typingIsWrittenOnceWhenItStops() async throws {
        let delay = GatedDelay()
        let (model, repository) = try make(delay: delay)
        await model.openBody(of: name)
        model.editBody("Н", of: name)
        model.editBody("Новый текст", of: name)
        await delay.gate.arrived(2)
        await delay.gate.open()
        await model.parts.texts.waitForTyping(in: name)
        #expect(await repository.bodyWrites == ["Новый текст"])
        #expect(model.noteBody(name)?.hasUnsavedChanges == false)
    }

    @Test func finishingWritesImmediatelyAndReportsSuccess() async throws {
        let events = RecordingEvents()
        let delay = GatedDelay()
        let model = try #require(PreviewModel.make(delay: delay, appEvents: events)).model
        let repository = try #require(model.parts.services.tasks as? InMemoryTaskStore)
        await model.openBody(of: name)
        model.editBody("Готовое описание", of: name)
        #expect(model.hasPendingBody(of: name))
        await model.finishBody(of: name)
        #expect(!model.hasPendingBody(of: name))
        await delay.gate.open()
        #expect(await repository.bodyWrites == ["Готовое описание"])
        #expect(events.sent.last == .descriptionSaved(name))
    }

    @Test func finishingAnAlreadyEmptyBodyChecksTheVaultWithoutWritingOverIt() async throws {
        let events = RecordingEvents()
        let model = try #require(PreviewModel.make(appEvents: events)).model
        let repository = try #require(model.parts.services.tasks as? InMemoryTaskStore)
        let task = try #require(model.task(named: name))
        _ = try await repository.setText("", of: task)
        await model.openBody(of: name)
        _ = try await repository.setText("Written in Obsidian", of: task)
        await model.finishBody(of: name)
        #expect(await repository.bodyWrites == ["", "Written in Obsidian"])
        #expect(events.sent.last == .descriptionSaved(name))
    }

    @Test func fullSyncFlushesBodyAndPendingTitle() async throws {
        let delay = GatedDelay()
        let (model, repository) = try make(delay: delay)
        let newName = "Отчёт сдан"
        await model.openBody(of: name)
        model.editBody("Описано", of: name)
        model.setTitleSave(UUID()) { await model.rename(name, to: newName) }
        await model.sync()
        await delay.gate.open()
        #expect(await repository.bodyWrites == ["Описано"])
        #expect(model.task(named: newName) != nil)
        #expect(!model.hasPendingBody(of: name))
    }

    /// Leaving the page before the pause is over writes the text at once; the page opened again reads it back.
    @Test func closingThePageWritesWhatWasTyped() async throws {
        let (model, repository) = try make(delay: GatedDelay())
        await model.openBody(of: name)
        model.editBody("Дописано", of: name)
        model.closeBody(of: name)
        #expect(model.noteBody(name) == nil)
        await model.openBody(of: name)
        #expect(model.noteBody(name) == .read("Дописано"))
        #expect(await repository.bodyWrites == ["Дописано"])
    }

    /// A rename right after typing does not lose the text: it is written under the old name first.
    @Test func aRenameWritesTheTypedTextFirst() async throws {
        let (model, repository) = try make(delay: GatedDelay())
        await model.openBody(of: name)
        model.editBody("Перед переименованием", of: name)
        #expect(await model.rename(name, to: "Отчёт сдан"))
        #expect(await repository.bodyWrites == ["Перед переименованием"])
    }
}
