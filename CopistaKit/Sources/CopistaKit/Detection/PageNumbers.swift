import CoreGraphics
import Foundation
import Vision

/// The page numbers printed on the pages, read right after each picture to check that no page was skipped (two leaves
/// turned at once: the Cartilha do Lavrador n.º 1 lost pp. 4–5, and «O Lavrador na Grande-Alemanha» pp. 30–31, and
/// nobody saw it until the text was read). It checks the input; the text of the page is not kept, only the
/// numbers: every one read, in `PageRecord.printedCandidates`, and the one `SkippedPages` chose, in `printedNumber`.
public enum PrintedNumbers {
    /// The numbers standing alone in the top and the bottom bands of a page, where page numbers are printed, most
    /// confident first; up to three digits (a year in a running head is not a page number). Each band is read on its
    /// own: on the whole page Vision misses most of the small numbers of the Lavrador (8 of 74
    /// pages read whole, 52 by bands). Two heights, 15 % and 20 %: Vision reads the 6 of the Cartilha n.º 1 as a 9 in
    /// one and as a 6 in the other; `SkippedPages` takes the one that fits. About 0.2 s a page.
    public static func read(_ page: CGImage) -> [Int] {
        let h = page.height, w = page.width
        var found: [(number: Int, confidence: Float)] = []
        var bands: [CGRect] = []
        for percent in [15, 20] {
            let band = max(1, h * percent / 100)
            bands += [CGRect(x: 0, y: 0, width: w, height: band), CGRect(x: 0, y: h - band, width: w, height: band)]
        }
        for rect in bands {
            guard let crop = page.cropping(to: rect) else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: crop).perform([request])
            for observation in request.results ?? [] {
                guard let best = observation.topCandidates(1).first else { continue }
                let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                guard (1...3).contains(text.count), text.allSatisfy(\.isASCII), let n = Int(text), n > 0,
                      best.confidence >= 0.5 else { continue }
                found.append((n, best.confidence))
            }
        }
        var seen = Set<Int>()
        return found.sorted { $0.confidence > $1.confidence }.map(\.number).filter { seen.insert($0).inserted }
    }

    /// The numbers of a page file (nil when it cannot be read).
    public static func read(fileAt url: URL) -> [Int] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return read(image)
    }
}

/// Whether pages were skipped between two pictures, from the numbers printed on the pages (`PrintedNumbers`).
///
/// Every page has a place in the book, in the order of its pictures, and, once the book's numbering is known, an
/// expected number: that of the last page whose number was known (the anchor), plus the pages since. The numbering is
/// known only from the numbers read, never assumed: both pages of an open book that agree, or a number on one page
/// that the next picture confirms; and nothing ahead of it warns until a second picture has confirmed it (a table of
/// contents read before the pages, a cover numbered as p. 1, a title page photographed alone, a scan begun at p. 7:
/// each gave false warnings when p. 1 was assumed on the first right-hand page). So the
/// pages skipped before the first numbers that can be read are not told (the Cartilha n.º 1 lost pp. 4–5 there, with
/// pp. 1–3 unread). Pages with no number (a title page, a chapter's first page, a plate) count by their place.
///
/// A picture whose numbers are ahead of the expected ones by a whole number of leaves (an even number of pages, for
/// an open book; up to four leaves) says that pages were skipped. When the pages since the anchor were all read, the
/// skipped ones are known («Saltaste as páginas 30 e 31»); when some pictures between were not read, only how many,
/// and between which numbers («Faltam 2 páginas entre a 11 e a 16»): the skipped leaf may be before or after them. A
/// number ahead on one page only is told only when the next picture confirms it (Vision read a 6 as an 8 and a 13 as
/// a 19).
///
/// What is not a skip:
/// - a picture whose numbers are all at or before the furthest page reached is a page taken again: the numbering
///   stays where it was, and an open book taken again, both its numbers read, takes no place (going back from 14|15 to
///   12|13 and then on to 16|17 warned «14 e 15» in 15 to 23 places of each real book); nor does a
///   page photographed alone again, when its number lies within two leaves of the furthest page (further back it may
///   be a chapter's number or 41 misread as 4, and the page keeps its place);
/// - numbers behind the expected ones but past the furthest page (an unnumbered plate on a leaf of its own, front
///   matter numbered in roman figures) and jumps of more than four leaves (a scan begun elsewhere in the book) are
///   learned without a word, from both pages agreeing or from the next picture;
/// - a misread number that does not fit (Vision read 41 as 4, 66 as 99);
/// - a page with many numbers (an index) or with numbered columns (two numbers in a row), which is not read at all;
/// - covers: a picture marked as one, or a picture of one page with no number after open books.
public enum SkippedPages {
    public struct Capture: Equatable, Sendable {
        public var id: String
        /// An open book (two pages: left, right).
        public var spread: Bool
        /// Marked as the front or the back cover.
        public var cover: Bool
        /// The numbers read on each of its pages, in the order of the pages, most likely first.
        public var numbers: [[Int]]

