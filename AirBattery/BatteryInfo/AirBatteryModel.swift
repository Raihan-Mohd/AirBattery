//
//  AirBatteryModel.swift
//  AirBattery
//
//  Created by apple on 2024/2/9.
//

import Foundation

struct btdDevice: Codable, Equatable {
    let time: Date
    let vid: String
    let pid: String
    let type: String
    let mac: String
    let name: String
    let level: Int
}

struct Device: Hashable, Codable {
    var hasBattery: Bool = true
    var deviceID: String
    var deviceType: String
    var deviceName: String
    var deviceModel: String?
    var batteryLevel: Int
    var isCharging: Int
    var isCharged: Bool = false
    var isPaused: Bool = false
    var acPowered: Bool = false
    var isHidden: Bool = false
    var lowPower: Bool = false
    var parentName: String = ""
    var lastUpdate: Double
    var realUpdate: Double = 0.0
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(hasBattery)
        hasher.combine(deviceID)
        hasher.combine(deviceType)
        hasher.combine(deviceName)
        hasher.combine(deviceModel)
        hasher.combine(batteryLevel)
        hasher.combine(isCharging)
        hasher.combine(isCharged)
        hasher.combine(isPaused)
        hasher.combine(acPowered)
        hasher.combine(isHidden)
        hasher.combine(lowPower)
        hasher.combine(lastUpdate)
        hasher.combine(realUpdate)
        hasher.combine(parentName)
    }
}

class AirBatteryModel {
    private static let devicesLock = NSLock()
    private static let snapshotWriteLock = NSLock()
    private static var devices: [Device] = []
    static let machineType = ud.string(forKey: "machineType") ?? "Mac"
    static let key = "com.lihaoyun6.AirBattery.widget"

    static func updateDevice(_ device: Device) {
        devicesLock.lock()
        defer { devicesLock.unlock() }

        let index = devices.firstIndex {
            if device.deviceType.hasPrefix("ap_") {
                return $0.deviceType == device.deviceType && $0.deviceName == device.deviceName
            }
            if !$0.deviceID.isEmpty, !device.deviceID.isEmpty {
                return normalizedID($0.deviceID) == normalizedID(device.deviceID)
                    && !$0.deviceType.hasPrefix("ap_")
            }
            return $0.deviceName == device.deviceName && $0.deviceType == device.deviceType
                && $0.parentName == device.parentName
        }
        if let index {
            guard device.lastUpdate >= devices[index].lastUpdate || device.lastUpdate == 0 else { return }
            devices[index] = device
        } else {
            devices.append(device)
        }
    }

