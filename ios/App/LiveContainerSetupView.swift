import SwiftUI

struct LiveContainerSetupView: View {
    @State private var launchURL = ""
    @State private var copied = false
    private var guestFolder: String { URL.documentsDirectory.deletingLastPathComponent().lastPathComponent }

    var body: some View {
        List {
            Section("In LiveContainer") {
                Text("Launch tap-late once to create Translate Inbox. Return to the app list, hold tap-late, choose the guest container if prompted, then choose Add to Home Screen → Copy Launch URL.")
            }
            Section("Prepare the launch URL") {
                TextField("Paste the copied LiveContainer launch URL", text: $launchURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: launchURL) { _, _ in copied = false }
                Button(copied ? "Copied" : "Copy Shortcut URL prefix", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = CaptureLink.launchPrefix(launchURL)
                    copied = true
                }
                .disabled(CaptureLink.launchPrefix(launchURL) == nil)
            }
            Section("In Shortcuts") {
                Text("1. Add Take Screenshot.")
                Text("2. Add Current Date, Format Date (Custom: yyyyMMdd-HHmmss-SSS), and Random Number (1 to 999999999).")
                Text("3. Add Text containing [Formatted Date]-[Random Number], using the magic variables. Use this same text as the capture token in the next steps.")
                Text("4. Add Set Name with the screenshot as its input. Use capture-[token].png, with the .png extension once.")
                Text("5. Add Save File using the renamed screenshot. Turn off Ask Where to Save and choose Documents → Translate Inbox inside the same tap-late guest container. Leave Overwrite off.")
                Text("6. Add Text containing taplate://import?capture=[token]. Add Base64 Encode with line breaks set to None, then URL Encode.")
                Text("7. Add Text. Paste the copied Shortcut URL prefix and append the URL Encode result as a magic variable. Send this text to Open URLs.")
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
