/// Human-readable sizes, the same on every platform ("94 MB", "1.6 GB").
/// Uses decimal units (1 MB = 1,000,000 bytes), like the iOS Settings > Storage screen.
public enum SizeFormatter {
    public static func string(fromBytes bytes: Int64) -> String {
        let b = Double(max(bytes, 0))
        if b < 1_000 { return "\(Int(b)) bytes" }
        if b < 1_000_000 { return "\(Int((b / 1_000).rounded())) KB" }
        if b < 1_000_000_000 {
            let mb = b / 1_000_000
            return mb < 10 ? "\(oneDecimal(mb)) MB" : "\(Int(mb.rounded())) MB"
        }
        return "\(oneDecimal(b / 1_000_000_000)) GB"
    }

    private static func oneDecimal(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        let whole = tenths / 10
        let frac = tenths % 10
        return frac == 0 ? "\(whole)" : "\(whole).\(frac)"
    }
}