        public init(id: String, spread: Bool, cover: Bool = false, numbers: [[Int]]) {
            self.id = id
            self.spread = spread
            self.cover = cover
            self.numbers = numbers
        }
    }

    public struct Skip: Equatable, Sendable {
        /// The first picture after the missing pages that tells them (when pictures between were not read, the gap
        /// may lie before one of those).
        public let captureID: String
        /// The picture at which it is told: the same, or the next one, which confirms a number read on one page only.
        public let toldAt: String
        /// Where the missing pages are: those pages (when `exact`), or the numbers among which they are.
        public let pages: ClosedRange<Int>
        /// How many pages are missing.
        public let count: Int
        /// Whether `pages` are the missing pages themselves.
        public var exact: Bool { count == pages.count }
        /// «May be missing, check»: told from the usual numbering after a cover (`afterCover`), or after a page that
        /// may have been one taken again, which the pictures could not tell.
        public let tentative: Bool
        /// The cover rule's warning: tentative, from p. 1 (a warning after a page taken again starts after a number).
        public var afterCover: Bool { tentative && pages.lowerBound == 1 }

        public init(captureID: String, toldAt: String? = nil, pages: ClosedRange<Int>, count: Int? = nil,
                    tentative: Bool = false) {
            self.captureID = captureID
            self.toldAt = toldAt ?? captureID
            self.pages = pages
            self.count = count ?? pages.count
            self.tentative = tentative
        }
    }

    /// Leaves skipped at most for a warning: beyond, the pictures are taken to start elsewhere in the book.
    public static let mostLeaves = 4

    /// Whether a page of one capture shows the same page as a page of an earlier one, from their pictures: true,
    /// false, or nil when the pictures cannot tell (`PageMatch.samePage`). Captures by id, pages by index.
    public typealias SamePage = (_ capture: String, _ page: Int, _ earlier: String, _ earlierPage: Int) -> Bool?

    /// Every skip in the book, at the picture where it is told.
    public static func skips(in captures: [Capture], samePage: SamePage? = nil) -> [Skip] {
        walk(captures, samePage: samePage).skips
    }

    /// The number printed on each page of each capture, as far as the walk could tell: the one that fits the book's
    /// numbering, or the only one read; nil when none was read or none fits. What a capture keeps.
    public static func pageNumbers(in captures: [Capture], samePage: SamePage? = nil) -> [String: [Int?]] {
        walk(captures, samePage: samePage).numbers
    }

    /// The numbers of a page that can be page numbers: none from a page with more than three numbers standing alone
    /// (an index; the journal's «Indice alphabetico» warned at 4 of 186 places).
    static func usable(_ numbers: [Int]) -> [Int] { numbers.count <= 3 ? numbers : [] }

    /// Whether both pages of an open book show two numbers in a row: numbered columns, not pages. (One page alone may:
    /// Vision read 41 and 40 on p. 41 of the Cartilha.)
    static func columns(_ pages: [[Int]]) -> Bool {
        pages.count == 2 && pages.allSatisfy { page in
            let sorted = page.sorted()
            return zip(sorted, sorted.dropFirst()).contains { $1 - $0 == 1 }
        }
    }

    /// The last page whose number is known: that number, at that place.
    struct Anchor {
        var number: Int
        var place: Int
        /// Confirmed by two pictures in a row: only then does anything ahead of it warn (a table of contents, read
        /// before the pages, could set the numbering by chance).
        var sure: Bool
    }

