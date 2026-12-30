import Foundation
@testable import Strimr
import Testing

@MainActor
struct PlexReviewInteractionTests {
    private let stub = HTTPStub()
    private let blockedUsers = PlexBlockedUsers()

    private func makeContext(hasProfileAccount: Bool = true) async -> PlexAPIContext {
        let context = PlexAPIContext(session: stub.session, secureStore: InMemorySecureStore())
        await context.waitForBootstrap()
        context.setAuthToken("server-account")
        if hasProfileAccount {
            context.watchlistAccount = .init(token: "profile", userID: "me")
        }
        return context
    }

    private nonisolated static func body(_ request: URLRequest) -> [String: Any] {
        request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private nonisolated static func operation(_ request: URLRequest) -> String {
        body(request)["operationName"] as? String ?? ""
    }

    private var sentOperations: [String] {
        stub.requests.map(Self.operation)
    }

    private func input(of request: URLRequest) -> [String: Any] {
        (Self.body(request)["variables"] as? [String: Any])?["input"] as? [String: Any] ?? [:]
    }

    private nonisolated static func comment(_ id: String, by user: String, _ message: String, day: Int = 1) -> String {
        """
        {"id": "\(id)", "date": "2026-12-0\(day)T10:00:00.000Z", "message": "\(message)", "status": "PUBLISHED",
         "user": {"id": "\(user)", "username": "\(user)"}}
        """
    }

    private nonisolated static func comments(_ nodes: [String]) -> HTTPStub.Response {
        .json("""
        {"data": {"activityCommentsV2": {"nodes": [\(nodes.joined(separator: ","))],
         "pageInfo": {"endCursor": "end", "hasNextPage": false}}}}
        """)
    }

    // MARK: - Accounts

    @Test func `only the profile's own reviews are its own`() async throws {
        stub.respond { _ in
            .json("""
            {"data": {"metadataReviewsV2": {"nodes": [
                {"__typename": "ActivityReview", "id": "1", "message": "Mine", "userV2": {"id": "me", "username": "me"}},
                {"__typename": "ActivityReview", "id": "2", "message": "Hers", "userV2": {"id": "anna", "username": "anna"}}
            ], "pageInfo": {"hasNextPage": false}}}}
            """)
        }
        let movie = MediaItem.make(
            id: "42",
            server: ServerIdentity(provider: .plex, id: "server"),
            guid: "plex://movie/abc123",
        )

        let own = try await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers).communityReviews(
            of: movie,
            after: nil,
        )
        #expect(own.items.map(\.isMine) == [true, false])

        let borrowed = try await PlexReviewService(context: makeContext(hasProfileAccount: false))
            .communityReviews(of: movie, after: nil)
        #expect(borrowed.items.map(\.isMine) == [false, false])
    }

