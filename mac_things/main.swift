// What belongs to the Mac and to no app: sound, music, brightness, the lock, the app before. The background app starts this program, writes
// one line such as "volume 50" to it, and reads one line back: "ok <answer>" or "no <reason>". See docs/safety.md.
import AppKit
import CoreAudio
import IOKit.ps

func end(_ ok: Bool, _ text: String) -> Never { print((ok ? "ok " : "no ") + text); exit(0) }

// MARK: Sound

func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func speaker() -> AudioObjectID {
    var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
    var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else { end(false, "This Mac has no sound output now.") }
    return device
}

/// kAudioHardwareServiceDeviceProperty_VirtualMainVolume: one number for all channels, as the slider in the menu bar has.
let mainVolume = AudioObjectPropertySelector(0x766D_7663)

func read<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ start: T) -> T? {
    var a = address(selector, kAudioDevicePropertyScopeOutput), value = start, size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectHasProperty(device, &a), AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr else { return nil }
    return value
}

func write<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ new: T) -> Bool {
    var a = address(selector, kAudioDevicePropertyScopeOutput), value = new
    var can = DarwinBoolean(false)
    guard AudioObjectHasProperty(device, &a), AudioObjectIsPropertySettable(device, &a, &can) == noErr, can.boolValue else { return false }
    return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
}

func volume(_ change: (Float) -> Float) -> Never {
    let device = speaker()
    guard let now: Float32 = read(device, mainVolume, 0) else { end(false, "This speaker has its volume on the device itself.") }
    let new = min(1, max(0, change(now)))
    guard write(device, mainVolume, new) else { end(false, "This speaker has its volume on the device itself.") }
    if new > 0 { _ = write(device, kAudioDevicePropertyMute, UInt32(0)) }
    end(true, "The volume is at \(Int((new * 100).rounded())) percent.")
}

func mute(_ on: Bool) -> Never {
    guard write(speaker(), kAudioDevicePropertyMute, UInt32(on ? 1 : 0)) else { end(false, "This speaker can't be muted from the Mac.") }
    end(true, on ? "The sound is off." : "The sound is on.")
}

// MARK: Keys. The ones that macOS itself or the player takes, so they go to no app.

func mayPress() {
    if !AXIsProcessTrusted() { end(false, "Blood Drive needs the Accessibility permission for this.") }
}

/// The special keys at the top of the keyboard. The numbers are NX_KEYTYPE_... in IOKit/hidsystem/ev_keymap.h.
func special(_ key: Int, _ answer: String) -> Never {
    mayPress()
    for down in [true, false] {
        let state = down ? 0xA : 0xB
        guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0, windowNumber: 0, context: nil,
                                             subtype: 8, data1: (key << 16) | (state << 8), data2: -1)?.cgEvent else { end(false, "macOS did not take the key.") }
        event.post(tap: .cghidEventTap)
    }
    usleep(50_000)
    end(true, answer)
}

func press(_ code: CGKeyCode, _ flags: CGEventFlags, _ answer: String) -> Never {
    mayPress()
    for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { end(false, "macOS did not take the key.") }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
    usleep(50_000)
    end(true, answer)
}

// MARK: Apps

func open(_ app: URL, _ arguments: [String] = [], _ answer: String) -> Never {
    let options = NSWorkspace.OpenConfiguration()
    options.arguments = arguments
    NSWorkspace.shared.openApplication(at: app, configuration: options) { _, problem in
        end(problem == nil, problem == nil ? answer : "macOS did not open it.")
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 8))
    end(false, "macOS did not answer.")
}

func missionControl(_ arguments: [String]) -> Never { open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"), arguments, "Done.") }

/// The app whose window is right behind the one in front.
func appBefore() -> Never {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var first: pid_t?
    for w in list where w[kCGWindowLayer as String] as? Int == 0 {
        guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular, let place = app.bundleURL else { continue }
        // Blood Drive's own window can lie between them.
        if app.bundleIdentifier?.contains("blood-drive") == true { continue }
        if first == nil || first == pid { first = pid; continue }
        open(place, "\(app.localizedName ?? "The other app") is in front.")
    }
    end(false, "I see no other app with an open window.")
}

func browser() -> Never {
    guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { end(false, "This Mac has no browser.") }
    open(app, "\(FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")) is open.")
}

func open(_ app: URL, _ answer: String) -> Never { open(app, [], answer) }

// MARK: Questions about the Mac

func battery() -> Never {
    let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
    for source in IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef] {
        guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let now = d[kIOPSCurrentCapacityKey] as? Int, let most = d[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
        end(true, "The battery is at \(now * 100 / most) percent\(d[kIOPSIsChargingKey] as? Bool == true ? " and charging" : "").")
    }
    end(false, "This Mac has no battery.")
}

func said(_ style: (DateFormatter) -> Void) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US")
    style(f)
    return f.string(from: Date())
}

let words = (readLine() ?? "").split(separator: " ").map(String.init)
let step: Float = 0.1
switch words.first ?? "" {
case "volume":
    guard words.count == 2, let n = Float(words[1]), n >= 0, n <= 100 else { end(false, "The volume goes from 0 to 100.") }
    volume { _ in n / 100 }
case "volume-up": volume { $0 + step }
case "volume-down": volume { $0 - step }
case "mute": mute(true)
case "unmute": mute(false)
case "play-pause": special(16, "Done.")
case "next-track": special(17, "Done.")
case "previous-track": special(18, "Done.")
case "brightness-up": special(2, "Done.")
case "brightness-down": special(3, "Done.")
case "lock": press(12, [.maskControl, .maskCommand], "I pressed the keys to lock the screen.")
case "screenshot": press(20, [.maskShift, .maskCommand], "I pressed the keys for a screenshot. It goes where your screenshots go.")
case "spotlight": press(49, .maskCommand, "Done.")
case "mission-control": missionControl([])
case "desktop": missionControl(["1"])
case "app-windows": missionControl(["2"])
case "app-before": appBefore()
case "browser": browser()
case "battery": battery()
case "time": end(true, "It is " + said { $0.timeStyle = .short; $0.dateStyle = .none } + ".")
case "date": end(true, "It is " + said { $0.dateStyle = .full; $0.timeStyle = .none } + ".")
default: end(false, "That is not known here.")
}
