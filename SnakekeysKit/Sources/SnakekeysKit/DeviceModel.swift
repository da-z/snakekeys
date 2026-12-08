/// One supported keyboard: how to find it on the USB bus and how its keys are laid out. The wire protocol (table
/// commands, profile and lighting commands) is shared by the Razer analog-optical keyboards of this generation; a
/// model only adds what differs: its ids, its key layout and where each key's light is.
public struct DeviceModel: Sendable, Equatable {
    public let name: String
    public let vendorID: String        // lowercase hex, as in sysfs
    public let productID: String
    public let layout: [LayoutKey]
    private let leds: [Int: LED]

    public var keyIndices: [Int] { layout.map(\.index) }
    public func key(index: Int) -> LayoutKey? { layout.first { $0.index == index } }

    /// The light of a key, if the model's grid is known.
    public func led(key index: Int) -> LED? { leds[index] }

    public init(name: String, vendorID: String, productID: String, layout: [LayoutKey], leds: [Int: LED] = [:]) {
        self.name = name; self.vendorID = vendorID; self.productID = productID; self.layout = layout; self.leds = leds
    }

    /// Verified on hardware (docs/protocol.md).
    public static let huntsmanV3ProTKL = DeviceModel(
        name: "Razer Huntsman V3 Pro TKL", vendorID: "1532", productID: "02a7", layout: TKLLayout.keys, leds: TKLLayout.leds)

    /// Add a model here once its ids, layout and tables have been checked on the real keyboard.
    public static let supported: [DeviceModel] = [huntsmanV3ProTKL]
}
