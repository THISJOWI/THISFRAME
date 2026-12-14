import XCTest
@testable import ThisJellyFixCore

final class CreditPersonTests: XCTestCase {
    private let server = URL(string: "https://jelly.example.com")!

    private func person(_ json: String) throws -> JellyfinPerson {
        try JSONDecoder().decode(JellyfinPerson.self, from: Data(json.utf8))
    }

    func testDecodesJellyfinPerson() throws {
        let person = try person(
            #"{"Id":"p1","Name":"Aoi Yuki","Role":"Madoka","Type":"Actor","PrimaryImageTag":"abc"}"#
        )
        XCTAssertEqual(person.id, "p1")
        XCTAssertEqual(person.name, "Aoi Yuki")
        XCTAssertEqual(person.role, "Madoka")
        XCTAssertEqual(person.type, "Actor")
    }

    func testCreditResolvesAvatarAgainstServer() throws {
        let person = try person(
            #"{"Id":"p1","Name":"Aoi Yuki","Role":"Madoka","Type":"Actor","PrimaryImageTag":"abc"}"#
        )
        let credit = person.credit(serverURL: server)
        XCTAssertEqual(credit.name, "Aoi Yuki")
        XCTAssertEqual(credit.role, "Madoka")
        XCTAssertEqual(credit.kind, "Actor")
        XCTAssertEqual(credit.imageURL?.path, "/Items/p1/Images/Primary")
        XCTAssertTrue(credit.imageURL?.query?.contains("fillWidth=160") ?? false)
    }

    func testCreditWithoutImageHasNoURL() throws {
        let person = try person(#"{"Id":"p2","Name":"Gen Urobuchi","Type":"Writer"}"#)
        let credit = person.credit(serverURL: server)
        XCTAssertEqual(credit.kind, "Writer")
        XCTAssertNil(credit.role)
        XCTAssertNil(credit.imageURL)
    }
}
