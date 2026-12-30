import Foundation

/// Plex's community, a GraphQL endpoint that Plex does not document. The operations follow those of its web client.
final class PlexCommunityRepository {
    /// What Plex's web client asks for.
    private static let reviewPageSize = 24
    private static let commentPageSize = 25
    private static let timeout: TimeInterval = 20

    private let network: PlexCloudNetworkClient

    init(authToken: String, clientIdentifier: String, session: URLSession) {
        network = PlexCloudNetworkClient(
            authToken: authToken,
            clientIdentifier: clientIdentifier,
            customBaseURL: URL(string: "https://community.plex.tv")!,
            session: session,
        )
    }

    func getReviews(
        metadataID: String,
        after cursor: String?,
    ) async throws -> PlexCommunityConnection<PlexCommunityReviewNode> {
        struct Variables: Encodable {
            let metadataID: String
            let type = "RECENT"
            let first = PlexCommunityRepository.reviewPageSize
            let after: String?
        }

        let connection: PlexCommunityConnection<PlexCommunityReviewNode>? = try await run(
            "getReviews",
            document: """
            query getReviews($metadataID: ID!, $type: ReviewsListType!, $first: PaginationInt, $after: String) {
              metadataReviewsV2(metadata: {id: $metadataID}, type: $type, first: $first, after: $after) {
                nodes {
                  __typename
                  ... on ActivityReview {
                    ...activityFields
                    reviewRating: rating
                    hasSpoilers
                    message
                    status
                  }
                  ... on ActivityWatchReview {
                    ...activityFields
                    reviewRating: rating
                    hasSpoilers
                    message
                    status
                  }
                }
                pageInfo {
                  endCursor
                  hasNextPage
                }
              }
            }
            fragment activityFields on Activity {
              id
              date
              isMuted
              commentCount
              reaction
              reactionsCount
              reactionsTypes
              userV2 {
                id
                username
                displayName
                avatar
                isBlocked
                isMuted
                isHidden
              }
            }
            """,
            variables: Variables(metadataID: metadataID, after: cursor),
        )
        guard let connection else { throw PlexAPIError.invalidResponse }
        return connection
    }

    /// Oldest first, like Plex's web client shows them.
    func getComments(
        activityID: String,
        after cursor: String?,
    ) async throws -> PlexCommunityConnection<PlexCommunityComment> {
        try await comments(CommentsVariables(id: activityID, first: Self.commentPageSize, after: cursor))
    }

    func getLatestComments(activityID: String) async throws -> [PlexCommunityComment] {
        // What is missing here is sent again, so it has to be the whole answer.
        try await comments(
            CommentsVariables(id: activityID, last: Self.commentPageSize),
            usesPartialAnswer: false,
        ).nodes
    }

    private struct CommentsVariables: Encodable {
        let id: String
        var first: Int?
        var after: String?
        var last: Int?
    }

    private func comments(
        _ variables: CommentsVariables,
        usesPartialAnswer: Bool = true,
    ) async throws -> PlexCommunityConnection<PlexCommunityComment> {
        let connection: PlexCommunityConnection<PlexCommunityComment>? = try await run(
            "getActivityComments",
            document: """
            query getActivityComments($id: ID!, $first: PaginationInt, $after: String, $last: PaginationInt) {
              activityCommentsV2(id: $id, first: $first, after: $after, last: $last) {
                nodes {
                  \(Self.commentFields)
                }
                pageInfo {
                  endCursor
                  hasNextPage
                }
              }
            }
            """,
            variables: variables,
            usesPartialAnswer: usesPartialAnswer,
        )
        guard let connection else { throw PlexAPIError.invalidResponse }
        return connection
    }

    private static let commentFields =
        "id date message status user { id username displayName avatar isBlocked isMuted isHidden }"

    func createComment(activityID: String, message: String) async throws -> PlexCommunityComment {
        struct Input: Encodable {
            let activity: String
            let message: String
        }

        let comment: PlexCommunityComment? = try await run(
            "createComment",
            document: """
            mutation createComment($input: CreateCommentInput!) {
              createComment(input: $input) {
                \(Self.commentFields)
              }
            }
            """,
            variables: InputVariables(input: Input(activity: activityID, message: message)),
        )
        guard let comment else { throw PlexAPIError.invalidResponse }
        return comment
    }

    func removeComment(id: String, activityID: String) async throws {
        struct Input: Encodable {
            let activity: String
            let id: String
        }

        try await send("removeComment", input: Input(activity: activityID, id: id))
    }

