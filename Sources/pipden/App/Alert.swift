import AppKit

extension NSAlert {
    /// Shows the dialog and calls back with the button. The run loop starts it, not the caller: a modal loop started inside a main-queue block (a Task, an async call)
    /// keeps every later block of that queue waiting, and with them the engine, the control socket and SIGTERM.
    @MainActor func ask(_ done: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        window.preventsApplicationTerminationWhenModal = false   // an open dialog must not stop a restart of the Mac
        RunLoop.main.perform { MainActor.assumeIsolated { done(self.runModal()) } }
    }
}
