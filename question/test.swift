// Tests Keys.swift, without a window. Run it with ./question/test.sh.
var failed = 0
func check(_ what: String, _ ok: Bool) { if !ok { failed += 1 }; print("\(ok ? "ok  " : "FAIL") \(what)") }

/// The results of these keys, in seconds after the window got the keyboard.
func run(_ keys: [(Double, UInt16)], real: Bool = true, modified: Bool = false, repeated: Bool = false) -> [Keys.Result] {
    var k = Keys()
    k.begin(at: 100)
    return keys.map { k.press(.init(code: $0.1, modified: modified, repeated: repeated, real: real, time: 100 + $0.0)) }
}

check("Return is No until the person moves", run([(1, Keys.enter)]) == [.answer(.no)])
check("Space is No too", run([(1, Keys.space)]) == [.answer(.no)])
check("Tab and Return is Yes", run([(1, Keys.tab), (1.1, Keys.enter)]) == [.moved, .answer(.yes)])
check("the right arrow and Space is Yes", run([(1, Keys.right), (1.1, Keys.space)]) == [.moved, .answer(.yes)])
check("Tab twice is No again", run([(1, Keys.tab), (1.1, Keys.tab), (1.2, Keys.enter)]) == [.moved, .moved, .answer(.no)])
check("Escape is No, also at Yes", run([(1, Keys.tab), (1.1, Keys.escape)]) == [.moved, .answer(.no)])
check("letters do nothing, also y", run([(1, 16), (1.1, 45)]) == [.nothing, .nothing])

// Somebody types on and does not see the window.
check("fast typing does nothing", run((1...40).map { (Double($0) * 0.2, $0 % 2 == 0 ? Keys.tab : Keys.enter) }).allSatisfy { $0 == .nothing })
check("the first key is too early", run([(0.3, Keys.tab), (0.5, Keys.enter)]) == [.nothing, .nothing])
check("after a pause they count", run([(0.3, Keys.tab), (1.1, Keys.tab), (1.2, Keys.enter)]) == [.nothing, .moved, .answer(.yes)])

check("keys of a program do nothing", run([(1, Keys.tab), (2, Keys.enter), (3, Keys.escape)], real: false) == [.refused, .refused, .refused])
var mixed = Keys()
mixed.begin(at: 0)
check("a program can't press Yes after a person moved to it", mixed.press(.init(code: Keys.tab, time: 1)) == .moved && mixed.press(.init(code: Keys.enter, real: false, time: 2)) == .refused)
var other = Keys()
other.begin(at: 0)
check("a program can't move to Yes for a person", other.press(.init(code: Keys.tab, real: false, time: 1)) == .refused && other.press(.init(code: Keys.enter, time: 2)) == .answer(.no))
check("only sender 0 and the table of the hardware are real", Keys.isReal(sender: 0, state: 1) && !Keys.isReal(sender: 812, state: 1) && !Keys.isReal(sender: 0, state: 0) && !Keys.isReal(sender: 0, state: -1) && !Keys.isReal(sender: 0, state: 77))

check("with Command they do nothing", run([(1, Keys.tab), (2, Keys.enter)], modified: true) == [.nothing, .nothing])
// Control+Option+A and Control+Option+B also reach the window if macOS does not take them away.
check("the two shortcuts answer nothing", run([(1, 0), (2, 11)], modified: true) == [.nothing, .nothing])
check("a key that stays down does nothing", run([(1, Keys.tab), (2, Keys.enter)], repeated: true) == [.nothing, .nothing])
var gone = Keys()
check("without the keyboard they do nothing", gone.press(.init(code: Keys.enter, time: 5)) == .nothing)
gone.begin(at: 0)
_ = gone.press(.init(code: Keys.tab, time: 1))
gone.end()
check("nor after another window took it", gone.press(.init(code: Keys.enter, time: 2)) == .nothing)
gone.begin(at: 3)
check("and then it starts at No again", gone.marked == .no && gone.press(.init(code: Keys.enter, time: 4)) == .answer(.no))

print(failed == 0 ? "All passed." : "\(failed) failed.")
if failed > 0 { fatalError("\(failed) tests failed") }
