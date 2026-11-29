import XCTest
@testable import CopistaKit

/// The warning of skipped pages on the numbers Vision read on real scans (`PrintedNumbers` on the pages of the three
/// books; the misreads are kept: «9» for the 6 of the Cartilha n.º 1, «4» for 41, «99» for 66).
final class SkippedPagesTests: XCTestCase {
    typealias C = SkippedPages.Capture
    private func book(_ rows: [(String, Bool, Bool, [[Int]])]) -> [C] {
        rows.map { C(id: $0.0, spread: $0.1, cover: $0.2, numbers: $0.3) }
    }

    /// The pictures, for the tests: each page is the page its capture's name says, and a copy («…-de-novo») the page
    /// it copies; `shows` gives, for some captures, the printed page each of their pages shows.
    private func pictures(_ shows: [String: [Int]] = [:]) -> SkippedPages.SamePage {
        func page(_ id: String, _ i: Int) -> String {
            shows[id].map { "p\($0[min(i, $0.count - 1)])" } ?? "\(id.replacingOccurrences(of: "-de-novo", with: ""))#\(i)"
        }
        return { a, i, b, j in page(a, i) == page(b, j) }
    }

    /// Picture by picture, as the warning is given; with the pictures (as the app has them), or none.
    private func warnings(_ captures: [C], pictures same: SkippedPages.SamePage?? = nil) -> [SkippedPages.Skip] {
        let same = same ?? pictures()
        return (1...captures.count).compactMap { SkippedPages.skipBeforeLast(in: Array(captures.prefix($0)), samePage: same) }
    }

    static let cartilha1: [(String, Bool, Bool, [[Int]])] = [
        ("c0001", false, true, [[]]),
        ("c0002", true, false, [[], []]),
        ("c0003", true, false, [[], []]),
        ("c0036", true, false, [[], []]),
        ("c0004", true, false, [[9, 6], [7]]),
        ("c0005", true, false, [[], []]),
        ("c0006", true, false, [[10], [11]]),
        ("c0007", true, false, [[12], [13]]),
        ("c0008", true, false, [[], []]),
        ("c0009", true, false, [[16], [17, 2]]),
        ("c0010", true, false, [[18], [19]]),
        ("c0011", true, false, [[20], [21]]),
        ("c0012", true, false, [[22, 65], [23]]),
        ("c0013", true, false, [[24], [25]]),
        ("c0014", true, false, [[26], [27]]),
        ("c0015", true, false, [[28], [29]]),
        ("c0016", true, false, [[], []]),
        ("c0017", true, false, [[32], [33, 3]]),
        ("c0018", true, false, [[34], [35]]),
        ("c0019", true, false, [[36], [37]]),
        ("c0020", true, false, [[38, 304, 437], [39]]),
        ("c0021", true, false, [[40], [41]]),
        ("c0022", true, false, [[42], [43]]),
        ("c0023", true, false, [[44], [45]]),
        ("c0024", true, false, [[46], [47]]),
        ("c0025", true, false, [[], []]),
        ("c0026", true, false, [[50], [51]]),
        ("c0027", true, false, [[52], [53]]),
        ("c0028", true, false, [[54], [55]]),
        ("c0029", true, false, [[56], [57]]),
        ("c0030", true, false, [[58], [59]]),
        ("c0031", true, false, [[60], [61]]),
        ("c0032", true, false, [[], []]),
        ("c0033", true, false, [[64], []]),
        ("c0034", true, false, [[], []]),
        ("c0035", false, true, [[]])
    ]
    static let lavrador: [(String, Bool, Bool, [[Int]])] = [
        ("c0002", false, true, [[1]]),
        ("c0003", true, false, [[], []]),
        ("c0004", true, false, [[], []]),
        ("c0005", true, false, [[], []]),
        ("c0006", true, false, [[], [7]]),
        ("c0007", true, false, [[8], [6]]),
        ("c0008", true, false, [[10], [1]]),
        ("c0009", true, false, [[12], [13]]),
        ("c0010", true, false, [[14], [15]]),
        ("c0011", true, false, [[16], []]),
        ("c0012", true, false, [[], []]),
        ("c0013", true, false, [[], []]),
        ("c0014", true, false, [[], []]),
        ("c0015", true, false, [[], []]),
        ("c0016", true, false, [[], [27]]),
        ("c0017", true, false, [[28], [29]]),
        ("c0039", true, false, [[30], [31]]),
        ("c0018", true, false, [[32], [33]]),
        ("c0019", true, false, [[34], [35]]),
        ("c0020", true, false, [[36], [37]]),
        ("c0021", true, false, [[38], [39]]),
        ("c0022", true, false, [[40], [4, 41]]),
        ("c0023", true, false, [[42], []]),
        ("c0024", true, false, [[19], []]),
        ("c0025", true, false, [[], []]),
        ("c0026", true, false, [[], []]),
        ("c0027", true, false, [[], [51]]),
        ("c0028", true, false, [[52], [53]]),
        ("c0029", true, false, [[54], [55]]),
        ("c0030", true, false, [[56], [57]]),
        ("c0031", true, false, [[58], [59]]),
        ("c0032", true, false, [[60], [61]]),
        ("c0033", true, false, [[6, 2, 62], [63]]),
        ("c0034", true, false, [[64], [65]]),
        ("c0035", true, false, [[66], [67]]),
        ("c0036", true, false, [[68], [69]]),
        ("c0037", true, false, [[], []]),
        ("c0038", false, true, [[]])
    ]
    static let cartilha8788: [(String, Bool, Bool, [[Int]])] = [
        ("c0001", false, true, [[]]),
        ("c0002", true, false, [[], [21]]),
        ("c0003", true, false, [[], []]),
        ("c0004", true, false, [[], []]),
        ("c0005", true, false, [[6], [7]]),
        ("c0006", true, false, [[8], []]),
        ("c0007", true, false, [[10], [11]]),
        ("c0008", true, false, [[12], [13]]),
        ("c0009", true, false, [[14], [15]]),
        ("c0010", true, false, [[16], [17, 2]]),
        ("c0011", true, false, [[18], [19]]),
        ("c0012", true, false, [[20], [21]]),
        ("c0013", true, false, [[22], []]),
        ("c0014", true, false, [[24], [25]]),
        ("c0015", true, false, [[26], [27]]),
        ("c0016", true, false, [[28], [29]]),
        ("c0017", true, false, [[30], [31]]),
        ("c0018", true, false, [[], [33, 3]]),
        ("c0019", true, false, [[34], [35]]),
        ("c0020", true, false, [[36], [37]]),
        ("c0021", true, false, [[38], [39]]),
        ("c0022", true, false, [[], [41, 40]]),
        ("c0023", true, false, [[42], [43]]),
        ("c0024", true, false, [[44], [45]]),
        ("c0025", true, false, [[46], [47]]),
        ("c0026", true, false, [[48], [49, 4]]),
        ("c0027", true, false, [[50], [51]]),
        ("c0028", true, false, [[], [53]]),
        ("c0029", true, false, [[54], [55]]),
        ("c0030", true, false, [[], [57]]),
        ("c0031", true, false, [[58], [59]]),
        ("c0032", true, false, [[60], []]),
        ("c0033", true, false, [[62], [63]]),
        ("c0034", true, false, [[64], [65]]),
        ("c0035", true, false, [[99, 66], [67]]),
        ("c0036", true, false, [[], []]),
        ("c0037", false, true, [[]])
    ]

