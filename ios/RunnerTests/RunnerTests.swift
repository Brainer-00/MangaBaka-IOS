import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  func testAniListAuthorizationUsesRegisteredCallback() throws {
    let state = "test-state=&-nonce"
    let url = AppDelegate.aniListAuthorizationURL(state: state)
    let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
    XCTAssertEqual(components.scheme, "https")
    XCTAssertEqual(components.host, "anilist.co")
    XCTAssertEqual(components.path, "/api/v2/oauth/authorize")
    XCTAssertEqual(components.queryItems, [
      URLQueryItem(name: "client_id", value: "59718"),
      URLQueryItem(name: "response_type", value: "token"),
      URLQueryItem(name: "state", value: state),
    ])
  }
}
