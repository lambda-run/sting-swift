import CoreAudio
import Foundation

@main enum MicrophoneSelectionCheck {
    static func main() {
        let builtIn = MicrophoneDevice(
            id: 1, uid: "builtin", name: "MacBook Pro Microphone", isBuiltIn: true,
            isBluetooth: false, isRunning: false)
        let idleAirPods = MicrophoneDevice(
            id: 2, uid: "airpods", name: "AirPods", isBuiltIn: false, isBluetooth: true,
            isRunning: false)
        let activeAirPods = MicrophoneDevice(
            id: 2, uid: "airpods", name: "AirPods", isBuiltIn: false, isBluetooth: true,
            isRunning: true)
        let usb = MicrophoneDevice(
            id: 3, uid: "usb", name: "USB", isBuiltIn: false, isBluetooth: false, isRunning: false)
        precondition(
            MicrophoneDevices.automaticInput(in: [builtIn, idleAirPods], defaultID: 2) == builtIn)
        precondition(
            MicrophoneDevices.automaticInput(in: [builtIn, activeAirPods], defaultID: 2)
                == activeAirPods)
        precondition(MicrophoneDevices.automaticInput(in: [builtIn, usb], defaultID: 3) == usb)
        precondition(MicrophoneDevices.automaticInput(in: [builtIn], defaultID: 99) == builtIn)
        precondition(
            MicrophoneDevices.automaticInput(in: [idleAirPods], defaultID: 2) == idleAirPods)
        let devices = MicrophoneDevices.available()
        let selected = MicrophoneDevices.automaticInput(
            in: devices, defaultID: MicrophoneDevices.defaultRouteSignature()?.first ?? 0)
        print(
            "Passed 5 microphone selection checks. Current Automatic choice: \(selected?.name ?? "none")"
        )
    }
}