    /// The first pass of the Cartilha n.º 1 lost pp. 4–5 (c0036 was taken later and put after c0003). Nothing before
    /// c0004 can be read (pp. 1–3): the cover rule tells it, tentatively, once c0006 confirms the numbering
    /// («Pode faltar uma dupla entre a capa e a página 6 — confirma.»).
    func testTheCartilhaWithoutPages4And5() {
        let first = book(Self.cartilha1).filter { $0.id != "c0036" }
        XCTAssertEqual(warnings(first), [SkippedPages.Skip(captureID: "c0004", toldAt: "c0006", pages: 1...5, count: 2,
                                                           tentative: true)])
        XCTAssertEqual(warnings(book(Self.cartilha1)), [])
    }

    /// A booklet whose cover is p. 1, then 2|3: never «Faltam 2 páginas entre a 1 e a 3», nor the cover rule (the
    /// missing pages would begin at p. 0).
    func testABookletWhoseCoverIsPageOne() {
        var booklet = [C(id: "capa", spread: false, numbers: [[]])]
        for p in stride(from: 2, to: 20, by: 2) { booklet.append(C(id: "p\(p)", spread: true, numbers: [[p], [p + 1]])) }
        XCTAssertEqual(warnings(booklet), [])
    }

    /// The cover rule only when the cover is the only picture of one page before the open books, and none comes before
    /// the numbering is confirmed (a cover, p. 1 alone, 2|3 unread and then 4|5 once warned «entre a capa e a
    /// página 4», 6207 times in 20 000 simulated books).
    func testTheCoverRuleOnlyWithTheCoverAlone() {
        let pageOneAlone = [C(id: "capa", spread: false, numbers: [[]]), C(id: "p1", spread: false, numbers: [[]]),
                            C(id: "a", spread: true, numbers: [[], []]), C(id: "b", spread: true, numbers: [[4], [5]]),
                            C(id: "c", spread: true, numbers: [[6], [7]]), C(id: "d", spread: true, numbers: [[8], [9]])]
        XCTAssertEqual(warnings(pageOneAlone), [])
        let aloneLater = [C(id: "capa", spread: false, numbers: [[]]), C(id: "a", spread: true, numbers: [[], []]),
                          C(id: "solta", spread: false, numbers: [[]]), C(id: "b", spread: true, numbers: [[6], [7]]),
                          C(id: "c", spread: true, numbers: [[8], [9]]), C(id: "d", spread: true, numbers: [[10], [11]])]
        XCTAssertEqual(warnings(aloneLater), [])
    }

