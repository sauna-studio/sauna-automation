import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import WorkspaceDirectory

private enum Lookup: String, Sendable {
    case user = "/admin/directory/v1/users/user-id"
    case membership = "/admin/directory/v1/groups/group-id/hasMember/user-id"
}

private typealias Reply = (lookup: Lookup, status: Int, body: String)

private actor DirectoryReplies {
    private var replies: ArraySlice<Reply>

    init(_ replies: [Reply]) { self.replies = replies[...] }

    var exhausted: Bool { replies.isEmpty }

    func next(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        guard let reply = replies.popFirst() else {
            Issue.record("Unexpected additional Directory request")
            throw WorkspaceDirectoryFailure.unverifiable
        }
        let url = try #require(request.url)
        #expect(url.path == reply.lookup.rawValue)
        let response = try #require(HTTPURLResponse(
            url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil
        ))
        return (Data(reply.body.utf8), response)
    }
}

struct DirectoryRecheckTests {
    private let snapshot = WorkspaceEmploymentSnapshot(
        saunaUserID: "sauna-id", directoryUserID: "user-id",
        customerID: "customer-id", groupID: "group-id", revision: 7
    )
    private let active: Reply = (
        .user, 200,
        #"{"id":"user-id","customerId":"customer-id","suspended":false,"archived":false,"isGuestUser":false}"#
    )
    private let notFound = #"{"error":{"code":404,"errors":[{"reason":"notFound"}]}}"#

    private func rechecker(_ replies: DirectoryReplies, store: RevocationFixture) -> WorkspaceEmploymentRechecker {
        let directory = GoogleWorkspaceDirectory(accessToken: { _ in "synthetic" }) { request in
            try await replies.next(request)
        }
        return WorkspaceEmploymentRechecker(directory: directory, revocations: store)
    }

    private func expectNoWrite(_ steps: [Reply], result expected: WorkspaceEmploymentRecheckResult) async {
        let replies = DirectoryReplies(steps)
        let store = RevocationFixture(current: snapshot)
        let result = await rechecker(replies, store: store).recheck(snapshot)
        #expect(result == expected)
        #expect(await replies.exhausted)
        #expect(await store.attempts == 0)
        #expect(await store.auditCount == 0)
    }

    @Test func insufficientPermissionsAndInconclusiveRepliesNeverRevoke() async {
        let forbidden = #"{"error":{"code":403,"errors":[{"reason":"insufficientPermissions"}]}}"#
        let cases: [[Reply]] = [
            [(.user, 403, forbidden)],
            [(.user, 404, "{}")],
            [active, (.membership, 403, forbidden)],
            [active, (.membership, 404, notFound)],
            [active, (.membership, 200, "{}")],
        ]
        for steps in cases {
            await expectNoWrite(steps, result: .verificationUnavailable)
        }
    }

    @Test(arguments: [429, 503])
    func repeatedGroupFailureStopsAfterThreeAttemptsWithoutRevoking(status: Int) async {
        let attempts = Array<Reply>(repeating: (.membership, status, "{}"), count: 3)
        await expectNoWrite([active] + attempts, result: .verificationUnavailable)
    }

    @Test func retriesEachLookupIndependentlyWithoutWritingOnRecovery() async {
        await expectNoWrite([
            (.user, 429, "{}"), active,
            (.membership, 403, #"{"error":{"code":403,"errors":[{"reason":"quotaExceeded"}]}}"#),
            (.membership, 503, "{}"), (.membership, 200, #"{"isMember":true}"#),
        ], result: .eligible)
    }

    @Test func confirmedAbsenceOrGroupDepartureRevokesAndAuditsOnlyOnce() async {
        let cases: [[Reply]] = [
            [(.user, 404, notFound)],
            [active, (.membership, 200, #"{"isMember":false}"#)],
        ]
        for steps in cases {
            let replies = DirectoryReplies(steps + steps)
            let store = RevocationFixture(current: snapshot)
            let checker = rechecker(replies, store: store)
            #expect(await checker.recheck(snapshot) == .revoked)
            #expect(await store.auditCount == 1)
            #expect(await checker.recheck(snapshot) == .snapshotNoLongerCurrent)
            #expect(await replies.exhausted)
            #expect(await store.attempts == 2)
            #expect(await store.auditCount == 1)
        }
    }
}
