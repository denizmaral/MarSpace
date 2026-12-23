@testable import AppBundle
import Common
import Testing

struct WindowControlPermissionTest {
    /// Since macOS 27.3 the plain question is answered with yes when the user allowed a single app
    @Test func testItAsksForAllApps() {
        let options = WindowControlPermission.options(prompt: false, allApps: (key: "target", value: "all"))
        assertEquals(options["target"] as? String, "all")
        assertEquals(options.count, 2)
    }

    @Test func testAnOlderMacOsIsAskedTheOldQuestion() {
        assertEquals(WindowControlPermission.options(prompt: true, allApps: nil).values.map { $0 as? Bool }, [true])
    }

    /// macOS 27.3 doesn't say where the permission is, and offers single apps first
    @Test func testTheUserIsToldWhereThePermissionIs() throws {
        let instructions = try #require(WindowControlPermission.List.protectionOverride.instructions)
        #expect(instructions.contains("System & App Protection Override"))
        #expect(instructions.contains("Bypass System Protections"))
        #expect(WindowControlPermission.List.accessibility.instructions == nil)
    }
}