    private static func normalizedID(_ id: String) -> String {
        let parts = id.split(whereSeparator: { $0 == ":" || $0 == "-" })
        if parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) {
            return parts.joined().lowercased()
        }
        return id.lowercased()
    }

    static func hideDevice(_ name: String) {
        setHidden(true, for: name)
    }

    static func unhideDevice(_ name: String) {
        setHidden(false, for: name)
    }

    private static func setHidden(_ hidden: Bool, for name: String) {
        devicesLock.lock()
        defer { devicesLock.unlock() }
        for index in devices.indices where devices[index].deviceName == name {
            devices[index].isHidden = hidden
        }
    }

    private static func snapshot() -> [Device] {
        devicesLock.lock()
        defer { devicesLock.unlock() }
        return devices
    }

    static func getBlackList() -> [Device] {
        let blackList = ud.stringArray(forKey: "blackList") ?? []
        let devices = getAll(noFilter: true)
        return devices.filter({ blackList.contains($0.deviceName) })
    }
    
    static func getAll(reverse: Bool = false, noFilter: Bool = false) -> [Device] {
        let thisMac = ud.string(forKey: "deviceName")
        let disappearTime = ud.object(forKey: "disappearTime") as? Int ?? 20
        let blackList = ud.stringArray(forKey: "blackList") ?? []
        let now = Double(Date().timeIntervalSince1970)
        let currentDevices = snapshot()
        var list = (reverse ? Array(currentDevices.reversed()) : currentDevices).filter { (now - $0.lastUpdate < Double(disappearTime * 60)) }
        if !noFilter { list = list.filter { !blackList.contains($0.deviceName) && !$0.isHidden } }
        var newList: [Device] = list.filter({ $0.parentName == thisMac })
        var groupedParents = Set<String>()
        if let thisMac { groupedParents.insert(thisMac) }
        for d in list {
            if d.parentName == "" && d.parentName != thisMac {
                newList.append(d)
                if groupedParents.insert(d.deviceName).inserted {
                    newList.append(contentsOf: list.filter { $0.parentName == d.deviceName })
                }
            }
        }
        for dd in list.filter({ !newList.contains($0) }) { newList.append(dd) }
        return newList.filter({ !checkIfBlocked(name: $0.deviceName) })
    }
    
    static func getByName(_ name: String) -> Device? {
        for d in getAll(noFilter: true) { if d.deviceName == name { return d } }
        return nil
    }
    
    static func getByID(_ id: String) -> Device? {
        for d in getAll(noFilter: true) { if normalizedID(d.deviceID) == normalizedID(id) { return d } }
        return nil
    }
    
    static func singleDeviceName() -> String {
        var url: URL
        let bundleIdentifier = Bundle.main.bundleIdentifier
        if bundleIdentifier == key {
            url = fd.urls(for: .documentDirectory, in: .userDomainMask).first!.appendingPathComponent("singleDeviceName")
            let devicename = try? String(contentsOf: url, encoding: .utf8)
            return devicename ?? ""
        } else {
            url = fd.urls(for: .libraryDirectory, in: .userDomainMask).first!.appendingPathComponent("Containers/\(key)/Data/Documents/singleDeviceName")
            try? ud.string(forKey: "deviceOnWidget")?.write(to: url, atomically: true, encoding: .utf8)
        }
        return ""
    }
    
    static func getJsonURL() -> URL {
        var url: URL
        let bundleIdentifier = Bundle.main.bundleIdentifier
        if bundleIdentifier == key {
            url = fd.urls(for: .documentDirectory, in: .userDomainMask).first!.appendingPathComponent("data.json")
        } else {
            url = fd.urls(for: .libraryDirectory, in: .userDomainMask).first!.appendingPathComponent("Containers/\(key)/Data/Documents/data.json")
        }
        return url
    }
    
    static func writeData() {
        snapshotWriteLock.lock()
        defer { snapshotWriteLock.unlock() }
        let revList = ud.object(forKey: "revListOnWidget") as? Bool ?? false
        
        var devices = getAll(reverse: revList)
        let ibStatus = InternalBattery.status
        if ibStatus.hasBattery { devices.insert(ib2ab(ibStatus), at: 0) }
        do {
            let jsonData = try JSONEncoder().encode(devices)
            let url = getJsonURL()
            try fd.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jsonData.write(to: url, options: .atomic)
        } catch {
            print("Write JSON error：\(error)")
        }
    }
    
    static func readData(url: URL = getJsonURL()) -> [Device]{
        do {
            let jsonData = try Data(contentsOf: url)
            let list = try JSONDecoder().decode([Device].self, from: jsonData)
            return list
        } catch {
            print("Read JSON error：\(error)")
        }
        return []
    }
    
    static func ncGetAll(url: URL, fromWidget: Bool = false) -> [Device] {
        let disappearTime = ud.object(forKey: "disappearTime") as? Int ?? 20
        let devices = readData(url: url)
        let now = Double(Date().timeIntervalSince1970)
        var localDevices = getAll().map({ $0.deviceName })
        if fromWidget { localDevices = readData().map({ $0.deviceName }) }
        var list = devices.filter{(now - $0.lastUpdate < Double(disappearTime * 60))}.filter({!localDevices.contains($0.deviceName)})
        if let first = devices.first { if !list.contains(first) && list.count != 0 { list.insert(first, at: 0) }}
        if let first = list.first { if list.count == 1 && !first.hasBattery { return [] }}
        return list
    }
    
    static func checkIfBlocked(name: String) -> Bool {
        let whitelistMode = ud.bool(forKey: "whitelistMode")
        let blockedItems = (ud.object(forKey: "blockedDevices") as? [String]) ?? [String]()
        if (blockedItems.contains(name) && !whitelistMode) || (!blockedItems.contains(name) && whitelistMode) {
            return true
        }
        return false
    }
}
