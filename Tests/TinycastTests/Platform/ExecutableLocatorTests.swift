import Foundation
import Testing

@testable import Tinycast

extension PlatformSuite {
    /// Case numbers refer to the plan `2026-12-24-fish-executable-lookup.md`.
    @Suite("Executable Locator")
    struct ExecutableLocatorTests {
        @Test(
            arguments: [
                // E1: cursor-shape sequences, the first with no newline of its own.
                "\u{1b}[6 qtinycast-locator:/bin/ls\n\u{1b}[2 q",
                // E2: startup and logout text on lines of their own.
                "Welcome\ntinycast-locator:/bin/ls\nGoodbye\n",
                // R1: the last marked line wins.
                "tinycast-locator:/bin/cat\ntinycast-locator:/bin/ls\n"
            ])
        func theMarkedPathIsFoundAroundOtherOutput(_ output: String) async throws {
            #expect(try await Self.lookup(printing: output) == "/bin/ls")
        }

        @Test(
            arguments: [
                // E3: no marker, though a line on its own looks like a path.
                "\u{1b}[6 qWelcome\n/bin/ls\n\u{1b}[2 q",
                // E4: nothing after the marker.
                "\u{1b}[6 qtinycast-locator:\n\u{1b}[2 q",
                // R2: an alias or a builtin is not an absolute path.
                "tinycast-locator:ls\n"
            ])
        func outputWithoutAMarkedAbsolutePathFindsNothing(_ output: String) async throws {
            #expect(try await Self.lookup(printing: output) == nil)
        }

        /// Stands in for the reader's fish, whose own configuration must not decide the result.
        private static func lookup(printing output: String) async throws -> String? {
            let scratch = try ScratchDirectory("locator")
            defer { withExtendedLifetime(scratch) {} }
            let answer = scratch.url.appending(path: "output")
            let shell = scratch.url.appending(path: "fish")
            try Data(output.utf8).write(to: answer)
            try Data("#!/bin/sh\nexec /bin/cat '\(answer.path)'\n".utf8).write(to: shell)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
            return await ExecutableLocator.shellLookup("ls", shell: shell)
        }
    }
}
