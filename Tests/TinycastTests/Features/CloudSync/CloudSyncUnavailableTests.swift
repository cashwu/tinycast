import Foundation
import Testing

@testable import Tinycast

/// This fork is signed without the iCloud entitlement, so sync can never run.
@MainActor
@Suite("Cloud Sync without the entitlement")
struct CloudSyncUnavailableTests {
    @Test func aBuildWithoutTheEntitlementTurnsTheSwitchOffForGood() throws {
        let preferences = try ScratchDefaults("cloud-sync-unavailable")
        let settings = AppSettings(defaults: preferences.defaults, domain: preferences.name)
        settings.iCloudSyncEnabled = true

        #expect(!CloudSyncAvailability.keepsSyncOn(in: settings, isEntitled: false))

        #expect(!settings.iCloudSyncEnabled)
        let relaunched = AppSettings(defaults: preferences.defaults, domain: preferences.name)
        #expect(!relaunched.iCloudSyncEnabled)
    }

    @Test func anEntitledBuildKeepsTheSwitchOn() throws {
        let preferences = try ScratchDefaults("cloud-sync-unavailable")
        let settings = AppSettings(defaults: preferences.defaults, domain: preferences.name)
        settings.iCloudSyncEnabled = true

        #expect(CloudSyncAvailability.keepsSyncOn(in: settings, isEntitled: true))

        #expect(settings.iCloudSyncEnabled)
    }

    @Test func theSidebarHidesThePane() {
        #expect(!SettingsSection.allCases.flatMap(\.tabs).contains(.iCloudSync))
        #expect(!SettingsTab.allCases.contains(.iCloudSync))
    }

    @Test func aLinkToThePaneOpensNothing() {
        #expect(SettingsTab(slug: "icloud-sync") == nil)
    }

    @Test(arguments: ["iCloud Sync", "Sync with iCloud", "Synced Macs", "Delete iCloud Data", "cloudkit"])
    func searchNeverOffersThePane(_ query: String) {
        #expect(!SettingsSearchCatalog.results(for: query).contains { $0.tab == .iCloudSync })
    }
}
