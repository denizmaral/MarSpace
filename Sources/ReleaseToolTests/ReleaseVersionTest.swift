import AppUpdate
import Testing

struct ReleaseVersionTest {
    @Test func theNumbersAreComparedAsNumbers() throws {
        #expect(try #require(ReleaseVersion("0.0.10")) > #require(ReleaseVersion("0.0.9")))
        #expect(try #require(ReleaseVersion("1.0.0")) > #require(ReleaseVersion("0.9.9")))
        #expect(ReleaseVersion("0.0.7") == ReleaseVersion("0.0.7"))
        #expect(ReleaseVersion("0.0.7")?.description == "0.0.7")
    }

    @Test(arguments: ["0.0.0-SNAPSHOT", "v1.0.0", "1", "1.0", "1.0.0.0", "1..0", "1.+2.0", ""])
    func whatIsNoVersionOfARelease(_ string: String) {
        #expect(ReleaseVersion(string) == nil)
    }
}
