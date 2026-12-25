/// Fastest USB rate of iPhones with USB-C, from Apple's technical specifications.
public enum PhoneModels {
    /// Bits per second, by model identifier. Models not listed are unknown.
    public static let usbLimits: [String: Double] = [
        "iPhone15,4": 480e6, // 15
        "iPhone15,5": 480e6, // 15 Plus
        "iPhone16,1": 10e9, // 15 Pro
        "iPhone16,2": 10e9, // 15 Pro Max
        "iPhone17,1": 10e9, // 16 Pro
        "iPhone17,2": 10e9, // 16 Pro Max
        "iPhone17,3": 480e6, // 16
        "iPhone17,4": 480e6, // 16 Plus
        "iPhone17,5": 480e6, // 16e
        "iPhone18,1": 10e9, // 17 Pro
        "iPhone18,2": 10e9, // 17 Pro Max
        "iPhone18,3": 480e6, // 17
        "iPhone18,4": 480e6, // Air
        "iPhone18,5": 480e6, // 17e
        "iPhone19,2": 10e9, // 18 Pro
        "iPhone19,3": 10e9, // 18 Pro Max
        "iPhone19,4": 10e9, // Duo
        "iPhone19,7": 10e9, // 18 Pro Max
    ]
}
