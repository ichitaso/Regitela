import SwiftUI

struct HelpView: View {
    var body: some View {
        List {
            Section {
                Text("**Use this app at your own risk.** Editing or deleting system files can make apps or iOS misbehave. Back up anything important before changing it.")
                    .font(.callout)
            } header: {
                Label("Caution", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
            topic("About", systemImage: "info.circle",
                  "Regitela uses the worse_query and hotd0g sandbox escapes to read and change files outside its own sandbox, without a jailbreak. It works on iOS 17, 18, 26 and 27, and shows only the features your device can use. Region, Charge Limit, Always On Display and Tap to Wake need iOS 27, or kernel access unlocked on a supported iOS 17, 18 or 26.0.x device. On a rootless jailbreak (iOS 17 or later), install the .deb instead: it runs without a sandbox, so every feature works. Based on worse_query by forcequit (GPLv3).")
            topic("Supervised Mode", systemImage: "checkmark.shield",
                  "Turns Supervised Mode on or off by editing CloudConfigurationDetails.plist. Quit the Settings app to apply the change. Don't use it on a device that is managed by MDM.")
            topic("Region", systemImage: "globe",
                  "Changes the country and region code in the MobileGestalt cache to a region you choose from the list. Reboot to apply; the change stays after later reboots. Restore Original puts back the values saved before the first change.")
            topic("Charge Limit", systemImage: "battery.75percent",
                  "Adds the charge limit option to Settings > Battery > Charging by adding a key to the MobileGestalt cache. Reboot to apply. Whether charging actually stops at the limit depends on the device. Disable removes only the key this app added.")
            topic("Always On Display", systemImage: "clock",
                  "Adds Always On Display to Settings > Display & Brightness by adding keys to the MobileGestalt cache. Reboot to apply. On a display that can't drop to a low refresh rate, it uses much more battery and can cause burn-in. Disable removes only the keys this app added.")
            topic("Tap to Wake", systemImage: "hand.tap",
                  "Adds Tap to Wake to Settings > Accessibility > Touch by adding a key to the MobileGestalt cache. Reboot to apply. Disable removes only the key this app added.")
            topic("Call Recording Tone", systemImage: "waveform.slash",
                  "Replaces the tones iOS plays when call recording starts and stops with silence of the same length. The originals are backed up to this app's Documents folder first, every write is read back to check it, and Restore Original puts the backup back. Some places require everyone on a call to be told that it is recorded; use this only where that's allowed.")
            topic("Browse", systemImage: "folder",
                  "Opens App Group and system containers, and the Media and Library folders, directly. Tap a folder to open it or a text file to edit and save it. Swipe left to delete, or long-press an item to rename, copy, move, compress or share it, or to extract a zip, tar or gz archive. Use the ••• menu to import files, paste or create a new text file.")
            topic("Containers", systemImage: "shippingbox",
                  "Finds the containers of apps, extensions and system services with pathleak, and lists them by app name or bundle ID. The first scan takes a while; the results are kept until the app quits. Tap one to browse it, or search by name.")
            topic("Advanced", systemImage: "wrench.and.screwdriver",
                  "The original worse_query tools, for any path. Enter a path in Target Path or choose a preset. Consume holds access to it until you tap Release, Browse / Edit Files opens it, and Share Contents shares it while access is held. Find Containers and List Folders print what is under it to the Log.")
            topic("Log", systemImage: "text.alignleft",
                  "Shows what the app is doing and why something failed. Long-press the text to copy it, and tap Clear to empty it.")
        }
        .navigationTitle("How to Use")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func topic(_ title: LocalizedStringKey, systemImage: String, _ text: LocalizedStringKey) -> some View {
        Section {
            Text(text)
                .font(.callout)
        } header: {
            Label(title, systemImage: systemImage)
        }
    }
}
