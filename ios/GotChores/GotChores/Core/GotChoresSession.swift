import Foundation

public final class GotChoresSession: ObservableObject {
    public static let shared = GotChoresSession()
    
    @Published public var isPaired: Bool = false
    @Published public var householdName: String = ""
    @Published public var childName: String = ""
    @Published public var deviceToken: String = ""
    @Published public var points: Int = 0
    @Published public var parentPinHash: String? = nil
    @Published public var isParentUnlocked: Bool = false

    /// True only when this process was launched with `-GotChoresScreenshotSeed`.
    /// App Store and TestFlight launches never pass that argument.
    public var isScreenshotLaunch: Bool = false
    /// Tab to show for a screenshot launch. Nil on every other launch, which keeps the first tab.
    public var screenshotTab: Int? = nil
    
    private let defaults = UserDefaults.standard
    
    public init() {
        let screenshotScreen = ScreenshotLaunch.requestedScreen
        if let screenshotScreen {
            ScreenshotLaunch.writeDefaults(for: screenshotScreen, defaults: defaults)
        }

        self.isPaired = defaults.bool(forKey: "gc_is_paired")
        self.householdName = defaults.string(forKey: "gc_household_name") ?? ""
        self.childName = defaults.string(forKey: "gc_child_name") ?? ""
        self.deviceToken = defaults.string(forKey: "gc_device_token") ?? ""
        self.points = defaults.integer(forKey: "gc_points")
        self.parentPinHash = defaults.string(forKey: "gc_parent_pin_hash")
        self.isScreenshotLaunch = screenshotScreen != nil
        self.screenshotTab = screenshotScreen.flatMap(ScreenshotLaunch.tabIndex(for:))
        if screenshotScreen == "parent-hub" || screenshotScreen == "parent-pairing" {
            self.isParentUnlocked = true
        }
    }
    
    public func savePairing(household: String, child: String, token: String, pinHash: String?) {
        self.isPaired = true
        self.householdName = household
        self.childName = child
        self.deviceToken = token
        self.parentPinHash = pinHash
        
        defaults.set(true, forKey: "gc_is_paired")
        defaults.set(household, forKey: "gc_household_name")
        defaults.set(child, forKey: "gc_child_name")
        defaults.set(token, forKey: "gc_device_token")
        if let pinHash = pinHash {
            defaults.set(pinHash, forKey: "gc_parent_pin_hash")
        }
    }
    
    public func setParentPin(_ pin: String) {
        let hash = GotChoresSession.hashPin(pin)
        self.parentPinHash = hash
        defaults.set(hash, forKey: "gc_parent_pin_hash")
    }
    
    public func checkParentPin(_ pin: String) -> Bool {
        guard let hash = parentPinHash else { return false }
        return hash == GotChoresSession.hashPin(pin)
    }
    
    public func updatePoints(_ newPoints: Int) {
        self.points = newPoints
        defaults.set(newPoints, forKey: "gc_points")
    }
    
    public func clear() {
        self.isPaired = false
        self.householdName = ""
        self.childName = ""
        self.deviceToken = ""
        self.points = 0
        self.parentPinHash = nil
        self.isParentUnlocked = false
        
        defaults.removeObject(forKey: "gc_is_paired")
        defaults.removeObject(forKey: "gc_household_name")
        defaults.removeObject(forKey: "gc_child_name")
        defaults.removeObject(forKey: "gc_device_token")
        defaults.removeObject(forKey: "gc_points")
        defaults.removeObject(forKey: "gc_parent_pin_hash")
    }
    
    public static func hashPin(_ pin: String) -> String {
        // Simple consistent SHA256 pin hashing matching Android Session.hashPasscode
        let data = Data(pin.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes {
            _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02hhx", $0) }.joined()
    }
}

/// Seeds a local demo household for App Store screenshots.
/// Inactive unless the process arguments contain `-GotChoresScreenshotSeed`.
enum ScreenshotLaunch {
    static let seedArgument = "-GotChoresScreenshotSeed"
    static let screenArgument = "-GotChoresScreenshotScreen"

    static var requestedScreen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains(seedArgument) else { return nil }
        guard let index = args.firstIndex(of: screenArgument), index + 1 < args.count else {
            return "kid-missions"
        }
        return args[index + 1]
    }

    static func tabIndex(for screen: String) -> Int? {
        switch screen {
        case "kid-rewards", "parent-pairing":
            return 1
        case "kid-missions", "parent-hub":
            return 0
        default:
            return nil
        }
    }

    static func writeDefaults(for screen: String, defaults: UserDefaults) {
        let keys = [
            "gc_is_paired",
            "gc_household_name",
            "gc_child_name",
            "gc_device_token",
            "gc_points",
            "gc_parent_pin_hash"
        ]
        switch screen {
        case "kid-missions", "kid-rewards":
            defaults.set(true, forKey: "gc_is_paired")
            defaults.set("Miller Family", forKey: "gc_household_name")
            defaults.set("Alex", forKey: "gc_child_name")
            defaults.set("demo_kid_token_ios", forKey: "gc_device_token")
            defaults.set(120, forKey: "gc_points")
            defaults.set(GotChoresSession.hashPin("1234"), forKey: "gc_parent_pin_hash")
        case "parent-hub", "parent-pairing":
            defaults.set(false, forKey: "gc_is_paired")
            defaults.set("Miller Family", forKey: "gc_household_name")
            defaults.set("", forKey: "gc_child_name")
            defaults.removeObject(forKey: "gc_device_token")
            defaults.set(0, forKey: "gc_points")
            defaults.set(GotChoresSession.hashPin("1234"), forKey: "gc_parent_pin_hash")
        default:
            for key in keys {
                defaults.removeObject(forKey: key)
            }
        }
    }
}
import CommonCrypto
