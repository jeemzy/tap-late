import SwiftUI

struct LiveContainerSetupView: View {
    private var guestFolder: String { URL.documentsDirectory.deletingLastPathComponent().lastPathComponent }

    var body: some View {
        List {
            Section("In LiveContainer") {
                Text("Launch tap-late once to create Translate Inbox. Return to the app list, hold tap-late, choose the guest container if prompted, then choose Add to Home Screen → Copy Launch URL.")
            }
            Section("In Shortcuts") {
                Text("1. Add Take Screenshot.")
                Text("2. Add Current Date, Format Date (Custom: yyyyMMdd-HHmmss-SSS), and Random Number (1 to 999999999).")
                Text("3. Add Set Name to the screenshot. Name it capture-[Formatted Date]-[Random Number].png, using both magic variables.")
                Text("4. Add Save File using the renamed screenshot. Turn off Ask Where to Save and choose Documents → Translate Inbox inside the same tap-late guest container. Leave Overwrite off.")
                Text("5. Add Open URLs and paste the copied LiveContainer launch URL. Run the Shortcut once and confirm that the screenshot opens in tap-late.")
            }
            Section("Find the guest inbox") {
                Text("For a private guest, browse On My iPhone → LiveContainer → Data → Application → \(guestFolder) → Documents → Translate Inbox.")
            }
            Section("In Settings") {
                Text("Open Accessibility → Touch → Back Tap and assign the Shortcut to Double Tap or Triple Tap.")
            }
        }
        .navigationTitle("LiveContainer Back Tap")
        .navigationBarTitleDisplayMode(.inline)
    }
}