    /// Page by page, p. 8 taken again, then p. 12 missing: told (it once went untold).
    func testPageByPageAfterAPageTakenAgain() {
        var cs: [C] = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
        for p in 1...20 where p != 12 {
            cs.append(C(id: "s\(p)", spread: false, numbers: [[p]]))
            if p == 8 { cs.append(C(id: "s8-de-novo", spread: false, numbers: [[8]])) }
        }
        XCTAssertEqual(warnings(cs), [SkippedPages.Skip(captureID: "s13", toldAt: "s14", pages: 12...12)])
    }

    /// Page by page, a small stray number read on a page (a chapter's number, 41 read as 4) is no page taken again:
    /// the page keeps its place, and nothing is told (it once warned «Saltaste a página 10», «a 41»).
    func testPageByPageAStrayNumberIsNoPageTakenAgain() {
        func pageByPage(_ range: ClosedRange<Int>, reading: [Int: [Int]]) -> [C] {
            [C(id: "capa", spread: false, cover: true, numbers: [[]])]
                + range.map { C(id: "s\($0)", spread: false, numbers: [reading[$0] ?? [$0]]) }
        }
        XCTAssertEqual(warnings(pageByPage(1...20, reading: [10: [3]])), [], "the chapter's number on p. 10")
        XCTAssertEqual(warnings(pageByPage(30...50, reading: [41: [4]])), [], "41 read as 4")
        // A page taken again within two leaves of the furthest still takes no place, and the next skip is told.
        var again = pageByPage(1...20, reading: [:]).filter { $0.id != "s12" }
        again.insert(C(id: "s8-de-novo", spread: false, numbers: [[7]]), at: again.firstIndex { $0.id == "s9" }!)
        XCTAssertEqual(warnings(again), [SkippedPages.Skip(captureID: "s13", toldAt: "s14", pages: 12...12)])
    }

