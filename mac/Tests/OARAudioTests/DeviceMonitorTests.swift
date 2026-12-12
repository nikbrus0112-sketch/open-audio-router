import Testing
@testable import OARAudio

@Test func devicesListed() {
    let devs = DeviceMonitor(listen: false).devices
    #expect(!devs.isEmpty)
    #expect(devs.filter(\.isDefault).count == 1)
    #expect(Set(devs.map(\.uid)).count == devs.count)
    #expect(devs.allSatisfy { !$0.name.isEmpty })
}