    static func walk(_ captures: [Capture], samePage: SamePage? = nil) -> (skips: [Skip], numbers: [String: [Int?]]) {
        var out: [Skip] = []
        var chosen: [String: [Int?]] = [:]
        var place = 0
        var anchor: Anchor?
        var furthest = 0
        var sawSpread = false
        /// A skip seen on one page only, waiting for the next picture: how far ahead, and what it would tell.
        var pendingSkip: (ahead: Int, capture: String, pages: ClosedRange<Int>, count: Int, tentative: Bool)?
        /// Each page photographed that took a place, at its place: what a page that reads a number behind is compared
        /// with (the page at that number's place), to tell a page taken again from a stray number (`samePage`).
        var placed: [Int: (capture: String, page: Int)] = [:]
        /// The pages that read each number, as first photographed: a page taken again reads what it read the first time,
        /// a stray number too (a plate of the Lavrador reads «19», and so did it again).
        var readers: [Int: [(capture: String, page: Int)]] = [:]
        /// The last picture that took a place, for one with no number taken again.
        var previous: Capture?
        /// The last two pictures that took a place: pages other than one taken again now, which the pictures must not
        /// also take for it (`alike`).
        var lastPlaced: [Capture] = []
        /// The pages that read no number and took a place since the numbering was last found (see 4b), and those
        /// pictures with the place of their first page.
        var unnumbered = 0
        var unnumberedPictures: [(capture: Capture, place: Int)] = []
        /// Pictures that must still come out as expected before a warning is told firmly again: after a page with no
        /// number left in doubt (it took no place, and may have been a page of its own), the next picture as expected
        /// may be a page taken again, and the gap it hides shows only after (pp. 20
        /// and 21 unread, then p. 20 taken again and read, gave a firm «Saltaste a página 21» with nothing missing).
        var lingering = 0
        /// A page read far behind was taken for a page taken again, and its picture could not tell: until the numbering
        /// is found again, what follows is told tentatively (a real gap must
        /// never go silent, and with no picture to tell, it is said as «may be missing»).
        var doubt = false
        /// A numbering seen on one page only (number minus place), waiting for the next picture; and that picture, and
        /// the number of its first page.
        var pendingOffset: Int?
        var pendingAt: (capture: String, first: Int)?
        /// The cover rule (below): the picture the numbering was first learned on, its first page's number and place.
        var origin: (capture: String, number: Int, place: Int)?
        var coverRuleDone = false
        // The cover rule, apart from the rest and tentative (a real case: the Cartilha n.º 1 lost pp. 4–5, and
        // nothing before them can be read). When the first picture is one page with no number, a cover, and then open
        // books follow, p. 1 is usually on the right of the first of them. When the numbering is first confirmed, if
        // its first page comes later than the pictures since the cover allow, by whole leaves, the warning says that a
        // leaf may be missing between the cover and that page, to be checked. A booklet whose cover is p. 1 is not
        // warned: the missing pages would have to begin at p. 0.
        let firstSpread = captures.firstIndex(where: \.spread)
        // The cover the only picture of one page before the open books begin (otherwise a cover, p. 1
        // alone, 2|3 unread and 4|5 warned «entre a capa e a página 4»).
        let coverFirst = captures.first.map { !$0.spread && $0.numbers.allSatisfy { usable($0).isEmpty } } ?? false
            && firstSpread == 1
        /// A picture of one page after the open books began, before the numbering was confirmed: the rule stays silent.
        var singleSince = false
        let pageOne = firstSpread.map { k in captures[..<k].reduce(0) { $0 + $1.numbers.count } + 1 }
        var byID: [String: Capture] = [:]
        for c in captures where byID[c.id] == nil { byID[c.id] = c }
        /// Whether the numbers read on a page agree with those read on an earlier one, for «the same page»: the same
        /// numbers, all of them; nil when either page read none. Different pages of one ruled table can look alike to
        /// the pictures, and their figures differ (with only one or two numbers read,
        /// a stray 12 on a table page still gave a firm «Saltaste a página 20»): the pictures saying «the same» then
        /// leave it in doubt, never «the same». A page taken again and read a little differently is in doubt too: what
        /// follows it is told tentatively.
        func numbersAgree(_ numbers: [Int], _ earlier: (capture: String, page: Int)) -> Bool? {
            guard let c = byID[earlier.capture], earlier.page < c.numbers.count else { return nil }
            let a = Set(numbers), b = Set(c.numbers[earlier.page])
            guard !a.isEmpty, !b.isEmpty else { return nil }
            return a == b
        }
        /// The pictures and the numbers together: true only when the pictures recognise the page and the numbers do not
        /// disagree; nil when the pictures cannot tell, or recognise it and the numbers disagree.
        ///
        /// And the pictures must tell this page from a page it surely is not: the last picture that took a place (or the
        /// one before, when that is the page compared with). Two pages of a ruled table look alike to the pictures
        /// (0.52 to 0.74 against 0.87 to 0.98 for one page photographed again, in twelve tables), and
        /// then any page of it is «the same» as the next: «the same» says nothing, and it is doubt.
        func alike(_ capture: Capture, _ i: Int, _ earlier: (capture: String, page: Int)) -> Bool? {
            guard let samePage else { return nil }
            let pictures = samePage(capture.id, i, earlier.capture, earlier.page)
            guard pictures == true else { return pictures }
            if numbersAgree(capture.numbers[i], earlier) == false { return nil }
            return telling(capture, i, earlier) ? true : nil
        }
        /// Whether the pictures tell this page from the last picture that took a place (see `alike`).
        func telling(_ capture: Capture, _ i: Int, _ earlier: (capture: String, page: Int)) -> Bool {
            guard let samePage, let other = lastPlaced.last(where: { $0.id != earlier.capture && $0.id != capture.id }) else { return true }
            return !other.numbers.indices.contains { samePage(capture.id, i, other.id, $0) == true }
        }
        for capture in captures {
            let n = capture.numbers.count
            var advance = n
            defer {
                if !coverRuleDone, anchor?.sure == true {
                    coverRuleDone = true
                    // Confirmed by a picture with one number a page (a table of contents, several numbers a page,
                    // confirms nothing here).
                    let plain = capture.numbers.map(usable).allSatisfy { $0.count <= 1 }
                    if coverFirst, plain, !singleSince, let one = pageOne, let o = origin, o.place >= one - 1 {
                        // The number the first page read would have, counting from p. 1 on the first right-hand page.
                        let usual = o.place - one + 1
                        let ahead = o.number - usual
                        let leaves = captures.first { $0.id == o.capture }?.spread ?? true
                        if ahead > 0, ahead <= 2 * mostLeaves, !leaves || ahead % 2 == 0, o.number - ahead >= 1 {
                            // Where, between the cover and that page, nothing tells: the whole stretch, and how many.
                            out.append(Skip(captureID: o.capture, toldAt: capture.id, pages: 1...(o.number - 1),
                                            count: ahead, tentative: true))
                        }
                    }
                }
                chosen[capture.id] = capture.numbers.enumerated().map { i, numbers in
                    let expected = anchor.map { $0.number + (place + i - $0.place) }
                    if advance > 0, placed[place + i] == nil { placed[place + i] = (capture.id, i) }
                    if advance > 0 { for number in Set(numbers) { readers[number, default: []].append((capture.id, i)) } }
                    return numbers.first { $0 == expected } ?? (numbers.count == 1 ? numbers[0] : nil)
                }
                if advance > 0, !capture.cover { previous = capture; lastPlaced = Array((lastPlaced + [capture]).suffix(2)) }
                place += advance
                if capture.spread { sawSpread = true }
            }
            if !capture.spread && sawSpread && !coverRuleDone { singleSince = true }
            if capture.cover || (!capture.spread && sawSpread && capture.numbers.allSatisfy(\.isEmpty)) {
                if !capture.cover { unnumbered += n; unnumberedPictures.append((capture, place)) }
                continue
            }
            let pages = columns(capture.numbers) ? [[], []] : capture.numbers.map(usable)
            let read = pages.flatMap { $0 }
            /// A page taken again whose number was misread or not read, recognised by the pictures among the earlier
            /// pages that read one of the numbers it read (a figure, a number in the margin read with its neighbours as
            /// numbered columns: otherwise a gap after such a page goes silent). true: the
            /// same page; nil: recognised, but the numbers read differ (doubt); false: none recognised.
            func seenBefore() -> Bool? {
                guard samePage != nil else { return false }
                var unsure = false
                for (i, numbers) in capture.numbers.enumerated() where numbers.count <= 3 {
                    for number in Set(numbers) {
                        // Only a page the pictures recognise, and tell from the last picture: a shared figure alone,
                        // on pages the pictures cannot tell apart (a ruled table), says nothing.
                        for h in readers[number] ?? [] where h.capture != capture.id {
                            guard samePage?(capture.id, i, h.capture, h.page) == true, telling(capture, i, h) else { continue }
                            if numbersAgree(numbers, h) == false { unsure = true } else { return true }
                        }
                    }
                }
                return unsure ? nil : false
            }
            guard !read.isEmpty else {
                // No number: a picture of the pages just taken, again, takes no place, when the pictures tell it
                // (otherwise p. 10 again, unread, can hide a missing p. 12); nor one the pictures
                // recognise among the pages that read the numbers it read, which were set aside (numbered columns).
                if let samePage, anchor?.sure == true {
                    if let last = previous, last.numbers.count == n,
                       (0..<n).allSatisfy({ samePage(capture.id, $0, last.id, $0) == true }) {
                        advance = 0
                        // With no number on this page to confirm it, the pictures alone decide, and they decide only when
                        // they tell this page from the one before that (`telling`): pages of a ruled table look alike, and
                        // a page of it with no number read took no place, and a firm «Saltaste a página 20» followed
                        // where nothing was missing. Then it is doubt: no place, and
                        // what follows is told tentatively.
                        if !(0..<n).allSatisfy({ telling(capture, $0, (last.id, $0)) }) { doubt = true; lingering = 2 }
                    } else {
                        switch seenBefore() {
                        case true?: advance = 0
                        case nil: advance = 0; doubt = true
                        default:
                            // Or one of the pages without number since the numbering was found, taken again with nothing
                            // read on it either (pp. 20 and 21 unread, p. 20 taken again unread: otherwise the gap
                            // after it goes silent).
                            let again = unnumberedPictures.contains { u in
                                u.capture.numbers.count == n && (0..<n).allSatisfy { i in
                                    samePage(capture.id, i, u.capture.id, i) == true && telling(capture, i, (u.capture.id, i))
                                }
                            }
                            if again { advance = 0 }
                        }
                    }
                }
                if advance > 0 { unnumbered += advance; unnumberedPictures.append((capture, place)) }
                continue
            }
            /// The anchor at this picture's last page, its numbers `ahead` of those expected.
            func anchored(_ ahead: Int, from a: Anchor) -> Anchor {
                Anchor(number: a.number + (place + n - 1 - a.place) + ahead, place: place + n - 1, sure: ahead == 0)
            }
            func settle(_ new: Anchor) {
                anchor = new
                furthest = max(furthest, new.number)
                pendingOffset = nil
                pendingAt = nil
                doubt = false
                unnumbered = 0
                unnumberedPictures = []
            }
            func awaitNext(_ offset: Int?) {
                pendingOffset = offset
                pendingAt = offset.map { (capture.id, place + $0) }
            }
            // Both pages of an open book telling the same numbering (number minus place).
            let offsets = pages.enumerated().map { i, numbers in numbers.map { $0 - (place + i) } }
            let agreed: Int? = capture.spread && offsets.count == 2 ? offsets[0].first { offsets[1].contains($0) } : nil

            guard var a = anchor else {
                // Nothing known yet: both pages agreeing, or the same numbering on the next picture.
                let all = offsets.flatMap { $0 }
                if let o = agreed ?? pendingOffset.flatMap({ p in all.contains(p) ? p : nil }) {
                    origin = pendingAt.flatMap { p in pendingOffset == o ? (p.capture, p.first, p.first - o) : nil }
                        ?? (capture.id, place + o, place)
                    settle(Anchor(number: place + n - 1 + o, place: place + n - 1, sure: false))
                } else {
                    awaitNext(all.first)
                }
                continue
            }
            // After a page taken for one photographed again that its picture could not tell, an open book an odd
            // number of pages ahead says that page had a place of its own (a loose leaf with a stray number).
            if doubt, capture.spread {
                let raw = (agreed.map { [$0] } ?? offsets.flatMap { $0 }).map { $0 - (a.number - a.place) }
                if !raw.isEmpty, raw.allSatisfy({ $0 % 2 != 0 }) { a.number += 1 }
            }
            // How far ahead of the expected numbers each number read is.
            let base = a.number - a.place
            let aheads = offsets.map { $0.map { $0 - base } }
            let all = aheads.flatMap { $0 }
            let strong: Int? = agreed.map { $0 - base }

            // 1. As expected (a misread on the other page, if any, does not count).
            if all.contains(0), strong == nil || strong == 0 {
                pendingSkip = nil
                settle(anchored(0, from: a))
                lingering = max(0, lingering - 1)
                continue
            }
            // 2. A skip seen on one page of the picture before, confirmed now.
            if let p = pendingSkip, all.contains(p.ahead), strong == nil || strong == p.ahead {
                out.append(Skip(captureID: p.capture, toldAt: capture.id, pages: p.pages, count: p.count, tentative: p.tentative))
                pendingSkip = nil
                settle(anchored(p.ahead, from: a))
                anchor?.sure = true  // two pictures tell it
                continue
            }
            // 3. A page taken again: at or before the furthest page reached, by the numbers both pages agree on, or else
            // by every number read.
            func isSkip(_ d: Int) -> Bool { d > 0 && d <= 2 * mostLeaves && (!capture.spread || d % 2 == 0) }
            if a.sure {
                if let o = agreed, place + n - 1 + o <= furthest {
                    // Both pages read: surely the same open book again, which takes no place.
                    advance = 0
                    continue
                }
                // The numbers behind (a page may also show a stray number ahead: c0012 of the Cartilha n.º 1 read 22
                // and 65), when none tells a skip.
                let behind = pages.map { $0.filter { $0 <= furthest } }
                if agreed == nil, behind.contains(where: { !$0.isEmpty }), !(strong.map { [$0] } ?? all).contains(where: isSkip) {
                    // A page photographed again, or a stray number (a chapter's, 41 read as 4)? The pictures tell:
                    // this page against the one that holds the number. The same page takes no place (after p. 8
                    // again, a missing p. 12 went untold); another page keeps its place and confirms nothing (a stray
                    // number gave «Saltaste a página 10»). When the pictures cannot tell, it takes no place, and what
                    // follows is told tentatively, unless it is one page within two leaves of the furthest, which is
                    // surely the same page.
                    // Compared with the page at that number's place, and with the pages that read it: the same as any
                    // of them is a page taken again; when none can be told, nothing is known; when none was
                    // photographed, it is no page taken again.
                    var same: Bool?
                    if let samePage {
                        var answers: [Bool?] = []
                        look: for (i, numbers) in behind.enumerated() {
                            for number in numbers {
                                let earlier = (placed[number - base].map { [$0] } ?? []) + (readers[number] ?? [])
                                for h in earlier where h.capture != capture.id {
                                    let answer = alike(capture, i, h)
                                    answers.append(answer)
                                    if answer == true { break look }
                                }
                            }
                        }
                        // A number misread by one (12 read as 13, where otherwise a gap after it goes
                        // silent): the pages beside the one of that number count too, but only when the pictures
                        // recognise one of them.
                        if !answers.contains(true) {
                            near: for (i, numbers) in behind.enumerated() {
                                for number in numbers {
                                    for d in [-1, 1] {
                                        guard let h = placed[number - base + d], h.capture != capture.id,
                                              samePage(capture.id, i, h.capture, h.page) == true else { continue }
                                        answers.append(alike(capture, i, h))
                                        break near
                                    }
                                }
                            }
                        }
                        same = answers.contains(true) ? true : answers.contains { $0 == nil } ? nil : false
                    }
                    switch same {
                    case true?:
                        advance = 0
                    case false? where !capture.spread && sawSpread:
                        // One page alone among open books, not one taken again: a loose leaf, with a place of its own
                        // or none; the next open book tells which.
                        advance = 0
                        doubt = true
                    case false?:
                        // Another page, its number stray: it has its place, and the numbering goes on past it. «Another
                        // page» is said only well below every page taken again that was measured (turned 3°, 6 % larger
                        // or smaller, cut again around a glass: `PageMatch.otherPageAt`); a page the pictures half
                        // recognise is `nil`, below, and what follows it is told tentatively, never left silent.
                        anchor = Anchor(number: a.number + (place + n - 1 - a.place), place: place + n - 1, sure: a.sure)
                    case nil:
                        advance = 0
                        if capture.spread || !behind.joined().allSatisfy({ $0 > furthest - 4 }) { doubt = true }
                    }
                    continue
                }
                // 3b. Numbers that fit nowhere, one of them read before on a page the pictures recognise: that page
                // taken again, its number misread or not read.
                switch seenBefore() {
                case true?:
                    advance = 0
                    continue
                case nil:
                    advance = 0
                    doubt = true
                    continue
                default:
                    break
                }
            }
            // 4b. Behind by exactly the pages that read no number and took a place since the numbering was last found:
            // they took none after all (a plate on a leaf of its own, outside the numbering; a page taken again out of
            // order with nothing read on it, where a gap right after would go silent). The
            // numbering stays sure, so that a gap right after is told.
            // But first, this page may be one of them, taken again and read now (pp. 20
            // and 21 unread, p. 20 taken again and read: they were discounted, and «Saltaste a página 21» followed).
            // Behind by one to as many pages as those: the pictures are asked about each of them. Recognised, with the
            // number of its place, it is that page again: it takes no place, and the numbering is anchored at it, the
            // pages without number before it accounted for, those after it still to be (pp. 20 and 21 unread and both
            // taken again and read, where a gap after them went silent; or only p. 21 taken
            // again). Recognised with another number (misread), or not told by the pictures where its number fits, it is
            // taken for that page again all the same, and what follows is told tentatively. Not recognised by the pictures
            // at all, and behind by all of them: they took no place after all (discounted, as said above).
            if a.sure, unnumbered > 0,
               let k = (1...unnumbered).first(where: { all.contains(-$0) && (strong == nil || strong == -$0) }) {
                /// The unnumbered pages, each with its place and the number its place has.
                let candidates = unnumberedPictures.flatMap { u in
                    u.capture.numbers.indices.map { j in (u: u, j: j, at: u.place + j, number: a.number + (u.place + j - a.place)) }
                }
                var hit: (at: Int, misread: Bool)?, unsure = false
                if samePage != nil {
                    look: for c in candidates {
                        for i in 0..<n {
                            let pictures = samePage?(capture.id, i, c.u.capture.id, c.j)
                            if pictures == true, telling(capture, i, (c.u.capture.id, c.j)) {
                                hit = (c.at, !pages[i].contains(c.number))
                                if hit?.misread == false { break look }
                            } else if pictures != false, pages[i].contains(c.number) {
                                unsure = true
                            }
                        }
                    }
                }
                // The pictures cannot tell, and the pages without number cannot all have taken no place (behind by fewer
                // than they are): the page its number fits, in doubt.
                if hit == nil, unsure, k < unnumbered, let fit = candidates.first(where: { c in pages.contains { $0.contains(c.number) } }) {
                    hit = (fit.at, true)
                }
                if let hit {
                    advance = 0
                    let at = hit.at
                    anchor = Anchor(number: a.number + (at - a.place), place: at, sure: a.sure)
                    furthest = max(furthest, a.number + (at - a.place))
                    unnumberedPictures = unnumberedPictures.filter { $0.place + $0.capture.numbers.count - 1 > at }
                    unnumbered = unnumberedPictures.reduce(0) { $0 + $1.place + $1.capture.numbers.count - max($1.place, at + 1) }
                    if hit.misread { lingering = 2 }
                    continue
                }
                if k == unnumbered {
                    pendingSkip = nil
                    settle(Anchor(number: a.number + (place + n - 1 - a.place) - unnumbered, place: place + n - 1, sure: true))
                    if unsure { lingering = 2 }
                    continue
                }
            }
            // 4. Ahead by whole leaves.
            if let d = (strong.map { [$0] } ?? all).filter(isSkip).min() {
                // From the page after the anchor to the page before this picture's first page.
                var first = a.number + (place - a.place) + d, at = capture.id
                // A picture before, read on one page only, already showed this numbering: the gap is before it.
                if let p = pendingAt, pendingOffset == base + d { first = p.first; at = p.capture }
                // The pages between must hold the missing ones (a gap «between 1 and 3» of two pages says the numbering
                // was not what it seemed).
                let between = (a.number + 1)...max(a.number + 1, first - 1)
                if a.sure, first - 1 - a.number >= d {
                    // Both pages agreeing, each with one number only: told now. Otherwise (one page, or pages with
                    // several numbers, as in a table of contents) when the next picture confirms it.
                    if strong == d, pages.allSatisfy({ $0.count == 1 }) {
                        out.append(Skip(captureID: at, toldAt: capture.id, pages: between, count: d, tentative: doubt || lingering > 0))
                        pendingSkip = nil
                        settle(anchored(d, from: a))
                    } else {
                        pendingSkip = (d, capture.id, between, d, doubt || lingering > 0)
                    }
                    continue
                }
                // A numbering not yet confirmed by two pictures is learned again, as below.
            }
            // 5. Anything else (behind but past the furthest page, a jump of more than four leaves): learned when both
            // pages agree, or when the next picture tells the same.
            let absolute = offsets.flatMap { $0 }
            if let o = agreed ?? pendingOffset.flatMap({ p in absolute.contains(p) ? p : nil }) {
                pendingSkip = nil
                if !coverRuleDone { origin = (capture.id, place + o, place) }
                settle(Anchor(number: place + n - 1 + o, place: place + n - 1, sure: false))
            } else {
                awaitNext(absolute.first)
            }
        }
        return (out, chosen)
    }

