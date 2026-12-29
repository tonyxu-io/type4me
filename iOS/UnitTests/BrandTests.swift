import XCTest

/// Darwin notifications are system-wide: with fixed names, TypeX and Type4Me
/// on one iPhone would wake each other's keyboard.
final class BrandTests: XCTestCase {
    func testDarwinNamesBelongToThisCopyOfTheApp() {
        let names = [DarwinName.command, DarwinName.state, DarwinName.audio, DarwinName.inbox, DarwinName.keyboardAppeared]
        XCTAssertEqual(Set(names).count, names.count)
        for name in names {
            XCTAssertTrue(name.hasPrefix(SharedContainer.appGroupID + "."), name)
        }
    }

    /// The file name carries the brand; the format inside must not, or files
    /// exported before the rename could no longer be imported.
    func testRenamedPreferenceFilesKeepTheirFormat() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(
            PreferenceFile.name(at: Date(timeIntervalSince1970: 0), timeZone: utc),
            "TypeX-Preferences-1970-01-01.json"
        )
        XCTAssertEqual(PreferenceFile.format, "type4me.preferences")
    }
}
