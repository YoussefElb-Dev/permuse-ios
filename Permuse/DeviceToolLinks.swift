import SwiftUI
import AVFoundation
import Speech
import CoreLocation
import EventKit

struct DeviceToolLinks: View {
    let close: () -> Void
    var body: some View {
        Section {
            NavigationLink { DriveShelfView(close:close) } label: { tool("Drive & Files","Browse files or connect a folder","externaldrive") }.accessibilityIdentifier("device-drive")
            NavigationLink { LocationContextView(close:close) } label: { tool("Location","Add a place to your question","location") }.accessibilityIdentifier("device-location")
            NavigationLink { MediaCaptureTools(close:close) } label: { tool("Camera, scan & voice","Capture a photo, scan text, or dictate","waveform.and.mic") }.accessibilityIdentifier("device-media")
            NavigationLink { OrganizerTools(close:close) } label: { tool("Personal organizer","Contacts, calendar and reminders","calendar") }.accessibilityIdentifier("device-organizer")
            NavigationLink { DeviceAccessView() } label: { Label("Permissions & connections",systemImage:"hand.raised") }.accessibilityIdentifier("device-permissions")
        } header: { Text("Use your iPhone") } footer: {
            Text("Choose what to add. Check the draft and its provider before sending.")
        }
    }
    private func tool(_ title:String,_ detail:String,_ icon:String)->some View {
        Label { VStack(alignment:.leading,spacing:3) { Text(title);Text(detail).font(.caption).foregroundStyle(.secondary) } } icon:{ Image(systemName:icon).foregroundStyle(Ink.accent) }
    }
}
struct DeviceAccessView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var items:[AccessRow]=[]
    private struct AccessRow:Identifiable {let title:String; let value:String; var id:String {title}}
    var body: some View {
        List {
            Section("System access") { ForEach(items) { item in LabeledContent(item.title,value:item.value) } }
            Section("Selected items") {
                LabeledContent("Drive folders",value:String(studio.visibleDrives.count))
                LabeledContent("Photos",value:"Photo picker")
                LabeledContent("Contacts",value:"Contact picker")
                Text("Manage connected folders in Drive & Files. The photo and contact pickers let you share individual items.").font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button("Open iPhone settings") { if let url=URL(string:UIApplication.openSettingsURLString){openURL(url)} }
            } footer: { Text("Opening this screen checks status. Access is requested when you use a tool. You can change a decision in Settings.") }
        }.folioForm().navigationTitle("Permissions").navigationBarTitleDisplayMode(.inline)
        .task(id:phase) { if phase == .active { await refresh() } }
    }
    private func refresh() async {
        let location=CLLocationManager()
        let loc:String
        switch location.authorizationStatus {
        case .authorizedAlways,.authorizedWhenInUse: loc = location.accuracyAuthorization == .fullAccuracy ? "Precise available" : "Approximate"
        case .denied:loc="Denied";case .restricted:loc="Restricted";case .notDetermined:loc="Not requested";@unknown default:loc="Unavailable"
        }
        let camera:String
        switch AVCaptureDevice.authorizationStatus(for:.video) {case .authorized:camera="Allowed";case .notDetermined:camera="Not requested";case .denied:camera="Denied";case .restricted:camera="Restricted";@unknown default:camera="Unavailable"}
        let mic:String
        switch AVAudioApplication.shared.recordPermission {case .granted:mic="Allowed";case .denied:mic="Denied";case .undetermined:mic="Not requested";@unknown default:mic="Unavailable"}
        let speech:String
        switch SFSpeechRecognizer.authorizationStatus(){case .authorized:speech="Allowed";case .notDetermined:speech="Not requested";case .denied:speech="Denied";case .restricted:speech="Restricted";@unknown default:speech="Unavailable"}
        items=[AccessRow(title:"Location",value:loc),AccessRow(title:"Camera",value:camera),AccessRow(title:"Microphone",value:mic),AccessRow(title:"Speech recognition",value:speech),AccessRow(title:"Calendar",value:eventAccess(.event)),AccessRow(title:"Reminders",value:eventAccess(.reminder))]
    }
    private func eventAccess(_ type:EKEntityType)->String {
        switch EKEventStore.authorizationStatus(for:type) {
        case .notDetermined:return "Not requested";case .restricted:return "Restricted";case .denied:return "Denied";case .writeOnly:return "Add only";case .fullAccess:return "Full access";default:return "Unavailable"
        }
    }
}
