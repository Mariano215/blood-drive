import AppKit

// Fang shows where Blood Drive acts. The voice program starts this one, writes its orders on the input
// of this one, and closes the input to end it. The icon in the menu bar belongs to the voice program.

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let pet = Pet()
let orders = Orders(pet)
Watcher.start(Switch.file.deletingLastPathComponent().appendingPathComponent("control.sock").path) { pet.act($0) }
Thread.detachNewThread {
    while let line = readLine() { DispatchQueue.main.async { orders.obey(line) } }
    DispatchQueue.main.async { app.terminate(nil) }
}
app.run()
