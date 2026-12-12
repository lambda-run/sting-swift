import Foundation

/// Stable display formatting shared by slots and inspectors. Byte units use SI.
public enum MetricFormatting {
    public static func count(_ value: Int) -> String {
        let magnitude = String(value.magnitude)
        let reversed = Array(magnitude.reversed())
        let groups = stride(from: 0, to: reversed.count, by: 3).map { start in
            String(reversed[start..<min(start + 3, reversed.count)].reversed())
        }.reversed().joined(separator: ",")
        return (value < 0 ? "-" : "") + groups
    }
    public static func decimal(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let parts = String(format: "%.1f", value).split(
            separator: ".", omittingEmptySubsequences: false)
        guard let whole = parts.first, let number = Int(whole) else { return "—" }
        let sign = number == 0 && whole.hasPrefix("-") ? "-" : ""
        return sign + count(number) + (parts.count > 1 ? "." + parts[1] : "")
    }
    public static func bytes(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var scaled = value, index = 0
        while scaled >= 1000, index < units.count - 1 {
            scaled /= 1000
            index += 1
        }
        return (index == 0 ? count(Int(scaled)) : decimal(scaled)) + " " + units[index]
    }
    public static func rate(_ value: Double) -> String { bytes(value) + "/s" }
}
