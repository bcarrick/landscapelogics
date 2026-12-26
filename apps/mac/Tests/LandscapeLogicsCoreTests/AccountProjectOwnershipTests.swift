import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct AccountProjectOwnershipTests {
    private let accountA = URL(fileURLWithPath: "/Users/test/Library/Application Support/Landscape Logics for Mac/Account/account-a/Projects/design.landscapelogics")

    @Test func recognizesOnlyAccountProjectPaths() {
        #expect(AccountProjectOwnership.accountUID(in: accountA) == "account-a")
        #expect(AccountProjectOwnership.accountUID(in: accountA.deletingLastPathComponent().appendingPathComponent("Account/other/design.landscapelogics")) == "account-a")
        #expect(AccountProjectOwnership.accountUID(in: URL(fileURLWithPath: "/Users/test/Documents/design.landscapelogics")) == nil)
        #expect(AccountProjectOwnership.accountUID(in: URL(fileURLWithPath: "/Users/test/Desktop/Account/account-a/Projects/design.landscapelogics")) == nil)
        #expect(AccountProjectOwnership.accountUID(in: URL(fileURLWithPath: "/Users/test/Library/Application Support/Landscape Logics for Mac/Account/../Projects/design.landscapelogics")) == nil)
    }

    @Test func onlyTheOwningAccountCanDisplayAnAccountProject() {
        #expect(AccountProjectOwnership.canDisplay(accountA, forAccountUID: "account-a"))
        #expect(!AccountProjectOwnership.canDisplay(accountA, forAccountUID: "account-b"))
        #expect(!AccountProjectOwnership.canDisplay(accountA, forAccountUID: nil))
        #expect(AccountProjectOwnership.canDisplay(URL(fileURLWithPath: "/Users/test/Documents/local.landscapelogics"), forAccountUID: nil))
    }

    @Test func aCancelledCloseKeepsTheCurrentIdentity() {
        let state = AccountIdentityTransition.state(
            forAccountUID: "account-a",
            openDocumentURLs: [accountA],
            closeCancelled: true
        )
        #expect(state == .cancelled)
        #expect(!state.canClearIdentity)
    }

    @Test func identityChangesOnlyAfterOwnedWindowsAreGone() {
        let local = URL(fileURLWithPath: "/Users/test/Desktop/local.landscapelogics")
        #expect(AccountIdentityTransition.state(forAccountUID: "account-a", openDocumentURLs: [local], closeCancelled: false) == .ready)
        #expect(AccountIdentityTransition.state(forAccountUID: "account-a", openDocumentURLs: [accountA], closeCancelled: false) == .blockedByOpenWindows(1))
        #expect(AccountIdentityTransition.state(forAccountUID: "account-a", openDocumentURLs: [accountA, local], closeCancelled: false).canClearIdentity == false)
    }
}
