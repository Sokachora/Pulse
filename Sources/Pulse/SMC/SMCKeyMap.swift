import Foundation

enum SMCKeyMap {
    // These are candidates, not promises. The provider probes them once, then
    // augments the list with every T* key it can enumerate from #KEY. Keys that
    // return an implausible value on this Mac are hidden.
    static let cpuTemperatureCandidates: [String] = [
        // Apple Silicon
        "Tp09", "Tp0T", "Tp0P", "Tp0D", "Tp01", "Tp05", "Tp0b", "Tp0f", "Tp0j",
        "Tp0H", "Tp0L", "Tp0R", "Tp0V", "Tp0X", "Tp0Z",
        // Intel
        "TC0P", "TC0D", "TC0E", "TC0F", "TC0H", "TC0J",
        "TC1C", "TC2C", "TC3C", "TC4C", "TC5C", "TC6C", "TC7C", "TC8C", "TC9C",
    ]

    // GPU keys stay out of the CPU maximum: a hot GPU must not be reported as
    // the CPU temperature that drives the fan curve.
    static let gpuTemperatureCandidates: [String] = [
        "Tg0D", "Tg0P", "Tg0T", "Tg0j", "TG0D", "TG0P"
    ]

    static let batteryTemperatureCandidates: [String] = [
        "TB0T", "TB1T", "TB2T"
    ]

    static let temperatureCandidates: [String] = {
        var seen = Set<String>()
        let all = cpuTemperatureCandidates + gpuTemperatureCandidates + batteryTemperatureCandidates
        return all.filter { seen.insert($0).inserted }
    }()

    private static let labels: [String: String] = [
        // Intel CPU
        "TC0P": "CPU 附近",
        "TC0D": "CPU 二极管",
        "TC0E": "CPU 封装 1",
        "TC0F": "CPU 封装 2",
        "TC0H": "CPU 封装 3",
        "TC1C": "CPU 核心 1",
        "TC2C": "CPU 核心 2",
        "TC3C": "CPU 核心 3",
        "TC4C": "CPU 核心 4",
        "TC5C": "CPU 核心 5",
        "TC6C": "CPU 核心 6",
        "TC7C": "CPU 核心 7",
        "TC8C": "CPU 核心 8",
        // Battery / chassis / storage
        "TB0T": "电池 1",
        "TB1T": "电池 2",
        "TB2T": "电池 3",
        "Ts0P": "掌托",
        "TA0P": "环境",
        "Th0P": "硬盘",
        "TH0P": "硬盘",
        // GPU
        "TG0P": "GPU",
        "TG0D": "GPU 核心",
        "Tg0P": "GPU",
        "Tg0D": "GPU 核心"
    ]

    static func label(for key: String) -> String {
        if let label = labels[key] { return label }
        if key.hasPrefix("TC") { return "CPU \(key)" }
        if key.hasPrefix("Tp") { return "性能核 \(key)" }
        if key.hasPrefix("Tg") || key.hasPrefix("TG") { return "GPU \(key)" }
        if key.hasPrefix("TB") { return "电池 \(key)" }
        if key.hasPrefix("Th") || key.hasPrefix("TH") { return "硬盘 \(key)" }
        return key
    }
}
