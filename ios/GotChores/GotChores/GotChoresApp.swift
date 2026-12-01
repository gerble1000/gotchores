import SwiftUI

enum AppRoute {
    case onboarding
    case kidPairing
    case parentSetup
    case parentPasscode
    case kidHome
    case parentHome
}

@main
struct GotChoresApp: App {
    @StateObject private var session = GotChoresSession.shared
    @State private var navigationRoute: AppRoute = {
        let session = GotChoresSession.shared
        guard session.isScreenshotLaunch else { return .onboarding }
        if session.isPaired {
            return .kidHome
        }
        if session.parentPinHash != nil && session.isParentUnlocked {
            return .parentHome
        }
        return .onboarding
    }()
    
    init() {
        // Configure standard appearance
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = .systemBlue
        if GotChoresSession.shared.isScreenshotLaunch {
            UIView.setAnimationsEnabled(false)
        }
    }
    
    var body: some Scene {
        WindowGroup {
            Group {
                switch navigationRoute {
                case .onboarding:
                    OnboardingView(navigationRoute: $navigationRoute)
                case .kidPairing:
                    PairScreenView(navigationRoute: $navigationRoute)
                case .parentSetup:
                    ParentSetupView(navigationRoute: $navigationRoute)
                case .parentPasscode:
                    PasscodeScreenView(navigationRoute: $navigationRoute)
                case .kidHome:
                    KidHomeView(navigationRoute: $navigationRoute)
                case .parentHome:
                    ParentHomeView(navigationRoute: $navigationRoute)
                }
            }
            .environmentObject(session)
            .transaction { transaction in
                if session.isScreenshotLaunch {
                    transaction.disablesAnimations = true
                }
            }
            .onAppear {
                if session.isPaired {
                    navigationRoute = .kidHome
                } else if session.parentPinHash != nil && session.isParentUnlocked {
                    navigationRoute = .parentHome
                } else {
                    navigationRoute = .onboarding
                }
            }
        }
    }
}

extension View {
    /// Single-column navigation while capturing screenshots, so iPad does not
    /// open an empty split-view column. Omitted on every other launch.
    @ViewBuilder
    func screenshotStackNavigation() -> some View {
        if GotChoresSession.shared.isScreenshotLaunch {
            self.navigationViewStyle(.stack)
        } else {
            self
        }
    }

    /// Bottom tabs while capturing screenshots. iPadOS 18+ otherwise adapts
    /// TabView into a sidebar. Omitted on every other launch.
    @ViewBuilder
    func screenshotPhoneTabs() -> some View {
        if #available(iOS 18.0, *), GotChoresSession.shared.isScreenshotLaunch {
            self.tabViewStyle(.tabBarOnly)
        } else {
            self
        }
    }
}