    /// A nil type removes the reaction.
    func react(to activityID: String, type: String?) async throws -> PlexCommunityReactions {
        struct Input: Encodable {
            let activity: String
            let type: String?

            private enum CodingKeys: String, CodingKey {
                case activity, type
            }

            /// The synthesized one leaves a nil type out, which says nothing about the reaction.
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(activity, forKey: .activity)
                try container.encode(type, forKey: .type)
            }
        }

        let reactions: PlexCommunityReactions? = try await run(
            "reactToActivity",
            document: """
            mutation reactToActivity($input: ReactToActivityInput!) {
              reactToActivity(input: $input) {
                reaction
                reactionsCount
                reactionsTypes
              }
            }
            """,
            variables: InputVariables(input: Input(activity: activityID, type: type)),
            usesPartialAnswer: false,
        )
        guard let reactions else { throw PlexAPIError.invalidResponse }
        return reactions
    }

    func getReportReasons() async throws -> [PlexCommunityReportReason] {
        struct Variables: Encodable {}

        let reasons: [PlexCommunityReportReason]? = try await run(
            "reportReasons",
            document: """
            query reportReasons {
              reportReasons {
                id
                title
              }
            }
            """,
            variables: Variables(),
        )
        guard let reasons else { throw PlexAPIError.invalidResponse }
        return reasons
    }

    func report(activityID: String, reasonID: String) async throws {
        struct Input: Encodable {
            let activity: String
            let reason: String
        }

        try await send("createActivityReport", input: Input(activity: activityID, reason: reasonID))
    }

    func report(commentID: String, activityID: String, reasonID: String) async throws {
        struct Input: Encodable {
            let activity: String
            let comment: String
            let reason: String
        }

        try await send(
            "createCommentReport",
            input: Input(activity: activityID, comment: commentID, reason: reasonID),
        )
    }

    func block(userID: String) async throws {
        struct Input: Encodable {
            let user: String
        }

        try await send("blockUser", input: Input(user: userID))
    }

    private struct InputVariables<Input: Encodable>: Encodable {
        let input: Input
    }

    /// For the mutations without fields to return. Their input type is named after them.
    private func send(_ mutation: String, input: some Encodable) async throws {
        let inputType = mutation.prefix(1).uppercased() + mutation.dropFirst() + "Input"
        let answer: PlexCommunityAcknowledgement? = try await run(
            mutation,
            document: """
            mutation \(mutation)($input: \(inputType)!) {
              \(mutation)(input: $input)
            }
            """,
            variables: InputVariables(input: input),
            usesPartialAnswer: false,
        )
        guard answer?.isRefusal != true else { throw PlexAPIError.invalidResponse }
    }

    /// Nil when the server answered null without an error.
    /// - Parameter usesPartialAnswer: Whether an answer that comes with errors counts.
    private func run<Value: Decodable>(
        _ operationName: String,
        document: String,
        variables: some Encodable,
        usesPartialAnswer: Bool = true,
    ) async throws -> Value? {
        let (data, statusCode) = try await network.response(
            path: "/api",
            method: "POST",
            headers: ["Content-Type": "application/json"],
            body: JSONEncoder().encode(PlexGraphQLRequest(
                query: document,
                operationName: operationName,
                variables: variables,
            )),
            timeout: Self.timeout,
        )
        let isSuccess = 200 ..< 300 ~= statusCode
        let response: PlexGraphQLResponse<Value>
        do {
            response = try JSONDecoder().decode(PlexGraphQLResponse<Value>.self, from: data)
        } catch {
            throw isSuccess ? PlexAPIError.decodingFailed(error) : PlexAPIError.requestFailed(statusCode: statusCode)
        }
        if isSuccess {
            if !response.hasErrors {
                guard response.hasAnswer else { throw PlexAPIError.invalidResponse }
                return response.value
            }
            if usesPartialAnswer, let value = response.value {
                return value
            }
        }
        // What the server says about a token or a failure of its own means nothing to the user.
        guard statusCode < 500, statusCode != 401, let message = response.errorMessage else {
            throw PlexAPIError.requestFailed(statusCode: statusCode)
        }
        throw MediaReviewError.refused(message: message)
    }
}

private nonisolated struct PlexGraphQLRequest<Variables: Encodable>: Encodable {
    let query: String
    let operationName: String
    let variables: Variables
}
