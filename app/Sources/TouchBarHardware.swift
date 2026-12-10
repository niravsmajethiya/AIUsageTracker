// Does this Mac have a Touch Bar? Only MacBook Pros from 2016 to 2022 do. On every other Mac
// (MacBook Air, iMac, Mac mini, newer MacBook Pros) the app runs without touching the Touch Bar
// settings, and only the menu bar limits and the widget data are produced.
//
// Detection, from the IORegistry (no private API):
//  - TouchBarUserDevice: the Touch Bar's HID device (Apple silicon and Intel T2 MacBook Pros);
//  - dispdfr: the Touch Bar display on Apple silicon;
//  - "Touch Bar Display" / "Touch Bar Backlight": the Touch Bar on Intel T1/T2 Macs.
// Override with settings.json {"touchBar": "on" | "off" | "auto"} or AIUSAGE_TOUCHBAR=on|off.

import Foundation
import IOKit

enum TouchBarHardware {
    static let present: Bool = {
        switch override() {
        case "on": return true
        case "off": return false
        default: return detected()
        }
    }()

    static func detected() -> Bool {
        let products = ["TouchBarUserDevice", "Touch Bar Display", "Touch Bar Backlight"]
        let byProduct: [NSDictionary] = products.flatMap { p in
            ["Product", "USB Product Name", "kUSBString"].map { key in [kIOPropertyMatchKey: [key: p]] as NSDictionary }
        }
        let byName: [NSDictionary] = [[kIONameMatchKey: "dispdfr"]]
        return (byProduct + byName).contains(where: matches)
    }

    private static func matches(_ m: NSDictionary) -> Bool {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, m)  // consumes one reference of m (bridged, fine)
        guard s != 0 else { return false }
        IOObjectRelease(s)
        return true
    }

    private static func override() -> String {
        if let e = ProcessInfo.processInfo.environment["AIUSAGE_TOUCHBAR"]?.lowercased(), !e.isEmpty { return e }
        let url = Paths.support.appendingPathComponent("settings.json")
        guard let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return "auto" }
        return (o["touchBar"] as? String)?.lowercased() ?? "auto"
    }
}
