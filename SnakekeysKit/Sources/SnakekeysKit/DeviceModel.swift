/// One supported keyboard: how to find it on the USB bus and how its keys are laid out. The wire protocol (table
/// commands, profile and lighting commands) is shared by the Razer analog-optical keyboards of this generation; a
/// model only adds what differs: its ids and its key layout.
public struct DeviceModel: Sendable, Equatable {
    public let name: String
    public let vendorID: String        // lowercase hex, as in sysfs
    public let productID: String
    public let layout: [LayoutKey]

    public var keyIndices: [Int] { layout.map(\.index) }
    public func key(index: Int) -> LayoutKey? { layout.first { $0.index == index } }

    public init(name: String, vendorID: String, productID: String, layout: [LayoutKey]) {
        self.name = name; self.vendorID = vendorID; self.productID = productID; self.layout = layout
    }

    /// Verified on hardware (docs/protocol.md).
    public static let huntsmanV3ProTKL = DeviceModel(
        name: "Razer Huntsman V3 Pro TKL", vendorID: "1532", productID: "02a7", layout: TKLLayout.keys)

    /// Add a model here once its ids, layout and tables have been checked on the real keyboard.
    public static let supported: [DeviceModel] = [huntsmanV3ProTKL]
}