    /// Sixteen cases where a page taken again far back (4 pages or more), or a loose page with a stray number among open
    /// books, hid a real gap in the next pages. With the pictures, the warning is the exact one; with none to tell
    /// (`samePage` nil), it is said tentatively, but never left out.
    func testARealGapAfterAPageTakenAgainFarBackIsAlwaysTold() {
        func pageByPage(_ range: ClosedRange<Int>, without: Int, again: [Int], after: Int) -> [C] {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
            for p in range where p != without {
                cs.append(C(id: "s\(p)", spread: false, numbers: [[p]]))
                if p == after { for q in again { cs.append(C(id: "s\(q)-de-novo", spread: false, numbers: [[q]])) } }
            }
            return cs
        }
        var cases: [(String, [C], SkippedPages.Skip)] = []
        for (back, gaps, last) in [([7], [12, 13], 20), ([5], [14], 20), (Array(7...11), [13], 20),
                                   ([7], [12, 13, 14], 24), ([5], [12, 13, 14], 24), ([2], [12, 13, 14], 24)] {
            for gap in gaps {
                cases.append(("após 11, \(back) outra vez, sem a \(gap), até \(last)", pageByPage(1...last, without: gap, again: back, after: 11),
                              SkippedPages.Skip(captureID: "s\(gap + 1)", toldAt: "s\(gap + 2)", pages: gap...gap)))
            }
        }
        // Open books up to 14|15, then a page alone, then open books without 18|19.
        func spreads(_ alone: C) -> [C] {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]]), C(id: "rosto", spread: true, numbers: [[], [1]])]
            for p in stride(from: 2, to: 16, by: 2) { cs.append(C(id: "p\(p)", spread: true, numbers: [[p], [p + 1]])) }
            cs.append(alone)
            for p in stride(from: 16, to: 30, by: 2) where p != 18 { cs.append(C(id: "p\(p)", spread: true, numbers: [[p], [p + 1]])) }
            return cs
        }
        let gap18 = SkippedPages.Skip(captureID: "p20", pages: 18...19)
        cases.append(("duplas, a 10 sozinha outra vez", spreads(C(id: "s10", spread: false, numbers: [[10]])), gap18))
        cases.append(("duplas, uma página solta com o n.º 3", spreads(C(id: "solta", spread: false, numbers: [[3]])), gap18))
        cases.append(("duplas, 14|15 outra vez só com a 14 lida", spreads(C(id: "p14-de-novo", spread: true, numbers: [[14], []])), gap18))
        XCTAssertEqual(cases.count, 16)
        let shows = ["s10": [10]]
        for (name, cs, want) in cases {
            // «s10» alone among open books shows p. 10, the left page of «p10».
            let same: SkippedPages.SamePage = { a, i, b, j in
                func page(_ id: String, _ k: Int) -> Int? {
                    if let s = shows[id] { return s[0] }
                    let core = id.replacingOccurrences(of: "-de-novo", with: "")
                    guard let n = Int(core.dropFirst()) else { return nil }
                    return core.hasPrefix("p") ? n + k : n
                }
                guard let x = page(a, i), let y = page(b, j) else { return a == b && i == j }
                return x == y
            }
            XCTAssertEqual(warnings(cs, pictures: same), [want], "\(name), com as imagens")
            let blind = warnings(cs, pictures: .some(nil))
            XCTAssertFalse(blind.isEmpty, "\(name), sem imagens: calado")
            XCTAssertTrue(blind.allSatisfy { $0.pages.contains(want.pages.lowerBound) || $0.pages.lowerBound <= want.pages.lowerBound },
                          "\(name), sem imagens: \(blind)")
        }
    }

    /// The first picture a single page: never assumed to be the cover with p. 1 on the next right-hand page.
    func testNothingIsAssumedBeforeANumberIsRead() {
        let titleAlone = [C(id: "rosto", spread: false, numbers: [[]]), C(id: "a", spread: true, numbers: [[2], [3]]),
                          C(id: "b", spread: true, numbers: [[4], [5]]), C(id: "c", spread: true, numbers: [[6], [7]])]
        XCTAssertEqual(warnings(titleAlone), [])
        let seven = [C(id: "p7", spread: false, numbers: [[7]]), C(id: "a", spread: true, numbers: [[8], [9]]),
                     C(id: "b", spread: true, numbers: [[10], [11]])]
        XCTAssertEqual(warnings(seven), [])
    }

    /// A table of contents (up to three numbers a page) in the middle of the book or at its front: not a skip.
    /// Always the same draws (it failed about once in 25 runs with the system's generator, for a false-alarm rate of
    /// about one in ten thousand).
    func testATableOfContentsIsNotASkip() {
        var g = SplitMix64(seed: 27_11_2026)
        var falseAlarms = 0
        for _ in 0..<500 {
            var cs: [C] = [C(id: "capa", spread: false, numbers: [[]]), C(id: "r", spread: true, numbers: [[], []])]
            for k in 0..<Int.random(in: 1...3, using: &g) {
                cs.append(C(id: "toc\(k)", spread: true, numbers: [(0..<Int.random(in: 1...3, using: &g)).map { _ in Int.random(in: 3...40, using: &g) },
                                                                    (0..<Int.random(in: 0...3, using: &g)).map { _ in Int.random(in: 3...40, using: &g) }]))
            }
            let start = cs.count * 2 - 2
            for p in stride(from: start, to: start + 20, by: 2) { cs.append(C(id: "p\(p)", spread: true, numbers: [[p], [p + 1]])) }
            if !warnings(cs).isEmpty { falseAlarms += 1 }
        }
        XCTAssertEqual(falseAlarms, 0)
    }

    /// «O Lavrador na Grande-Alemanha» lost pp. 30–31 (c0039, put later after c0017); its two runs of unnumbered plates
    /// (printed pp. 17–26 and 43–50) say nothing.
    func testTheLavradorWithoutPages30And31() {
        let first = book(Self.lavrador).filter { $0.id != "c0039" }
        XCTAssertEqual(warnings(first), [SkippedPages.Skip(captureID: "c0018", pages: 30...31)])
        XCTAssertEqual(warnings(book(Self.lavrador)), [])
    }

    func testTheCompleteCartilhaSaysNothing() {
        XCTAssertEqual(warnings(book(Self.cartilha8788)), [])
    }

    /// The three books in the order they are now, complete.
    private var books: [(String, [C])] {
        var c1 = book(Self.cartilha1)
        let i = c1.firstIndex { $0.id == "c0036" }!
        c1.insert(c1.remove(at: i), at: 3)
        return [("Cartilha n.º 1", c1), ("Lavrador", book(Self.lavrador)), ("Cartilha 87-88", book(Self.cartilha8788))]
    }

    /// Going back one or two pictures to take an open book again, and going on (12|13, 14|15, 12|13 again, 16|17 once
    /// warned «14 e 15», in 15 to 23 places of each book): never a warning.
    func testGoingBackToTakeAPageAgainNeverWarns() {
        for (name, all) in books {
            for back in 1...2 {
                for k in (back + 1)..<(all.count - 1) where all[k].spread && all[k - back].spread {
                    var again = all[k - back]
                    again.id = "\(again.id)-de-novo"
                    var taken = all
                    taken.insert(again, at: k + 1)
                    XCTAssertEqual(warnings(taken), [], "\(name): \(all[k - back].id) again after \(all[k].id)")
                    // And the same picture twice in a row.
                    var twice = all
                    twice.insert(again, at: k - back + 1)
                    XCTAssertEqual(warnings(twice), [], "\(name): \(all[k - back].id) twice")
                }
            }
        }
    }

    /// Any one open book taken out of the middle of a book: at most one warning, of two pages, and the pages taken out
    /// are among those it names (after a skipped leaf and an unread open book, the warning once named the wrong pages).
    func testEveryOpenBookTakenOutIsToldWhereItIs() {
        for (name, all) in books {
            let truth = SkippedPages.pageNumbers(in: all)
            for k in 3..<(all.count - 3) where all[k].spread {
                var missing = all
                let gone = missing.remove(at: k)
                let w = warnings(missing)
                XCTAssertLessThanOrEqual(w.count, 1, "\(name) without \(gone.id): \(w)")
                guard let s = w.first else { continue }
                XCTAssertEqual(s.count, 2, "\(name) without \(gone.id): \(s)")
                // The numbers the book has for that open book, when they fit its numbering.
                let numbers = (truth[gone.id] ?? []).compactMap { $0 }
                if numbers.count == 2, numbers[1] == numbers[0] + 1 {
                    XCTAssertTrue(numbers.allSatisfy(s.pages.contains), "\(name) without \(gone.id) \(numbers): \(s)")
                }
            }
        }
    }

    // MARK: - Sequences of made-up books

    private func sp(_ id: String, _ l: [Int], _ r: [Int]) -> C { C(id: id, spread: true, numbers: [l, r]) }
    private func one(_ id: String, _ n: [Int], cover: Bool = false) -> C { C(id: id, spread: false, cover: cover, numbers: [n]) }
    /// A book: a front cover, then (inside cover | 1), (2|3)…, or, without the cover, from `from`.
    private func made(from: Int = 2, to: Int, cover: Bool = true, skipLeft: Set<Int> = [],
                      read: (Int) -> [Int] = { [$0] }) -> [C] {
        var c: [C] = []
        var k = 1
        if cover { c.append(one("c\(k)", [], cover: true)); k += 1; c.append(sp("c\(k)", [], read(1))); k += 1 }
        var p = cover ? 2 : from
        while p + 1 <= to {
            if !skipLeft.contains(p) { c.append(sp("c\(k)", read(p), read(p + 1))) }
            k += 1
            p += 2
        }
        return c
    }

    func testTheVerifiersSequences() {
        let evenOnly: (Int) -> [Int] = { $0 % 2 == 0 ? [$0] : [] }
        XCTAssertEqual(warnings(made(to: 40)), [])
        XCTAssertEqual(warnings(made(to: 40, skipLeft: [10])), [SkippedPages.Skip(captureID: "c8", pages: 10...11)])
        XCTAssertEqual(warnings(made(to: 40, read: evenOnly)), [])
        // Without the cover, beginning anywhere: nothing until the numbering is read, never page 0.
        for from in [2, 4, 8, 120] {
            XCTAssertEqual(warnings(made(from: from, to: from + 30, cover: false)), [], "from \(from)")
            XCTAssertEqual(warnings(made(from: from, to: from + 30, cover: false, read: evenOnly)), [], "from \(from), left only")
        }
        // A misread on one page, the other unread: not told (16 read 18, 13 read 19).
        var m = made(to: 30, read: evenOnly)
        m[m.firstIndex { $0.numbers == [[16], []] }!].numbers = [[18], []]
        XCTAssertEqual(warnings(m), [])
        var m2 = made(to: 30, read: { $0 % 2 == 1 ? [$0] : [] })
        m2[m2.firstIndex { $0.numbers == [[], [13]] }!].numbers = [[], [19]]
        XCTAssertEqual(warnings(m2), [])
        // A misread on one page, the other read right.
        var m3 = made(to: 40)
        m3[m3.firstIndex { $0.numbers == [[22], [23]] }!].numbers = [[22], [28]]
        XCTAssertEqual(warnings(m3), [])
        // Front matter unread, then arabic numbers from 1 or 2.
        var roman: [C] = [one("capa", [], cover: true)]
        for k in 0..<5 { roman.append(sp("r\(k)", [], [])) }
        for p in stride(from: 1, to: 30, by: 2) { roman.append(sp("a\(p)", [p], [p + 1])) }
        XCTAssertEqual(warnings(roman), [])
        // Numbered columns, two to a page.
        var columns: [C] = [one("capa", [], cover: true)]
        var cn = 1
        for k in 0..<10 { columns.append(sp("j\(k)", [cn, cn + 1], [cn + 2, cn + 3])); cn += 4 }
        XCTAssertEqual(warnings(columns), [])
        // Page by page, p. 9 missing: told when the next page confirms it.
        var single: [C] = [one("capa", [], cover: true)]
        for p in 1...20 where p != 9 { single.append(one("s\(p)", [p])) }
        XCTAssertEqual(warnings(single), [SkippedPages.Skip(captureID: "s10", toldAt: "s11", pages: 9...9)])
        // A skip and an unread open book after it: how many, and between which pages.
        var unread = made(to: 30, skipLeft: [12])
        unread[unread.firstIndex { $0.numbers == [[14], [15]] }!].numbers = [[], []]
        XCTAssertEqual(warnings(unread), [SkippedPages.Skip(captureID: "c10", pages: 12...15, count: 2)])
        // A single numbered page after open books is a page, not a cover: a skip right after it is told.
        var after = made(to: 16)
        after.append(one("solta", [16]))
        for p in stride(from: 19, to: 30, by: 2) { after.append(sp("x\(p)", [p], [p + 1])) }
        XCTAssertEqual(warnings(after), [SkippedPages.Skip(captureID: "x19", pages: 17...18)])
        // Unnumbered plates on leaves of their own.
        var plates = made(to: 16)
        plates.append(sp("pl1", [], []))
        plates.append(sp("pl2", [], []))
        for p in stride(from: 16, to: 30, by: 2) { plates.append(sp("x\(p)", [p], [p + 1])) }
        XCTAssertEqual(warnings(plates), [])
        // Five leaves: a scan going on elsewhere, not told.
        XCTAssertEqual(warnings(made(to: 40, skipLeft: [10, 12, 14, 16, 18])), [])
        // A chapter number read on every page too.
        XCTAssertEqual(warnings(made(to: 40, read: { [3, $0] })), [])
        // Two numbers on each page: told when the next picture confirms it.
        XCTAssertEqual(warnings(made(to: 40, skipLeft: [20], read: { [3, $0] })),
                       [SkippedPages.Skip(captureID: "c13", toldAt: "c14", pages: 20...21)])
    }

    /// An index full of numbers (the journal's «Indice alphabetico»): never a warning, at the front or at the end.
    func testAnIndexIsNotRead() {
        let l = [270, 112, 320, 350, 160, 203, 389, 76, 140, 157, 54, 354, 259, 287, 285, 163, 200, 223, 167, 335]
        let r = [175, 276, 272, 141, 341, 364, 334, 355, 291, 168, 224, 352, 287, 254, 305, 261, 6, 316, 178, 148]
        for k in 0...4 {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
            for i in 0..<k { cs.append(C(id: "f\(i)", spread: true, numbers: [[], []])) }
            cs.append(C(id: "IDX", spread: true, numbers: [l, r]))
            for p in stride(from: 1, to: 40, by: 2) { cs.append(C(id: "p\(p)", spread: true, numbers: [[p], [p + 1]])) }
            XCTAssertEqual(warnings(cs), [], "index after \(k) unread")
        }
        for n in stride(from: 10, through: 380, by: 2) {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]]), C(id: "c1", spread: true, numbers: [[], [1]])]
            for p in stride(from: 2, to: n, by: 2) { cs.append(C(id: "p\(p)", spread: true, numbers: [[p], [p + 1]])) }
            cs.append(C(id: "IDX", spread: true, numbers: [l, r]))
            XCTAssertNil(SkippedPages.skipBeforeLast(in: cs), "index after p. \(n - 1)")
        }
    }

    func testCoversAreNeverWarnedAbout() {
        let captures = [
            C(id: "a", spread: false, numbers: [[]]),
            C(id: "b", spread: true, numbers: [[], [1]]),
            C(id: "c", spread: true, numbers: [[2], [3]]),
            C(id: "d", spread: false, numbers: [[]]),        // the back cover
            C(id: "e", spread: true, cover: true, numbers: [[10], [11]]),
        ]
        XCTAssertEqual(warnings(captures), [])
    }

    /// The number kept with each page is the one that fits, or the only one read.
    func testTheNumbersKept() {
        let numbers = SkippedPages.pageNumbers(in: book(Self.cartilha1))
        XCTAssertEqual(numbers["c0004"], [6, 7])
        XCTAssertEqual(numbers["c0006"], [10, 11])
    }
}