    /// The skip told at the last picture, if there is one.
    public static func skipBeforeLast(in captures: [Capture], samePage: SamePage? = nil) -> Skip? {
        guard let last = captures.last else { return nil }
        return skips(in: captures, samePage: samePage).last { $0.toldAt == last.id }
    }
}

extension SkippedPages.Capture {
    /// The captures of a book in reading order (covers first and last, as the pages are ordered), with the numbers
    /// kept in its records; `reading` gives, for a capture, numbers read just now in place of the kept ones. A cover is
    /// one by its role in the book: marked, or assumed from its place (`BookManifest.assumedCovers`), as the strip and
    /// the export have it.
    public static func of(_ manifest: BookManifest, reading: [String: [[Int]]] = [:]) -> [SkippedPages.Capture] {
        var captures: [(record: CaptureRecord, role: PageRole)] = []
        for entry in manifest.orderedPages where captures.last?.record.id != entry.capture.id {
            captures.append((entry.capture, entry.role))
        }
        return captures.map { c, role in
            let numbers = reading[c.id] ?? c.pages.map { page in
                page.printedCandidates ?? page.printedNumber.flatMap(Int.init).map { [$0] } ?? []
            }
            return SkippedPages.Capture(id: c.id, spread: c.pages.count == 2, cover: role != .page, numbers: numbers)
        }
    }
}

extension SkippedPages {
    /// What the app does after each picture: the numbers just read on the
    /// pages of `captureID`, the book as it is (the numbers of the other pictures as kept in their records), the
    /// warning told at that picture, if any, and the number to keep on each page.
    public static func afterCapture(_ captureID: String, read: [[Int]], in manifest: BookManifest,
                                    samePage: SamePage? = nil) -> (skip: Skip?, numbers: [Int?]) {
        let all = Capture.of(manifest, reading: [captureID: read])
        guard let end = all.firstIndex(where: { $0.id == captureID }) else { return (nil, read.map { _ in nil }) }
        let upToIt = Array(all[...end])
        let walked = walk(upToIt, samePage: samePage)
        return (walked.skips.last { $0.toldAt == captureID }, walked.numbers[captureID] ?? read.map { _ in nil })
    }
}
