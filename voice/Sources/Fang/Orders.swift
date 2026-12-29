import Foundation

/// What the voice program tells Fang, one order on each line: "talking", "quiet", "home X Y WIDTH HEIGHT",
/// "off" and "on". The settings file has the choice of the person. "off" works also when that file can't be saved.
final class Orders {
    private let pet: Pet
    private let store: Switch
    private var off = false
    private var watch: DispatchSourceFileSystemObject?

    init(_ pet: Pet, _ store: Switch = Switch()) {
        self.pet = pet
        self.store = store
        reload()
        watch = store.watch { [weak self] in self?.reload() }
    }

    private func reload() {
        let on = !off && store.isOn
        if pet.isOn != on { pet.isOn = on }
    }

    func obey(_ line: String) {
        let words = line.split(separator: " ")
        switch words.first {
        case "talking": pet.talk(true)
        case "quiet": pet.talk(false)
        case "off", "on":
            off = words[0] == "off"
            reload()
        case "home":
            let n = words.dropFirst().compactMap { Double($0) }
            guard n.count == 4 else { return }
            pet.home = { CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) }
        default: break
        }
    }
}
