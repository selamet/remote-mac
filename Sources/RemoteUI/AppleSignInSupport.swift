import Foundation
#if os(macOS)
import Security
#endif

/// Whether this app may ask for Sign in with Apple. On a Mac that depends on how the app was signed:
/// asking without the entitlement only ever fails, so the button is not shown then.
public enum AppleSignInSupport {
    public static var granted: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.applesignin" as CFString, nil) != nil
        #else
        // An iOS app that was not given the capability does not build with it in its entitlements.
        return true
        #endif
    }
}