/// A generator of always the same numbers, for tests drawn at random.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension SkippedPagesTests {
    // MARK: - Ruled tables, stray numbers and pages taken again

    private func figures(_ n: Int, _ k: Int = 2) -> [Int] { Array([100 + (n * 37) % 800, 100 + (n * 53) % 800].prefix(k)) }

    /// Page by page; page 20 reads a stray 12 with `k` figures, page 12 was read with `j`; or page 12 taken again after
    /// page 19, reading `again`.
    private func table(stray k: Int = 2, earlier j: Int = 2, missing: Bool, again: [Int]? = nil) -> [C] {
        var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
        for p in 1...30 where !(missing && p == 21) {
            let read = again == nil && p == 20 ? [12] + figures(20, k) : [p] + figures(p, p == 12 ? j : 2)
            cs.append(C(id: "s\(p)", spread: false, numbers: [read]))
            if let again, p == 19 { cs.append(C(id: "s12-de-novo", spread: false, numbers: [again])) }
        }
        return cs
    }

    /// Pictures that take every page for the same (a ruled table): nothing they say decides, whatever the numbers
    /// read; a page missing after the stray number is told, never firmly where nothing is missing.
    func testPicturesThatTakeEveryPageForTheSameDecideNothing() {
        let everything: SkippedPages.SamePage = { _, _, _, _ in true }
        for (k, j) in [(0, 0), (0, 2), (1, 0), (1, 1), (1, 2), (2, 2), (2, 0)] {
            let none = warnings(table(stray: k, earlier: j, missing: false), pictures: everything)
            XCTAssertTrue(none.allSatisfy(\.tentative), "12 + \(k), 12 read with \(j): \(none)")
            let gap = warnings(table(stray: k, earlier: j, missing: true), pictures: everything)
            XCTAssertTrue(gap.contains { $0.pages.contains(21) }, "12 + \(k), 12 read with \(j), without 21: \(gap)")
            XCTAssertTrue(gap.allSatisfy(\.tentative), "12 + \(k), 12 read with \(j), without 21: \(gap)")
        }
    }

    /// A page taken again and read otherwise, the pictures telling the truth: the gap after it is never silent, and
    /// it is exact when the numbers read are the same.
    func testAGapAfterAPageTakenAgainAndReadOtherwiseIsTold() {
        let truthful: SkippedPages.SamePage = { a, _, b, _ in
            a.replacingOccurrences(of: "-de-novo", with: "") == b.replacingOccurrences(of: "-de-novo", with: "")
        }
        let f12 = figures(12)
        for again in [[12] + f12, [12], [12, f12[0], 999], [12, 998, 999], [13] + f12, f12] {
            XCTAssertTrue(warnings(table(missing: false, again: again), pictures: truthful).allSatisfy(\.tentative), "\(again)")
            let gap = warnings(table(missing: true, again: again), pictures: truthful)
            XCTAssertTrue(gap.contains { $0.pages.contains(21) }, "\(again), without 21: \(gap)")
        }
        XCTAssertEqual(warnings(table(missing: true, again: [12] + f12), pictures: truthful), [SkippedPages.Skip(captureID: "s22", toldAt: "s23", pages: 21...21)])
        // An open book taken again whose margins read as numbered columns.
        func spreads(missing: Bool) -> [C] {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
            for p in stride(from: 2, through: 40, by: 2) where !(missing && p == 24) {
                if p == 22 { cs.append(C(id: "d12-de-novo", spread: true, numbers: [[12, 998, 999], [13, 997, 996]])) }
                cs.append(C(id: "d\(p)", spread: true, numbers: [[p] + figures(p), [p + 1] + figures(p + 1)]))
            }
            return cs
        }
        XCTAssertTrue(warnings(spreads(missing: false), pictures: truthful).allSatisfy(\.tentative))
        XCTAssertTrue(warnings(spreads(missing: true), pictures: truthful).contains { $0.pages.contains(24) })
    }

    /// Pages with no number read (or more than three: an index) among pages the pictures cannot tell apart (a ruled
    /// table): never a firm warning where nothing is missing, and a missing page always told (it once warned
    /// «Saltaste a página 20» with nothing missing, «Saltaste as páginas 18–23»).
    func testUnnumberedPagesOfATableNeverGiveAFirmWarning() {
        let everything: SkippedPages.SamePage = { _, _, _, _ in true }
        func singles(_ read: (Int) -> [Int], missing: Int? = nil) -> [C] {
            [C(id: "capa", spread: false, cover: true, numbers: [[]])] + (1...30).filter { $0 != missing }.map { C(id: "s\($0)", spread: false, numbers: [read($0)]) }
        }
        func spreads(_ read: (Int) -> [[Int]], missing: Int? = nil) -> [C] {
            [C(id: "capa", spread: false, cover: true, numbers: [[]])]
                + stride(from: 2, through: 40, by: 2).filter { $0 != missing }.map { C(id: "d\($0)", spread: true, numbers: read($0)) }
        }
        let cases: [(String, [C], [C], Set<Int>)] = [
            ("p. 20 unread", singles({ $0 == 20 ? [] : [$0] + figures($0) }), singles({ $0 == 20 ? [] : [$0] + figures($0) }, missing: 21), [21]),
            ("pp. 18–23 unread", singles({ (18...23).contains($0) ? [] : [$0] + figures($0) }),
             singles({ (18...23).contains($0) ? [] : [$0] + figures($0) }, missing: 25), [25]),
            ("pp. 18–23 an index", singles({ (18...23).contains($0) ? [$0, 501, 502, 503] : [$0] + figures($0) }),
             singles({ (18...23).contains($0) ? [$0, 501, 502, 503] : [$0] + figures($0) }, missing: 25), [25]),
            ("20|21 unread", spreads({ $0 == 20 ? [[], []] : [[$0] + figures($0), [$0 + 1] + figures($0 + 1)] }),
             spreads({ $0 == 20 ? [[], []] : [[$0] + figures($0), [$0 + 1] + figures($0 + 1)] }, missing: 24), [24, 25]),
        ]
        for (name, ok, gap, missing) in cases {
            XCTAssertTrue(warnings(ok, pictures: everything).allSatisfy(\.tentative), "\(name): \(warnings(ok, pictures: everything))")
            let told = warnings(gap, pictures: everything)
            XCTAssertTrue(told.contains { !missing.isDisjoint(with: Set($0.pages)) }, "\(name), missing: \(told)")
            XCTAssertTrue(told.allSatisfy { $0.tentative || !missing.isDisjoint(with: Set($0.pages)) }, "\(name), missing: \(told)")
        }
    }

    /// A page taken again out of order with nothing read on it (p. 12 after p. 19), the pictures telling the truth:
    /// the next page reads one behind, and a page missing right after is told.
    func testAGapAfterAPageTakenAgainOutOfOrderWithNothingReadIsTold() {
        let truthful: SkippedPages.SamePage = { a, _, b, _ in
            a.replacingOccurrences(of: "-de-novo", with: "") == b.replacingOccurrences(of: "-de-novo", with: "")
        }
        func book(missing: Bool) -> [C] {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
            for p in 1...30 where !(missing && p == 21) {
                cs.append(C(id: "s\(p)", spread: false, numbers: [[p] + figures(p)]))
                if p == 19 { cs.append(C(id: "s12-de-novo", spread: false, numbers: [[]])) }
            }
            return cs
        }
        XCTAssertEqual(warnings(book(missing: false), pictures: truthful), [])
        XCTAssertEqual(warnings(book(missing: true), pictures: truthful).map(\.pages), [21...21])
    }

    /// Pages 20 and 21 with no number read, then page 20 taken again and read: nothing told firmly where nothing is
    /// missing, and a missing page 23 told without a firm warning about pages that are there; in open books too.
    func testAnUnreadPageTakenAgainAndReadIsNotDiscounted() {
        let truthful: SkippedPages.SamePage = { a, i, b, j in
            i == j && a.components(separatedBy: "-de-novo")[0] == b.components(separatedBy: "-de-novo")[0]
        }
        let everything: SkippedPages.SamePage = { _, _, _, _ in true }
        func singles(again: [Int], missing: Int?) -> [C] {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
            for p in 1...30 where p != missing {
                cs.append(C(id: "s\(p)", spread: false, numbers: [[20, 21].contains(p) ? [] : [p] + figures(p)]))
                if p == 21 { cs.append(C(id: "s20-de-novo", spread: false, numbers: [again])) }
            }
            return cs
        }
        func spreads(missing: Int?) -> [C] {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
            for p in stride(from: 2, through: 40, by: 2) where p != missing {
                cs.append(C(id: "d\(p)", spread: true, numbers: [20, 22].contains(p) ? [[], []] : [[p] + figures(p), [p + 1] + figures(p + 1)]))
                if p == 22 { cs.append(C(id: "d20-de-novo", spread: true, numbers: [[20] + figures(20), [21] + figures(21)])) }
            }
            return cs
        }
        for (name, ok, gap, missing) in [("read", singles(again: [20] + figures(20), missing: nil), singles(again: [20] + figures(20), missing: 23), Set([23])),
                                         ("only its number", singles(again: [20], missing: nil), singles(again: [20], missing: 23), Set([23])),
                                         ("open books", spreads(missing: nil), spreads(missing: 26), Set([26, 27]))] {
            for (pictures, same) in [("truthful", truthful), ("everything the same", everything)] {
                let none = warnings(ok, pictures: same), told = warnings(gap, pictures: same)
                XCTAssertTrue(none.allSatisfy(\.tentative), "\(name), \(pictures): \(none)")
                XCTAssertTrue(told.contains { !missing.isDisjoint(with: Set($0.pages)) }, "\(name), \(pictures), missing: \(told)")
                XCTAssertTrue(told.allSatisfy { $0.tentative || !missing.isDisjoint(with: Set($0.pages)) }, "\(name), \(pictures), missing: \(told)")
            }
        }
    }

    /// Pages 20 and 21 with no number read, then taken again and read, both or only p. 21, or p. 20 taken again
    /// unread: a gap after them is told, and nothing firm where nothing is missing; with pictures that tell the truth,
    /// and with pictures that never know.
    func testUnreadPagesTakenAgainAnchorTheNumbering() {
        let truthful: SkippedPages.SamePage = { a, i, b, j in
            i == j && a.components(separatedBy: "-de-novo")[0] == b.components(separatedBy: "-de-novo")[0]
        }
        let blind: SkippedPages.SamePage = { _, _, _, _ in nil }
        func book(unread: Set<Int>, again: [(page: Int, read: [Int])], after: Int, missing: Set<Int>) -> [C] {
            var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
            var k = 0
            for p in 1...30 {
                if !missing.contains(p) { cs.append(C(id: "s\(p)", spread: false, numbers: [unread.contains(p) ? [] : [p] + figures(p)])) }
                if p == after { for a in again { k += 1; cs.append(C(id: "s\(a.page)-de-novo\(k)", spread: false, numbers: [a.read])) } }
            }
            return cs
        }
        let cases: [(String, Set<Int>, [(page: Int, read: [Int])], Int, Set<Int>, Bool)] = [
            ("both again", [20, 21], [(20, [20] + figures(20)), (21, [21] + figures(21))], 21, [23], true),
            ("both again, 22 missing", [20, 21], [(20, [20] + figures(20)), (21, [21] + figures(21))], 21, [22], true),
            ("both again, 23 and 24 missing", [20, 21], [(20, [20] + figures(20)), (21, [21] + figures(21))], 21, [23, 24], true),
            ("only 21 again", [20, 21], [(21, [21] + figures(21))], 21, [23], true),
            ("20, 21 and 22 unread, 21 again", [20, 21, 22], [(21, [21] + figures(21))], 22, [24], true),
            ("20 again misread as 21", [20, 21], [(20, [21])], 21, [23], true),
            ("20 again unread", [20, 21], [(20, [])], 21, [22], false),
        ]
        for (name, unread, again, after, missing, blindToo) in cases {
            for (kind, same) in [("truthful", truthful), ("blind", blind)] where kind == "truthful" || blindToo {
                let none = warnings(book(unread: unread, again: again, after: after, missing: []), pictures: same)
                let told = warnings(book(unread: unread, again: again, after: after, missing: missing), pictures: same)
                XCTAssertTrue(none.allSatisfy(\.tentative), "\(name), \(kind): \(none)")
                XCTAssertTrue(told.contains { !missing.isDisjoint(with: Set($0.pages)) }, "\(name), \(kind), missing: \(told)")
                XCTAssertTrue(told.allSatisfy { $0.tentative || Set($0.pages).isSubset(of: missing) || !$0.exact }, "\(name), \(kind), missing: \(told)")
            }
        }
    }
}
