import Foundation
import IOKit.pwr_mgt

@main enum Probe {
    static func main() {
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription("ChargeInhibit" as CFString, "Panda charge capability check" as CFString, nil, nil, nil, 3, kIOPMAssertionTimeoutActionRelease as CFString, &id)
        print(String(format: "0x%08x", UInt32(bitPattern: result)), id)
        if result == kIOReturnSuccess {
            defer { IOPMAssertionRelease(id) }
            Thread.sleep(forTimeInterval: 1)
            var status: Unmanaged<CFDictionary>?
            if IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess {
                print((status?.takeRetainedValue() as? [String: NSNumber])?["ChargeInhibit"] as Any)
            }
        }
    }
}
