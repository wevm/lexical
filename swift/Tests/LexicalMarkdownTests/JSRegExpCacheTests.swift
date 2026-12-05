import Dispatch
import LexicalMarkdown
import Testing

// `JSRegExp` shares what it compiles between regexes of the same source and
// flags. Each regex still has its own `lastIndex`, and the flags are part of
// what is shared.

@Suite struct JSRegExpCacheTests {
  @Test func regexesOfOneSourceKeepTheirOwnLastIndex() {
    let first = JSRegExp("a", "g")
    let second = JSRegExp("a", "g")
    #expect(first.exec("aa")?.index == 0)
    #expect(first.lastIndex == 1)
    #expect(second.lastIndex == 0)
    #expect(second.exec("ba")?.index == 1)
    #expect(first.exec("aa")?.index == 1)
  }

  @Test func theFlagsAreCompiledWithTheSource() {
    #expect(JSRegExp("x-y", "i").test("X-Y"))
    #expect(!JSRegExp("x-y").test("X-Y"))
    #expect(JSRegExp("^b", "m").test("a\nb"))
    #expect(!JSRegExp("^b").test("a\nb"))
  }

  @Test func regexesCanBeBuiltOnManyThreadsAtOnce() {
    DispatchQueue.concurrentPerform(iterations: 2_000) { i in
      let regExp = JSRegExp("(\\d+)-\(i % 50)", i % 2 == 0 ? "" : "i")
      precondition(regExp.exec("n 12-\(i % 50)")?.groups[1] == "12")
    }
  }
}
