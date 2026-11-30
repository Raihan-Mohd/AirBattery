//
//  AirBatteryModel.swift
//  AirBattery
//
//  Created by apple on 2024/2/6.
//
import SwiftUI
import Foundation

class IDeviceBattery {
    static let shared = IDeviceBattery()
    private let scanLock = NSLock()
    private var scanPending = false
    private var pencilScans = Set<String>()
    private let scanQueue = DispatchQueue(label: "AirBattery.mobile-device-scan", qos: .utility)
    
    //var scanTimer: Timer?
    @AppStorage("readPencil") var readPencil = false
    @AppStorage("readIDevice") var readIDevice = true
    @AppStorage("updateInterval") var updateInterval = 1
    
    func startScan() {
        //let interval = TimeInterval(5.0)
        //scanTimer = Timer.scheduledTimer(timeInterval: interval, target: self, selector: #selector(scanDevices), userInfo: nil, repeats: true)
        print("ℹ️ Start scanning iDevice devices...")
        scanDevices()
    }
    
    @objc func scanDevices() {
        scanLock.lock()
        guard !scanPending else {
            scanLock.unlock()
            return
        }
        scanPending = true
        scanLock.unlock()

        scanQueue.async { [self] in
            defer {
                scanLock.lock()
                scanPending = false
                scanLock.unlock()
            }
            if readIDevice { getIDeviceBattery() }
        }
    }
    
    func getPencil(d: Device, type: String = "") {
        guard d.deviceType == "iPad", readPencil, let resources = Bundle.main.resourceURL else { return }
        let id = d.deviceID.lowercased()
        scanLock.lock()
        let shouldScan = pencilScans.insert(id).inserted
        scanLock.unlock()
        guard shouldScan else { return }

        DispatchQueue.global(qos: .utility).async { [self] in
            defer {
                scanLock.lock()
                pencilScans.remove(id)
                scanLock.unlock()
            }
            let script = resources.appendingPathComponent("logReader.sh").path
            let syslog = resources.appendingPathComponent("libimobiledevice/bin/idevicesyslog").path
            guard let result = process(path: "/bin/bash", arguments: [script, syslog, type, d.deviceID], timeout: 11 * max(1, updateInterval)),
                  let json = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
                  let level = json["level"] as? Int, (0...100).contains(level),
                  let model = json["model"] as? String, let vendor = json["vendor"] as? String else { return }
            let isApple = vendor == "Apple"
            AirBatteryModel.updateDevice(Device(deviceID: "Pencil_" + d.deviceID,
                                                deviceType: isApple ? "ApplePencil" : "Pencil",
                                                deviceName: isApple ? "Apple Pencil".local : "Pencil".local,
                                                deviceModel: model, batteryLevel: level,
                                                isCharging: json["status"] as? Int ?? 0, parentName: d.deviceName,
                                                lastUpdate: Date().timeIntervalSince1970))
        }
    }
    
    func getIDeviceBattery() {
        guard let resources = Bundle.main.resourceURL else { return }
        let listTool = resources.appendingPathComponent("libimobiledevice/bin/idevice_id").path
        let refreshInterval = 60 * Double(max(1, updateInterval))
        for mode in ["-l", "-n"] {
            guard let result = process(path: listTool, arguments: [mode], timeout: 15) else { continue }
            let connection = mode == "-l" ? "" : mode
            for id in result.split(whereSeparator: \.isNewline).map(String.init) {
                let cached = AirBatteryModel.getByID(id)
                if cached.map({ Date().timeIntervalSince1970 - $0.lastUpdate >= refreshInterval }) ?? true {
                    writeBatteryInfo(id, connection)
                }
                if let device = AirBatteryModel.getByID(id) { getPencil(d: device, type: connection) }
            }
        }
    }
    
    func writeBatteryInfo(_ id: String, _ connectType: String) {
        guard !id.isEmpty, let resources = Bundle.main.resourceURL else { return }
        let tools = resources.appendingPathComponent("libimobiledevice/bin")
        func run(_ tool: String, _ arguments: [String]) -> String? {
            process(path: tools.appendingPathComponent(tool).path, arguments: arguments, timeout: 15)
        }
        let connection = (connectType.isEmpty ? [] : [connectType]) + ["-u", id]
        if connectType.isEmpty {
            _ = run("wificonnection", ["-u", id, "true"])
        }
        guard let info = run("ideviceinfo", connection),
              let name = Self.field("DeviceName", in: info),
              let model = Self.field("ProductType", in: info),
              let type = Self.field("DeviceClass", in: info),
              let battery = run("ideviceinfo", connection + ["-q", "com.apple.mobile.battery"]),
              let level = Self.level(in: battery) else { return }

        let now = Date().timeIntervalSince1970
        AirBatteryModel.updateDevice(Device(deviceID: id, deviceType: type, deviceName: name,
                                            deviceModel: model, batteryLevel: level,
                                            isCharging: Self.charging(in: battery), lastUpdate: now))

        guard let watch = run("comptest", [id]),
              let watchID = watch.split(whereSeparator: \.isNewline)
                  .first(where: { $0.contains("Checking watch") })?.split(whereSeparator: \.isWhitespace).last,
              let watchName = Self.field("DeviceName", in: watch),
              let watchModel = Self.field("ProductType", in: watch),
              let watchLevel = Self.level(in: watch) else { return }
        AirBatteryModel.updateDevice(Device(deviceID: String(watchID), deviceType: "Watch",
                                            deviceName: watchName, deviceModel: watchModel,
                                            batteryLevel: watchLevel, isCharging: Self.charging(in: watch),
                                            parentName: name, lastUpdate: now))
    }

    static func field(_ key: String, in report: String) -> String? {
        for line in report.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2, fields[0].trimmingCharacters(in: .whitespaces) == key else { continue }
            let value = fields[1].trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        return nil
    }

    static func level(in report: String) -> Int? {
        guard let value = field("BatteryCurrentCapacity", in: report),
              let level = Int(value), (0...100).contains(level) else { return nil }
        return level
    }

    private static func charging(in report: String) -> Int {
        switch field("BatteryIsCharging", in: report)?.lowercased() {
        case "true", "1": return 1
        default: return 0
        }
    }
}