    @Test func `every change is sent as the profile's own account`() async throws {
        stub.respond { request in
            switch Self.operation(request) {
            case "reactToActivity":
                .json(
                    #"{"data": {"reactToActivity": {"reaction": "LIKE", "reactionsCount": "1", "reactionsTypes": []}}}"#,
                )
            case "createComment":
                .json(#"{"data": {"createComment": \#(Self.comment("1", by: "me", "Hi"))}}"#)
            default:
                .json(#"{"data": {"\#(Self.operation(request))": true}}"#)
            }
        }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)

        _ = try await service.setReaction(.like, reviewID: "r")
        _ = try await service.addComment("Hi", reviewID: "r")
        try await service.deleteComment(id: "c", reviewID: "r")
        try await service.report(reviewID: "r", commentID: nil, reasonID: "spam")
        try await service.report(reviewID: "r", commentID: "c", reasonID: "spam")
        try await service.block(authorID: "someone")

        #expect(sentOperations == [
            "reactToActivity", "createComment", "removeComment", "createActivityReport", "createCommentReport",
            "blockUser",
        ])
        #expect(stub.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-Plex-Token") == "profile" })
        let inputs = stub.requests.map { input(of: $0) as? [String: String] }
        #expect(inputs == [
            ["activity": "r", "type": "LIKE"],
            ["activity": "r", "message": "Hi"],
            ["activity": "r", "id": "c"],
            ["activity": "r", "reason": "spam"],
            ["activity": "r", "comment": "c", "reason": "spam"],
            ["user": "someone"],
        ])
    }

    @Test func `without an account of its own the profile cannot change anything`() async {
        let service = await PlexReviewService(context: makeContext(hasProfileAccount: false))

        #expect(service.accountID == nil)
        await #expect(throws: PlexAPIError.self) { try await service.setReaction(.like, reviewID: "r") }
        await #expect(throws: PlexAPIError.self) { try await service.addComment("Hi", reviewID: "r") }
        await #expect(throws: PlexAPIError.self) { try await service.deleteComment(id: "c", reviewID: "r") }
        await #expect(throws: PlexAPIError.self) {
            try await service.report(reviewID: "r", commentID: nil, reasonID: "spam")
        }
        await #expect(throws: PlexAPIError.self) { try await service.block(authorID: "someone") }
        #expect(stub.requests.isEmpty)
    }

    @Test func `views learn when the account arrives`() async {
        let context = await makeContext(hasProfileAccount: false)
        let service = PlexReviewService(context: context, blockedUsers: blockedUsers)

        await confirmation { changed in
            withObservationTracking {
                _ = service.accountID
            } onChange: {
                changed()
            }
            context.watchlistAccount = .init(token: "profile", userID: "me")
        }

        #expect(service.accountID == "me")
    }

    // MARK: - Reactions

    @Test func `removing a reaction sends null`() async throws {
        stub.respond { _ in
            .json(#"{"data": {"reactToActivity": {"reaction": null, "reactionsCount": "", "reactionsTypes": []}}}"#)
        }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)

        let reactions = try await service.setReaction(nil, reviewID: "r")

        #expect(try input(of: #require(stub.requests.first))["type"] is NSNull)
        #expect(reactions == ReviewReactions())
    }

    @Test(arguments: ["12", "\"12\""])
    func `the count can be a number, and unknown reactions are left out`(count: String) async throws {
        stub.respond { _ in
            .json("""
            {"data": {"reactToActivity": {"reaction": "LOVE", "reactionsCount": \(count),
             "reactionsTypes": ["LOVE", "CONFETTI", "LIKE", "LOVE"]}}}
            """)
        }

        let reactions = try await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers).setReaction(
            .love,
            reviewID: "r",
        )

        #expect(reactions == ReviewReactions(mine: .love, countLabel: "12", kinds: [.love, .like]))
    }

    @Test func `a refused change fails`() async {
        stub.respond { _ in .json(#"{"data": {"blockUser": false}, "errors": [{"message": "No"}]}"#) }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)

        await #expect(throws: MediaReviewError.self) { try await service.block(authorID: "someone") }
    }

    @Test(arguments: [#"{"data": {"blockUser": false}}"#, #"{"data": {}}"#])
    func `an answer that confirms nothing is a failure`(answer: String) async {
        stub.respond { _ in .json(answer) }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)

        await #expect(throws: PlexAPIError.self) { try await service.block(authorID: "someone") }
        #expect(service.blockedAuthorIDs.isEmpty)
    }

    @Test func `a reaction answered with an error is a failure`() async {
        stub.respond { _ in
            .json(#"{"data": {"reactToActivity": {"reaction": null}}, "errors": [{"message": "Too fast"}]}"#)
        }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)

        await #expect(throws: MediaReviewError.self) { try await service.setReaction(.love, reviewID: "r") }
    }

    @Test func `who is blocked counts for the account that blocked them`() async throws {
        stub.respond { _ in .json(#"{"data": {"blockUser": null}}"#) }
        let context = await makeContext()
        let service = PlexReviewService(context: context, blockedUsers: blockedUsers)

        try await service.block(authorID: "someone")
        #expect(service.blockedAuthorIDs == ["someone"])
        // Another server of the same account.
        let other = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)
        #expect(other.blockedAuthorIDs == ["someone"])

        context.watchlistAccount = .init(token: "other", userID: "other")
        #expect(service.blockedAuthorIDs.isEmpty)
    }

    // MARK: - Comments

    @Test(arguments: ["null", #"{"pageInfo": {"hasNextPage": false}}"#])
    func `comments that did not come are not an empty discussion`(answer: String) async {
        stub.respond { _ in .json(#"{"data": {"activityCommentsV2": \#(answer)}}"#) }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)

        await #expect(throws: PlexAPIError.self) { try await service.comments(reviewID: "r", after: nil) }
    }

    @Test func `comments come oldest first, and only the profile's are its own`() async throws {
        stub.respond { _ in
            Self.comments([
                Self.comment("2", by: "me", "Second", day: 2),
                Self.comment("1", by: "anna", "First", day: 1),
                #"{"id": "3", "message": "No", "user": {"id": "ben", "username": "ben", "isBlocked": true}}"#,
                #"{"message": "No ID"}"#,
            ])
        }

        let page = try await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers).comments(
            reviewID: "r",
            after: nil,
        )

        #expect(page.items.map(\.id) == ["1", "2"])
        #expect(page.items.map(\.isMine) == [false, true])
        #expect(page.nextCursor == nil)
    }

    @Test func `a comment whose answer got lost is not sent again`() async throws {
        stub.respond { request in
            guard Self.operation(request) == "createComment" else {
                return Self.comments([Self.comment("old", by: "me", "Hi")])
            }
            throw URLError(.timedOut)
        }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)
        _ = try await service.comments(reviewID: "r", after: nil)
        await #expect(throws: URLError.self) { try await service.addComment("Hi", reviewID: "r") }

        stub.respond { _ in
            Self.comments([
                Self.comment("old", by: "me", "Hi"),
                Self.comment("other", by: "anna", "Hi"),
                Self.comment("new", by: "me", "Hi"),
            ])
        }
        let comment = try await service.addComment("Hi", reviewID: "r")

        #expect(comment.id == "new")
        #expect(comment.isMine)
        #expect(sentOperations.count(where: { $0 == "createComment" }) == 1)
    }

    @Test func `a comment that never arrived is sent again`() async throws {
        stub.respond { _ in throw URLError(.timedOut) }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)
        await #expect(throws: URLError.self) { try await service.addComment("Hi", reviewID: "r") }

        stub.respond { request in
            Self.operation(request) == "createComment"
                ? .json(#"{"data": {"createComment": \#(Self.comment("new", by: "me", "Hi"))}}"#)
                : Self.comments([Self.comment("other", by: "anna", "Hi")])
        }
        let comment = try await service.addComment("Hi", reviewID: "r")

        #expect(comment.id == "new")
        #expect(sentOperations == ["createComment", "getActivityComments", "createComment"])
    }

    @Test func `another comment in between does not forget the one that may have arrived`() async throws {
        stub.respond { _ in throw URLError(.timedOut) }
        let service = await PlexReviewService(context: makeContext(), blockedUsers: blockedUsers)
        await #expect(throws: URLError.self) { try await service.addComment("Hi", reviewID: "r") }
        await #expect(throws: URLError.self) { try await service.addComment("Other", reviewID: "r") }

        stub.respond { _ in Self.comments([Self.comment("new", by: "me", "Hi")]) }

        #expect(try await service.addComment("Hi", reviewID: "r").id == "new")
    }

    @Test func `a comment is not sent again after the profile changed its account`() async throws {
        stub.respond { _ in throw URLError(.timedOut) }
        let context = await makeContext()
        let service = PlexReviewService(context: context, blockedUsers: blockedUsers)
        await #expect(throws: URLError.self) { try await service.addComment("Hi", reviewID: "r") }

        // Holds the answer back until the account has changed.
        let answer = DispatchSemaphore(value: 0)
        stub.respond { _ in
            _ = answer.wait(timeout: .now() + 10)
            return Self.comments([])
        }
        let retry = Task { try await service.addComment("Hi", reviewID: "r") }
        while !sentOperations.contains("getActivityComments") {
            await Task.yield()
        }
        context.watchlistAccount = .init(token: "other", userID: "other")
        answer.signal()

        await #expect(throws: PlexAPIError.self) { try await retry.value }
        #expect(sentOperations == ["createComment", "getActivityComments"])
    }
}
