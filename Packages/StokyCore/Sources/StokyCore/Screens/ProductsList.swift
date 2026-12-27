import StokyAPI

extension Stock {
    /// From a product's own figures, for the reads that do not say `isLowStock`.
    public static func state(total: Double, minStock: Double?) -> State {
        state(total: total, isLow: isLow(total: total, minStock: minStock))
    }
}
