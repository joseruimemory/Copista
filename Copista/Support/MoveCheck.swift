import AppKit
import CopistaKit

/// The check behind `-moveCheck FOLDER`: the moves of the strip and of the library, on copies of scans in FOLDER
/// (`antes`, `destino`, `sozinho`, `sozinho2`, `sozinho3`, `sozinho4`, `colisao`, `colisao2`, `cartilha`, and `sim`,
/// pictures for the simulated scanner). It writes one line per check to FOLDER/resultado.txt (and, as it goes, to
/// FOLDER/progresso.txt), pictures of the window in the middle of a drag to FOLDER/*.png, and quits. Nothing outside
/// FOLDER is touched but the Trash, where the files of moved photographs and the emptied scans go, as in use.
///
/// The app runs hidden (`AppModel.isCheck`): no Dock icon, its window transparent and off every screen, no alert.
///
/// Three kinds of step. Through the model, as the views call it, with an undo manager of the check's own. Through the
/// AppKit views of the real window (`PageDragSourceView`, `StripDropView`) and the library's drop delegate
/// (`ScanDrop`), with the pointer where a page of the strip really is, the strip scrolled: what AppKit would hand them,
/// short of the drag session itself, which would put the dragged picture on the screen. And adversarial cases (A to
/// I), with the scans audited after each: every file of every record there, and no file left out of a record.
extension AppModel {
    func runMoveCheck(in folder: URL) async {
        Self.keepTheDisplayAwake()
        var lines: [String] = []
        let progress = folder.appendingPathComponent("progresso.txt")
        func flush() { try? (lines.joined(separator: "\n") + "\n").write(to: progress, atomically: true, encoding: .utf8) }
        func say(_ ok: Bool, _ text: String) { lines.append((ok ? "OK     " : "FALHA  ") + text); flush() }
        func note(_ text: String) { lines.append("NOTA   " + text); flush() }
        let fm = FileManager.default
        let layout = StripLayout.strip

        // MARK: Reading the scans on disk

        func ids(_ url: URL) -> [String] { (try? Book.manifestOnDisk(url))?.captures.map(\.id) ?? [] }
        func dates(_ url: URL) -> [Date] { (try? Book.manifestOnDisk(url))?.captures.map(\.date) ?? [] }
        func strip(of manifest: BookManifest?) -> [String] {
            (manifest?.orderedPages.map(\.capture.id) ?? []).reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        }
        func strip(at url: URL) -> [String] { strip(of: try? Book.manifestOnDisk(url)) }
        func shown() -> [String] { strip(of: manifest) }
        func audit(_ url: URL) -> (missing: [String], orphans: [String], ids: [String]) {
            guard let m = try? Book.manifestOnDisk(url) else { return (["(sem book.json)"], [], []) }
            var referenced = Set<String>(), missing: [String] = []
            for c in m.captures {
                for f in [c.original] + (c.extras ?? []) + c.pages.map(\.file) {
                    referenced.insert(f)
                    if !fm.fileExists(atPath: url.appendingPathComponent(f).path) { missing.append(f) }
                }
            }
            var present = Set<String>()
            for sub in ["originals", "pages"] {
                for n in (try? fm.contentsOfDirectory(atPath: url.appendingPathComponent(sub).path)) ?? [] where !n.hasPrefix(".") {
                    present.insert(sub + "/" + n)
                }
            }
            return (missing, present.subtracting(referenced).sorted(), m.captures.map(\.id))
        }
        func consistent(_ url: URL, _ what: String, allow: Set<String> = []) {
            let a = audit(url)
            let orphans = a.orphans.filter { !allow.contains($0) }
            let dup = Set(a.ids).count != a.ids.count
            say(a.missing.isEmpty && orphans.isEmpty && !dup,
                "\(what) — \(url.lastPathComponent): \(a.ids.count) capturas; em falta \(a.missing); órfãos \(orphans); repetidas \(dup)")
        }
        func isOpen(_ url: URL) -> Bool { book.map { CapturePlace.key($0.folder) == CapturePlace.key(url) } ?? false }

        // MARK: Waiting, and the undo manager

        func settle(_ ns: UInt64 = 300_000_000) async { try? await Task.sleep(nanoseconds: ns) }
        func wait(_ tries: Int = 300, _ done: () -> Bool) async -> Bool {
            for _ in 0..<tries { if done() { return true }; await settle(100_000_000) }
            return done()
        }
        func quiet() async -> Bool { await wait(1200) { self.movesPending == 0 && self.pendingProcessing == 0 } }
        func clearNotices() async { while notice != nil { noticeDismissed(); await settle(700_000_000) } }
        // In use, the undo group a registration opens closes at the end of the event (the drop, the click, the key);
        // here there are no events, so each step is a group of its own.
        var undo = UndoManager()
        undo.groupsByEvent = false
        func freshUndo() { undo = UndoManager(); undo.groupsByEvent = false }
        func act(_ body: () -> Void, until done: () -> Bool = { true }) async -> Bool {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
            let finished = await wait(600, done)
            _ = await quiet()
            await settle()
            return finished
        }
        func grouped(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }
        func undoStep() async { undo.undo(); _ = await quiet(); await settle() }
        func redoStep() async { undo.redo(); _ = await quiet(); await settle() }

        let a = folder.appendingPathComponent("antes"), b = folder.appendingPathComponent("destino")
        let alone = folder.appendingPathComponent("sozinho"), alone2 = folder.appendingPathComponent("sozinho2")
        let alone3 = folder.appendingPathComponent("sozinho3"), alone4 = folder.appendingPathComponent("sozinho4")
        let col = folder.appendingPathComponent("colisao"), col2 = folder.appendingPathComponent("colisao2")
        let cart = folder.appendingPathComponent("cartilha")
        reloadLibrary()

        // MARK: 1. In the strip, through the model: the last page to the front of the pages, undone, redone, undone.

        openBook(at: a)
        let start = shown()
        guard let last = start.last, start.count >= 4 else {
            say(false, "o livro de ensaio não tem fotografias que cheguem: \(start)")
            return finishCheck(lines, folder)
        }
        _ = await act { place(last, atRunPosition: 0, undoManager: undo) }
        let moved = [start[0], last] + start[1..<(start.count - 1)]
        say(shown() == moved, "1 arrastar na tira: \(start.joined(separator: " ")) → \(shown().joined(separator: " "))")
        say(strip(at: a) == moved, "1 a ordem nova está no book.json")
        say(undo.undoActionName == String(localized: "Undo: Move Page"), "1 o menu diz «\(undo.undoMenuItemTitle)»")
        await undoStep()
        say(shown() == start, "1 ⌘Z: \(shown().joined(separator: " "))")
        await redoStep()
        say(shown() == moved, "1 ⇧⌘Z: \(shown().joined(separator: " "))")
        await undoStep()
        _ = await act { nudge(start[1], by: 1, undoManager: undo) }
        let nudged = [start[0], start[2], start[1]] + start[3...]
        say(shown() == nudged, "1 Mover para a direita: \(shown().joined(separator: " "))")
        await undoStep()
        say(shown() == start, "1 ⌘Z: \(shown().joined(separator: " "))")

        // MARK: 2. Drags that end without a move: each leaves the strip and the book's file as they were.

        let manifestFile = a.appendingPathComponent("book.json")
        let bytes = try? Data(contentsOf: manifestFile)
        let undoBefore = undo.undoMenuItemTitle
        let pageTotal = manifest?.orderedPages.count ?? 0
        func firstPage(of id: String) -> Int { manifest.map { StripLayout.groups($0).first { $0.id == id }?.first ?? 0 } ?? 0 }
        func lastPage(of id: String) -> Int { manifest.map { StripLayout.groups($0).first { $0.id == id }?.last ?? 0 } ?? 0 }
        func gapNow() -> Int? {
            guard let manifest, let drag else { return nil }
            return StripLayout.gapIndex(in: manifest, dragging: drag.captureID, slot: drag.slot)
        }
        func unchanged(_ what: String) {
            let count = manifest?.orderedPages.count ?? -1
            say(drag == nil && gapNow() == nil && shown() == start && count == pageTotal
                && (try? Data(contentsOf: manifestFile)) == bytes && undo.undoMenuItemTitle == undoBefore,
                "2 \(what): a tira mostra as \(count) páginas de \(pageTotal), nenhuma esbatida, sem espaço aberto; "
                + "\(shown().joined(separator: " ")); o book.json ficou igual; o menu diz «\(undo.undoMenuItemTitle)»")
        }
        let held = start[2]
        sayOnStatusRow("mensagem do passo anterior")
        beginDrag(held)
        say(liveNotice == nil, "2 pegar numa página limpa a linha de estado (diz «\(liveNotice ?? "nada")»)")
        say(drag?.captureID == held && drag?.pageCount == 2, "2 pegar em \(held): \(drag.map { "\($0.pageCount) páginas" } ?? "nada")")
        dragOverStrip(at: layout.middle(of: firstPage(of: start[1])) - 5)
        let opened = gapNow()
        say(drag?.slot == 0 && opened == firstPage(of: start[1]),
            "2 por cima da metade esquerda de \(start[1]): o espaço abre antes da página \(opened.map(String.init) ?? "nenhuma")")
        dragOverStrip(at: layout.middle(of: firstPage(of: start[1])) - 5)
        say(gapNow() == opened, "2 com o espaço aberto, no mesmo ponto, o espaço fica onde está")
        endDrag()
        await settle()
        unchanged("Esc")
        beginDrag(held)
        dragOverStrip(at: layout.middle(of: firstPage(of: held)))
        let overItself = drag?.slot
        dragOverStrip(at: layout.left(of: lastPage(of: held), gap: nil, gapWidth: 0) + layout.column + layout.gutter / 2)
        let overGutter = drag?.slot
        let droppedHome = dropOnStrip(undoManager: undo)
        endDrag()
        await settle()
        say(overItself == nil && overGutter == nil && !droppedHome,
            "2 largar no mesmo sítio: sem espaço por cima dela nem na goteira a seguir, e o largar não faz nada")
        unchanged("largar no mesmo sítio")
        beginDrag(held)
        dragOverStrip(at: layout.middle(of: firstPage(of: start[1])) - 5)
        let wasOpen = gapNow() != nil
        dragLeftStrip()
        say(wasOpen && gapNow() == nil && drag != nil, "2 fora da tira: o espaço fecha e a página continua na mão")
        endDrag()
        await settle()
        unchanged("largar fora da tira")
        beginDrag(last)
        dragOverStrip(at: layout.middle(of: firstPage(of: start[1])) - 5)
        _ = await act { _ = dropOnStrip(undoManager: undo) }
        endDrag()
        say(shown() == moved && strip(at: a) == moved && drag == nil, "2 largar no espaço: \(shown().joined(separator: " ")), gravado")
        await undoStep()
        say(shown() == start, "2 ⌘Z: \(shown().joined(separator: " "))")

        // MARK: 3. To another scan, by dragging onto it: a spread to the end of «destino», undone, redone.

        let moving = start[1]
        let bBefore = strip(at: b)
        let pagesBefore = book?.manifest.captures.first { $0.id == moving }?.pages.count ?? 0
        let titleB = (try? Book.manifestOnDisk(b))?.title ?? "?"
        beginDrag(moving)
        dragOverScan(a)
        let ownRefused = drag?.scan == nil
        dragOverScan(b)
        say(ownRefused && drag?.scan?.standardizedFileURL == b.standardizedFileURL,
            "3 por cima da lista: a digitalização aberta não acende, «\(titleB)» acende")
        let arrived = await act({ _ = dropOnScan(b, undoManager: undo); endDrag() }, until: { !shown().contains(moving) })
        say(arrived && shown() == start.filter { $0 != moving },
            "3 para outra digitalização: aqui \(shown().joined(separator: " ")); lá \(bBefore.joined(separator: " ")) → \(strip(at: b).joined(separator: " "))")
        let expected = pagesBefore == 1 ? String(localized: "1 page moved to “\(titleB)”")
                                        : String(localized: "\(pagesBefore) pages moved to “\(titleB)”")
        say(liveNotice == expected, "3 a linha de estado diz «\(liveNotice ?? "nada")»")
        let target = try? Book.manifestOnDisk(b)
        let newID = target?.captures.last?.id ?? "?"
        let newPages = target?.captures.last?.pages ?? []
        say(newPages.count == pagesBefore && newPages.allSatisfy { fm.fileExists(atPath: b.appendingPathComponent($0.file).path) },
            "3 \(newID) no fim de «destino», com \(newPages.count) página(s) e os ficheiros")
        say(isOpen(a), "3 a digitalização aberta continua aberta")
        await undoStep()
        let back = shown()
        say(back.count == start.count && back.firstIndex(where: { !start.contains($0) }) == 1 && strip(at: b) == bBefore,
            "3 ⌘Z: aqui \(back.joined(separator: " ")) (no lugar que tinha, com número novo); lá \(strip(at: b).joined(separator: " "))")
        await redoStep()
        say(shown().count == start.count - 1 && strip(at: b).count == bBefore.count + 1,
            "3 ⇧⌘Z: aqui \(shown().joined(separator: " ")); lá \(strip(at: b).joined(separator: " "))")
        consistent(a, "3"); consistent(b, "3")
        // Back as it was, for the cases below, which need its three pages.
        await undoStep()
        say(shown().count == start.count, "3 ⌘Z outra vez: aqui \(shown().joined(separator: " "))")

        // MARK: 4. The last photograph of a scan: the scan goes to the Trash, the other one opens; ⌘Z brings it back.

        openBook(at: alone)
        let only = shown()
        if let id = only.first, only.count == 1 {
            let gone = await act({ transfer(id, toBookAt: b, undoManager: undo) }, until: {
                !fm.fileExists(atPath: alone.path) && isOpen(b)
            })
            say(gone, "4 a última fotografia: «sozinho» foi para o Lixo, e abriu-se «destino» (\(shown().joined(separator: " ")))")
            if gone { await undoStep() }
            say(fm.fileExists(atPath: alone.path) && ids(alone).count == 1 && isOpen(alone),
                "4 ⌘Z: «sozinho» saiu do Lixo, com \(ids(alone).joined(separator: " ")); aberta: \(book?.folder.lastPathComponent ?? "nenhuma")")
            consistent(alone, "4"); consistent(b, "4")
        } else {
            say(false, "4 «sozinho» devia ter uma fotografia: \(only)")
        }

        // MARK: V. The AppKit views of the window, on a copy of a real book with covers and spreads, the strip scrolled.

        await viewChecks(cart: cart, other: b, folder: folder, say: say, note: note)

        // MARK: A. Edge cases in the strip: past the last page, before the first, the covers, a scan of one.

        freshUndo()
        openBook(at: cart)
        await settle()
        let cart0 = ids(cart)
        let cartStrip0 = strip(at: cart)
        let run0 = manifest.map { StripLayout.groups($0).filter { $0.role == .page } } ?? []
        if let firstGroup = run0.first, let lastGroup = run0.last {
            beginDrag(firstGroup.id)
            dragOverStrip(at: layout.middle(of: lastGroup.last) + 35)
            let gapEnd = gapNow()
            let backIndex = manifest.map { StripLayout.groups($0).first { $0.role == .backCover }?.first ?? -1 } ?? -1
            say(drag?.slot == run0.count && gapEnd == backIndex,
                "A1 primeira página (\(firstGroup.id)) depois da última: lugar \(drag?.slot.map(String.init) ?? "nil") de \(run0.count), espaço antes da página \(gapEnd.map(String.init) ?? "nil") (contracapa na \(backIndex))")
            _ = await act { _ = dropOnStrip(undoManager: undo) }
            endDrag()
            let s1 = strip(at: cart)
            say(s1.first == cartStrip0.first && s1.last == cartStrip0.last && s1.count == cartStrip0.count && s1[s1.count - 2] == firstGroup.id,
                "A1 depois de largar: capa \(s1.first ?? "?"), …, \(s1.count > 1 ? s1[s1.count - 2] : "?"), contracapa \(s1.last ?? "?")")
            await undoStep()
            say(ids(cart) == cart0, "A1 ⌘Z repõe a ordem exacta do book.json")
            consistent(cart, "A1")
            beginDrag(lastGroup.id)
            dragOverStrip(at: 5)
            let leftSlot = drag?.slot
            dragOverStrip(at: layout.middle(of: firstGroup.first) - 5)
            say(leftSlot == 0 && drag?.slot == 0,
                "A2 última página (\(lastGroup.id)): por cima da capa → lugar \(leftSlot.map(String.init) ?? "nil"); antes da 1.ª → \(drag?.slot.map(String.init) ?? "nil")")
            _ = await act { _ = dropOnStrip(undoManager: undo) }
            endDrag()
            let s2 = strip(at: cart)
            say(s2.count > 1 && s2[1] == lastGroup.id && s2.first == cartStrip0.first && s2.last == cartStrip0.last,
                "A2 depois de largar: \(s2.prefix(4).joined(separator: " ")) … \(s2.last ?? "?")")
            await undoStep()
            say(ids(cart) == cart0, "A2 ⌘Z repõe a ordem exacta")
            freshUndo()
            for cover in [cartStrip0.first!, cartStrip0.last!] {
                beginDrag(cover)
                var slots = Set<String>()
                var x: CGFloat = 0
                while x < CGFloat(cartStrip0.count + 40) * layout.step { dragOverStrip(at: x); slots.insert(drag?.slot.map(String.init) ?? "nil"); x += 7 }
                let dropped = dropOnStrip(undoManager: undo)
                endDrag()
                nudge(cover, by: 1, undoManager: undo); nudge(cover, by: -1, undoManager: undo)
                say(slots == ["nil"] && !dropped && ids(cart) == cart0 && !undo.canUndo,
                    "A3 capa \(cover): lugares vistos \(slots.sorted()); largar \(dropped); ordem igual \(ids(cart) == cart0); desfazer \(undo.canUndo)")
            }
        } else {
            say(false, "A a cartilha não tem páginas")
        }
        openBook(at: alone2)
        if let one = ids(alone2).first {
            beginDrag(one)
            var slots = Set<String>()
            var x: CGFloat = -50
            while x < 2000 { dragOverStrip(at: x); slots.insert(drag?.slot.map(String.init) ?? "nil"); x += 5 }
            let dropped = dropOnStrip(undoManager: undo)
            endDrag()
            say(slots == ["nil"] && !dropped && ids(alone2) == [one] && drag == nil, "A4 uma só fotografia: lugares \(slots.sorted()), largar \(dropped)")
        }

        // MARK: B. Moves and undos in a row (⌘Z of a reorder after the undo of a move, and the redo list).

        freshUndo()
        openBook(at: a)
        let aDates0 = dates(a), bDates0 = dates(b)
        let pagesA = shown().filter { id in manifest?.captures.first { $0.id == id }?.role == .page }
        guard pagesA.count >= 3 else {
            say(false, "B «antes» devia ter três páginas: \(pagesA)")
            return finishCheck(lines, folder)
        }
        _ = await act { place(pagesA.last!, atRunPosition: 0, undoManager: undo) }
        _ = await act({ beginDrag(pagesA[0]); dragOverScan(b); _ = dropOnScan(b, undoManager: undo); endDrag() },
                      until: { !ids(a).contains(pagesA[0]) })
        _ = await act { nudge(pagesA[1], by: -1, undoManager: undo) }
        _ = await act({ transfer(pagesA[2], toBookAt: b, undoManager: undo) }, until: { !ids(a).contains(pagesA[2]) })
        let aMid = ids(a), bMid = ids(b)
        note("B depois de 4 passos: antes \(aMid.joined(separator: " ")); destino \(bMid.joined(separator: " "))")
        consistent(a, "B depois de 4 passos"); consistent(b, "B depois de 4 passos")
        var undone = 0
        while undo.canUndo && undone < 10 { await undoStep(); undone += 1 }
        say(dates(a) == aDates0 && dates(b) == bDates0 && undone == 4 && notice == nil,
            "B 4 × ⌘Z (\(undone)): antes nas posições iniciais \(dates(a) == aDates0); destino \(dates(b) == bDates0); aviso «\(notice?.text ?? "nenhum")»; antes agora \(ids(a).joined(separator: " "))")
        consistent(a, "B depois dos ⌘Z"); consistent(b, "B depois dos ⌘Z")
        var redone = 0
        var redoLog: [String] = []
        while undo.canRedo && redone < 10 {
            let name = undo.redoActionName
            await redoStep()
            redone += 1
            redoLog.append("«\(name)» → ainda há refazer: \(undo.canRedo)")
        }
        note("B refazer: " + redoLog.joined(separator: "; "))
        say(redone == 4 && ids(a).count == aMid.count && ids(b).count == bMid.count && dates(a).count == aMid.count,
            "B 4 × ⇧⌘Z (\(redone)), a lista de refazer inteira depois de refazer uma passagem: antes \(ids(a).joined(separator: " ")); destino \(ids(b).joined(separator: " "))")
        consistent(a, "B depois dos ⇧⌘Z"); consistent(b, "B depois dos ⇧⌘Z")
        undone = 0
        while undo.canUndo && undone < 10 { await undoStep(); undone += 1 }
        say(dates(a) == aDates0 && dates(b) == bDates0 && undone == 4, "B outra vez 4 × ⌘Z (\(undone)): posições iniciais \(dates(a) == aDates0 && dates(b) == bDates0)")
        consistent(a, "B no fim"); consistent(b, "B no fim")
        // The two that once failed, alone: reorder, move, ⌘Z twice; and the redo of a move keeps the rest.
        freshUndo()
        let order0 = dates(a)
        let pagesNow = shown().filter { id in manifest?.captures.first { $0.id == id }?.role == .page }
        _ = await act { place(pagesNow[2], atRunPosition: 0, undoManager: undo) }
        _ = await act({ transfer(pagesNow[2], toBookAt: b, undoManager: undo) }, until: { !ids(a).contains(pagesNow[2]) })
        await undoStep()
        await undoStep()
        say(dates(a) == order0 && notice == nil,
            "B2 arrastar, passar, ⌘Z, ⌘Z: a ordem de antes (\(dates(a) == order0)), nenhum aviso («\(notice?.text ?? "nenhum")»)")
        await redoStep()
        let redoLeft = undo.canRedo
        await redoStep()
        say(redoLeft && !ids(a).isEmpty && ids(a).count == order0.count - 1,
            "B3 ⇧⌘Z do arrasto e da passagem: depois do primeiro ainda há refazer (\(redoLeft)); antes \(ids(a).joined(separator: " "))")
        await undoStep(); await undoStep()
        say(dates(a) == order0, "B3 e outra vez ⌘Z, ⌘Z: a ordem de antes")
        consistent(a, "B3"); consistent(b, "B3")

        // MARK: C. Escape over a scan of the library: nothing written anywhere.

        openBook(at: a)
        let aBytes = try? Data(contentsOf: a.appendingPathComponent("book.json"))
        let bBytes = try? Data(contentsOf: b.appendingPathComponent("book.json"))
        beginDrag(ids(a)[1]); dragOverScan(b); endDrag(); await settle()
        say(drag == nil && (try? Data(contentsOf: a.appendingPathComponent("book.json"))) == aBytes
            && (try? Data(contentsOf: b.appendingPathComponent("book.json"))) == bBytes, "C Esc por cima de outra digitalização: nada gravado")

        // MARK: D. The same photograph dropped twice, quickly, on two scans: the second is refused, quietly.

        await clearNotices()
        freshUndo()
        let twice = ids(a)[1]
        let col2Before = ids(col2)
        grouped { transfer(twice, toBookAt: b, undoManager: undo) }
        grouped { transfer(twice, toBookAt: col2, undoManager: undo) }
        let refused = liveNotice
        _ = await wait { !ids(a).contains(twice) }
        _ = await quiet()
        say(notice == nil && refused == String(localized: "This photograph is already on its way to another scan.") && ids(col2) == col2Before,
            "D largar duas vezes: sem alerta («\(notice?.text ?? "nenhum")»); a linha de estado diz «\(refused ?? "nada")»; colisao2 \(col2Before) → \(ids(col2))")
        consistent(a, "D"); consistent(b, "D"); consistent(col2, "D")
        // Dropped again once it has gone (the strip shows it no more; the menu of a stale view, say): quietly nothing.
        grouped { transfer(twice, toBookAt: col2, undoManager: undo) }
        say(notice == nil && ids(col2) == col2Before, "D outra vez, já passada: sem alerta, nada muda («\(liveNotice ?? "nada")»)")

        // MARK: E. A file of the other scan where the copy would go: the source keeps it, said in Portuguese.

        await clearNotices()
        freshUndo()
        openBook(at: a)
        let victim = ids(a).last!
        let colIDs0 = ids(col)
        let planted = audit(col).orphans
        grouped { transfer(victim, toBookAt: col, undoManager: undo) }
        _ = await wait(100) { notice != nil || !ids(a).contains(victim) }
        _ = await quiet()
        let text = notice?.text ?? ""
        say(ids(a).contains(victim) && ids(col) == colIDs0 && text.contains("já há um ficheiro") && !text.contains("is already in")
            && !undo.canUndo,
            "E colisão: a origem fica com \(victim); o destino igual; aviso «\(text)»; nada para desfazer (\(!undo.canUndo))")
        consistent(a, "E origem"); consistent(col, "E destino", allow: Set(planted))
        await clearNotices()
        grouped { transfer(victim, toBookAt: col, undoManager: undo) }
        say(await wait(100) { !ids(a).contains(victim) }, "E segunda tentativa: passou como \(ids(col).last ?? "?")")
        _ = await quiet()
        consistent(a, "E origem 2"); consistent(col, "E destino 2", allow: Set(planted))
        // E2. nextCaptureNumber behind the captures (colisao2: next = 1, and a c0001): the next free number is used.
        await clearNotices()
        let v2 = ids(a).last!
        let col2IDs = ids(col2)
        grouped { transfer(v2, toBookAt: col2, undoManager: undo) }
        _ = await wait(100) { notice != nil || !ids(a).contains(v2) }
        _ = await quiet()
        let dup = Set(ids(col2)).count != ids(col2).count
        say(!dup && notice == nil && ids(col2).count == col2IDs.count + 1,
            "E2 número seguinte atrasado: colisao2 \(col2IDs) → \(ids(col2)); aviso «\(notice?.text ?? "nenhum")»; repetidas \(dup)")
        consistent(a, "E2 origem"); consistent(col2, "E2 destino")

        // MARK: F. The only photograph of a scan, moved and undone, twice round.

        await clearNotices()
        freshUndo()
        openBook(at: alone)
        for round in 1...2 {
            guard let id = ids(alone).first else { say(false, "F\(round) «sozinho» vazio"); break }
            let gone = await act({ beginDrag(id); dragOverScan(b); _ = dropOnScan(b, undoManager: undo); endDrag() }, until: {
                !fm.fileExists(atPath: alone.path) && isOpen(b)
            })
            say(gone, "F\(round) a última fotografia (\(id)): «sozinho» no Lixo, aberta «destino»; estado «\(liveNotice ?? "nada")»")
            consistent(b, "F\(round) destino")
            await undoStep()
            say(fm.fileExists(atPath: alone.path) && ids(alone).count == 1, "F\(round) ⌘Z: «sozinho» de volta com \(ids(alone))")
            consistent(alone, "F\(round) sozinho"); consistent(b, "F\(round) destino depois do ⌘Z")
        }

        // MARK: G. ⌘Z after the Trash was emptied (the check takes the scan out of the Trash itself).

        await clearNotices()
        freshUndo()
        openBook(at: alone2)
        if let g = ids(alone2).first {
            let bCount = ids(b).count
            let goneG = await act({ transfer(g, toBookAt: b, undoManager: undo) }, until: { !fm.fileExists(atPath: alone2.path) && isOpen(b) })
            let emptied = folder.appendingPathComponent("lixo-esvaziado", isDirectory: true)
            try? fm.createDirectory(at: emptied, withIntermediateDirectories: true)
            var movedOut = false
            if let trashed = lastTrashed, trashed.lastPathComponent.hasPrefix("sozinho2") {
                movedOut = (try? fm.moveItem(at: trashed, to: emptied.appendingPathComponent(trashed.lastPathComponent))) != nil
            }
            await undoStep()
            say(goneG && movedOut && ids(b).count == bCount + 1 && notice != nil && !fm.fileExists(atPath: alone2.path),
                "G ⌘Z com o Lixo esvaziado: destino continua com a fotografia (\(ids(b).count) = \(bCount + 1)); aviso «\(notice?.text ?? "nenhum")»")
            consistent(b, "G destino")
        }

        // MARK: H. The scan clicked in the library while the move waits behind the processing (data at risk).

        await clearNotices()
        freshUndo()
        openBook(at: cart)
        let movingH = ids(cart)[10]
        let bIDs = ids(b)
        remakeAllPages()
        grouped { beginDrag(movingH); dragOverScan(b); _ = dropOnScan(b, undoManager: undo); endDrag() }
        reloadLibrary()
        if let s = books.first(where: { CapturePlace.key($0.folder) == CapturePlace.key(b) }) { open(s) }
        let openedBefore = manifest?.captures.count ?? -1
        let doneH = await wait(1800) { !ids(cart).contains(movingH) && self.pendingProcessing == 0 && self.movesPending == 0 }
        await settle(1_000_000_000)
        let onDiskAfterMove = ids(b)
        setName("verificacao", for: bIDs.first!)
        await settle()
        let afterEdit = ids(b)
        say(doneH && afterEdit.count == bIDs.count + 1 && afterEdit == onDiskAfterMove && manifest?.captures.count == afterEdit.count,
            "H destino aberto durante a passagem: aberto com \(openedBefore); no disco depois \(onDiskAfterMove.count); depois de um nome na aberta \(afterEdit.count), a janela mostra \(manifest?.captures.count ?? -1)")
        say(afterEdit.count > bIDs.count && !ids(cart).contains(movingH), "H a fotografia \(movingH) está num book.json: \(afterEdit.last ?? "?") em «destino»")
        consistent(b, "H destino"); consistent(cart, "H origem")
        // H2. The source clicked while the move waits: the photograph must not come back into it.
        await clearNotices()
        openBook(at: cart)
        let movingH2 = ids(cart)[12]
        remakeAllPages()
        grouped { beginDrag(movingH2); dragOverScan(b); _ = dropOnScan(b, undoManager: undo); endDrag() }
        reloadLibrary()
        if let s = books.first(where: { CapturePlace.key($0.folder) == CapturePlace.key(cart) }) { open(s) }
        _ = await wait(1800) { !ids(cart).contains(movingH2) && self.pendingProcessing == 0 && self.movesPending == 0 }
        await settle(1_000_000_000)
        setName("verificacao", for: ids(cart)[2])
        await settle()
        say(!ids(cart).contains(movingH2) && manifest?.captures.contains(where: { $0.id == movingH2 }) == false,
            "H2 origem reaberta durante a passagem: depois de um nome na aberta, \(movingH2) continua fora")
        consistent(cart, "H2 origem"); consistent(b, "H2 destino")

        // MARK: I. ⌘Z of a move while the processing queue is busy: the main thread never waits for it.

        await clearNotices()
        freshUndo()
        openBook(at: cart)
        let m3 = ids(cart)[5]
        let cartBefore = dates(cart)
        _ = await act({ transfer(m3, toBookAt: b, undoManager: undo) }, until: { !ids(cart).contains(m3) })
        remakeAllPages()
        await settle(200_000_000)
        let t0 = Date()
        undo.undo()
        let blocked = Date().timeIntervalSince(t0)
        say(blocked < 0.5, String(format: "I ⌘Z com «Tratar todas de novo» a correr: a linha principal ficou parada %.2f s", blocked))
        _ = await quiet()
        say(dates(cart) == cartBefore, "I a fotografia voltou ao lugar que tinha depois do tratamento")
        consistent(cart, "I origem"); consistent(b, "I destino")

        // MARK: J. Pages made again of a photograph on its way out (its menu, while the move waits): quietly nothing.

        await clearNotices()
        freshUndo()
        openBook(at: cart)
        let m4 = ids(cart)[7]
        remakeAllPages()
        grouped { transfer(m4, toBookAt: b, undoManager: undo) }
        reprocess(m4, mode: .raw)
        let dimmed = isMovingOut(m4)
        _ = await quiet()
        await settle()
        say(dimmed && notice == nil && !ids(cart).contains(m4)
            && liveNotice == String(localized: "The photograph is no longer in this scan: nothing was made again."),
            "J fazer de novo uma fotografia a caminho de outra digitalização: esbatida \(dimmed), sem alerta («\(notice?.text ?? "nenhum")»), a linha de estado diz «\(liveNotice ?? "nada")»")
        consistent(cart, "J origem"); consistent(b, "J destino")

        // MARK: 5. Pictures taken while the last page moves out (the simulated scanner, through `takePicture`).

        await clearNotices()
        freshUndo()
        simulatorFolder = folder.appendingPathComponent("sim", isDirectory: true)
        choose(.simulator)
        let running = await wait(200) { self.isCameraRunning }
        say(running, "5 o scanner simulado a dar imagem: \(String(describing: cameraState))")
        if running {
            // 5a. The last page moved out, and a picture right after (Auto, say): the scan stays, with the picture.
            openBook(at: alone3)
            let last3 = ids(alone3)
            let bBefore5 = ids(b).count
            undo.beginUndoGrouping()
            transfer(last3[0], toBookAt: b, undoManager: undo)
            undo.endUndoGrouping()
            await takePicture()
            _ = await quiet()
            await settle(1_500_000_000)
            say(fm.fileExists(atPath: alone3.path) && ids(alone3).count == 1 && ids(alone3) != last3 && ids(b).count == bBefore5 + 1,
                "5a passar a última e fotografar logo: «sozinho3» fica, com a fotografia nova \(ids(alone3)); destino +1 (\(ids(b).count - bBefore5)); aberta «\(book?.folder.lastPathComponent ?? "nenhuma")»")
            consistent(alone3, "5a sozinho3"); consistent(b, "5a destino")
            // 5b. With no picture: the scan goes to the Trash, the other opens, and the next picture goes there.
            openBook(at: alone4)
            let last4 = ids(alone4)
            let bBefore5b = ids(b).count
            undo.beginUndoGrouping()
            transfer(last4[0], toBookAt: b, undoManager: undo)
            undo.endUndoGrouping()
            let trashed4 = await wait(300) { !fm.fileExists(atPath: alone4.path) && isOpen(b) }
            await takePicture()
            _ = await quiet()
            await settle(1_000_000_000)
            say(trashed4 && ids(b).count == bBefore5b + 2 && !fm.fileExists(atPath: alone4.path),
                "5b passar a última sem fotografar: «sozinho4» no Lixo, aberta «destino», e a fotografia seguinte foi para «destino» (+\(ids(b).count - bBefore5b))")
            consistent(b, "5b destino")
            stopCamera()
        }

        finishCheck(lines, folder)
    }

    /// The AppKit views of the strip and the library's drop, driven as AppKit and SwiftUI drive them, in the real
    /// window (hidden): the pointer put where a page of the strip is drawn, with the strip scrolled to its start, its
    /// middle and its end, the covers at the ends and the spreads two columns wide.
    private func viewChecks(cart: URL, other: URL, folder: URL, say: (Bool, String) -> Void, note: (String) -> Void) async {
        guard FileManager.default.fileExists(atPath: cart.path) else { return say(false, "V sem «cartilha»") }
        let layout = StripLayout.strip
        func settle(_ ns: UInt64 = 450_000_000) async { try? await Task.sleep(nanoseconds: ns) }
        func ids(_ url: URL) -> [String] { (try? Book.manifestOnDisk(url))?.captures.map(\.id) ?? [] }
        // With the display asleep the strip does not scroll (its animations do not run), and the checks of the views
        // would test nothing: said at once, loudly (`caffeinate -d`, started by the check, keeps it awake once on).
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            say(false, "V o ecrã do Mac está apagado: a tira não anda e as verificações das vistas não se podem fazer; repetir com o ecrã aceso")
        }
        openBook(at: cart)
        await settle(2_500_000_000)
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        guard let window = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 600 }),
              let root = window.contentView?.superview ?? window.contentView else { return say(false, "V sem janela") }
        say(window.alphaValue == 0 && !window.isKeyWindow && NSApp.isHidden && NSApp.activationPolicy() == .accessory,
            "V a janela da verificação é invisível (transparente, fora dos ecrãs em \(Int(window.frame.minX)), \(Int(window.frame.minY))), a app escondida e sem ícone na Dock")
        guard let drop = all(root).compactMap({ $0 as? StripDropView }).first, let scroll = drop.enclosingScrollView else {
            return say(false, "V a tira não tem a vista de largar")
        }
        let undo = window.undoManager
        func sources() -> [String: PageDragSourceView] {
            var found: [String: PageDragSourceView] = [:]
            for v in all(root).compactMap({ $0 as? PageDragSourceView }) where v.window != nil && !v.isHiddenOrHasHiddenAncestor {
                // The leftmost view of a photograph: its first page (a spread has one over each page).
                if let known = found[v.captureID], known.convert(known.bounds, to: nil).minX <= v.convert(v.bounds, to: nil).minX { continue }
                found[v.captureID] = v
            }
            return found
        }
        func point(_ v: NSView, _ fx: CGFloat) -> NSPoint { v.convert(NSPoint(x: v.bounds.width * fx, y: v.bounds.midY), to: nil) }
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        var sessions = 0
        PageDragSourceView.startSession = { _, _, _ in sessions += 1 }
        defer { PageDragSourceView.startSession = nil }

        // A click selects; a press moved by 2 points is still a click; the right button and Control go to the menu.
        guard let manifest = self.manifest else { return say(false, "V sem livro aberto") }
        let groups = StripLayout.groups(manifest)
        let pages = groups.filter { $0.role == .page }
        // The strip is scrolled by itself, as when a page is held near its left end: SwiftUI scrolls it, and keeps it
        // there. (Moved by hand, the clip view is put back by SwiftUI at the next change of the strip, where its scroll
        // position says.)
        func scrollLeft(by count: Int) async -> Int {
            guard let pick = groups.last(where: { $0.role == .page }) else { return 0 }
            beginDrag(pick.id)
            var moved = 0
            for _ in 0..<count {
                guard let visible = drop.visibleRange() else { break }
                let p = drop.convert(NSPoint(x: visible.lowerBound + 8, y: drop.bounds.midY), to: nil)
                _ = drop.draggingUpdated(HeldDrag(captureID: pick.id, at: p, in: window))
                await settle(UInt64((StripDropView.scrollInterval + 0.12) * 1_000_000_000))
                guard let after = drop.visibleRange(), after.lowerBound < visible.lowerBound - 1 else { break }
                moved += 1
            }
            let held = drop.visibleRange()
            drop.draggingExited(nil)
            endDrag()
            await settle(900_000_000)
            let after = drop.visibleRange()
            note("V a tira andou sozinha: com a página na mão em \(held.map { Int($0.lowerBound) } ?? -1), depois do Esc em \(after.map { Int($0.lowerBound) } ?? -1)")
            return moved
        }
        _ = scroll
        if let some = sources().first(where: { entry in manifest.captures.first { $0.id == entry.key }?.role == .page }) {
            let v = some.value, p = point(v, 0.5)
            selectedCaptureID = nil
            v.mouseDown(with: mouse(.leftMouseDown, p))
            v.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: p.x + 2, y: p.y)))
            v.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: p.x + 2, y: p.y)))
            say(selectedCaptureID == some.key && drag == nil && sessions == 0,
                "V um clique (com 2 pontos de jeito) selecciona \(some.key) e não pega nela")
        }
        say(!PageDragSourceView.takes(.rightMouseDown, modifiers: []) && !PageDragSourceView.takes(.leftMouseDown, modifiers: .control)
            && PageDragSourceView.takes(.leftMouseDragged, modifiers: []),
            "V o botão direito e o Control-clique passam para o menu da página")

        // The pointer over the pages, at three scroll positions: the gap opens before the page under it.
        let content = drop.bounds.width

        // Near the left end of what is in view, the strip moves by itself, one page (the strip as it opens, at the end).
        if let visible = drop.visibleRange(), let pick = pages.dropLast().last {
            beginDrag(pick.id)
            let p = drop.convert(NSPoint(x: visible.lowerBound + 8, y: drop.bounds.midY), to: nil)
            _ = drop.draggingUpdated(HeldDrag(captureID: pick.id, at: p, in: window))
            await settle(700_000_000)
            let after = drop.visibleRange() ?? visible
            endDrag()
            await settle()
            say(after.lowerBound < visible.lowerBound - layout.step / 2 && after.lowerBound > visible.lowerBound - layout.step * 2.5,
                "V perto da ponta esquerda, a tira andou sozinha \(Int(visible.lowerBound - after.lowerBound)) pontos para trás, uma página")
        }

        for name in ["no fim", "a meio", "no princípio"] {
            if name == "a meio" {
                let half = Int(((drop.visibleRange()?.lowerBound ?? 0) - (content - drop.viewportWidth) / 2) / layout.step)
                note("V a tira andou sozinha \(await scrollLeft(by: max(1, half))) páginas para trás")
            } else if name == "no princípio" {
                note("V a tira andou sozinha \(await scrollLeft(by: 200)) páginas para trás, até ao princípio")
            }
            let visible = drop.visibleRange() ?? 0...0
            // «No fim» and «a meio» test something only if the strip is there: with the display asleep it stays at the
            // start, and they would pass without testing anything.
            if name != "no princípio", content > drop.viewportWidth + layout.step, visible.lowerBound < layout.step {
                say(false, "V \(name): a tira não saiu do princípio (à vista \(Int(visible.lowerBound))…\(Int(visible.upperBound)) de \(Int(content))): nada testado aqui\(CGDisplayIsAsleep(CGMainDisplayID()) != 0 ? ", com o ecrã apagado" : "")")
                continue
            }
            let views = sources()
            note("V \(name): à vista \(Int(visible.lowerBound))…\(Int(visible.upperBound)) de \(Int(content)); vistas das páginas: \(views.keys.sorted().joined(separator: " "))")
            let inView = groups.filter { g in views[g.id] != nil && layout.left(of: g.first, gap: nil, gapWidth: 0) >= visible.lowerBound
                && layout.left(of: g.last, gap: nil, gapWidth: 0) + layout.column <= visible.upperBound }
            let inViewPages = inView.filter { $0.role == .page }
            guard inViewPages.count >= 4, let pick = inViewPages.first(where: { g in manifest.captures.first { $0.id == g.id }?.pages.count == 2 }) ?? inViewPages.first,
                  let pickView = views[pick.id] else {
                say(false, "V \(name): páginas à vista \(inView.map(\.id))"); continue
            }
            // Picked up by the real view: the press, then 5 points of drag.
            let p0 = point(pickView, 0.5)
            pickView.mouseDown(with: mouse(.leftMouseDown, p0))
            pickView.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: p0.x + 5, y: p0.y)))
            let pickedPages = manifest.captures.first { $0.id == pick.id }?.pages.count ?? 0
            say(drag?.captureID == pick.id && drag?.pageCount == pickedPages && sessions > 0,
                "V \(name) (de \(Int(visible.lowerBound)) a \(Int(visible.upperBound))): pegar em \(pick.id) pela vista, \(pickedPages) página(s)")
            let from = pages.firstIndex { $0.id == pick.id } ?? -1
            await settle()
            note("V \(name): depois de pegar, à vista \(drop.visibleRange().map { "\(Int($0.lowerBound))…\(Int($0.upperBound))" } ?? "?"); vistas \(sources().count)")
            var hits = 0, misses: [String] = []
            // Away from the ends of what is in view, where the strip would move by itself.
            let zone = layout.margin + layout.column / 2
            for g in inViewPages where g.id != pick.id {
                let gx = layout.left(of: g.first, gap: nil, gapWidth: 0) + layout.column * 0.25
                guard gx > visible.lowerBound + zone, gx < visible.upperBound - zone else { continue }
                drop.draggingExited(nil)
                await settle()
                guard let gv = sources()[g.id] else { misses.append("\(g.id): sem vista"); continue }
                let p = point(gv, 0.25)
                let held = HeldDrag(captureID: pick.id, at: p, in: window)
                let x = drop.contentX(of: held)
                let op = drop.draggingUpdated(held)
                let index = pages.firstIndex { $0.id == g.id } ?? -1
                let expected: Int? = index == from || index == from + 1 ? nil : index
                let wanted = layout.left(of: g.first, gap: nil, gapWidth: 0) + layout.column * 0.25
                await settle()
                let again = drop.draggingUpdated(HeldDrag(captureID: pick.id, at: p, in: window))
                if drag?.slot == expected && abs(x - wanted) < 1.5 && op == (expected == nil ? [] : .move) && again == op {
                    hits += 1
                } else {
                    misses.append("\(g.id): x \(Int(x)) (esperado \(Int(wanted))), lugar \(drag?.slot.map(String.init) ?? "nil") (esperado \(expected.map(String.init) ?? "nil"))")
                }
            }
            say(misses.isEmpty && hits >= 2,
                "V \(name): o ponteiro sobre \(hits) páginas dá o ponto da tira e o lugar certos, e o espaço não treme\(misses.isEmpty ? "" : "; erradas: " + misses.joined(separator: "; "))")
            // Over the covers, where there are: a page goes after the front cover, before the back cover.
            if let front = inView.first(where: { $0.role == .frontCover }), let fv = sources()[front.id] {
                drop.draggingExited(nil); await settle()
                _ = drop.draggingUpdated(HeldDrag(captureID: pick.id, at: point(fv, 0.5), in: window))
                say(drag?.slot == (from == 0 ? nil : 0), "V \(name): sobre a capa, o espaço abre antes da primeira página (lugar \(drag?.slot.map(String.init) ?? "nil"))")
            }
            if let backCover = inView.first(where: { $0.role == .backCover }), let bv = sources()[backCover.id] {
                drop.draggingExited(nil); await settle()
                _ = drop.draggingUpdated(HeldDrag(captureID: pick.id, at: point(bv, 0.5), in: window))
                say(drag?.slot == (from == pages.count - 1 ? nil : pages.count), "V \(name): sobre a contracapa, o espaço abre depois da última página (lugar \(drag?.slot.map(String.init) ?? "nil"))")
            }
            // Dropped by the view on the page two to the left (or right), then the session's end; undone in the window.
            let before = ids(cart)
            let targetGroup = inViewPages.first { g in
                let i = pages.firstIndex { $0.id == g.id } ?? -1
                let gx = layout.left(of: g.first, gap: nil, gapWidth: 0) + layout.column * 0.25
                return i != from && i != from + 1 && gx > visible.lowerBound + zone && gx < visible.upperBound - zone
            }
            if let targetGroup, sources()[targetGroup.id] != nil {
                drop.draggingExited(nil); await settle()
                guard let tv = sources()[targetGroup.id] else { PageDragSession.shared.finish(); continue }
                let held = HeldDrag(captureID: pick.id, at: point(tv, 0.25), in: window)
                _ = drop.draggingUpdated(held)
                let slot = drag?.slot
                let dropped = drop.performDragOperation(held)
                PageDragSession.shared.finish()
                await settle()
                let i = pages.firstIndex { $0.id == targetGroup.id } ?? -1
                let shownNow = (try? Book.manifestOnDisk(cart)).map { StripLayout.groups($0).filter { $0.role == .page }.map(\.id) } ?? []
                let landed = shownNow.firstIndex(of: pick.id)
                say(dropped && drag == nil && slot == i && landed == (i < from ? i : i - 1),
                    "V \(name): largado pela vista antes de \(targetGroup.id): \(pick.id) ficou no lugar \(landed.map { String($0 + 1) } ?? "?") das páginas, e o fim da sessão limpa o arrasto")
                // The window's undo manager groups by event: its group closes at the end of the run loop's turn.
                await settle()
                undo?.undo()
                await settle()
                say(ids(cart) == before, "V \(name): ⌘Z na janela repõe a ordem")
            } else {
                PageDragSession.shared.finish()
            }
        }

        // The library's drop (`ScanDrop`), as SwiftUI calls it: the open scan refuses, the other takes, Escape clears.
        if let pick = pages.last {
            let mine = ScanDrop(model: self, folder: cart, undoManager: undo)
            let theirs = ScanDrop(model: self, folder: other, undoManager: undo)
            say(!theirs.accepts(carriesAPhotograph: true), "V a lista não aceita nada sem uma página na mão")
            beginDrag(pick.id)
            theirs.entered()
            let lit = drag?.scan.map { CapturePlace.key($0) == CapturePlace.key(other) } ?? false
            say(!mine.accepts(carriesAPhotograph: true) && theirs.accepts(carriesAPhotograph: true) && !theirs.accepts(carriesAPhotograph: false) && lit,
                "V a lista: a digitalização aberta recusa, a outra aceita e acende")
            try? await Task.sleep(nanoseconds: 800_000_000)
            say(snapshot(folder, "2-arrastar-para-a-lista"), "V fotografia da janela: a outra digitalização acesa na lista")
            theirs.exited()
            say(drag?.scan == nil, "V a lista: o ponteiro sai e apaga-se")
            PageDragSession.shared.end = { self.endDrag() }
            PageDragSession.shared.finish()
            say(drag == nil, "V Esc: o fim da sessão limpa o arrasto")
        }

        // The pictures of the window: the gap with its arrow, and the strip after Escape.
        // The strip is at its start now: a photograph a few places on, held before the second page.
        if pages.count > 6 {
            let pick = pages[5], before = pages[1]
            beginDrag(pick.id)
            dragOverStrip(at: layout.middle(of: before.first) - 5)
            try? await Task.sleep(nanoseconds: 800_000_000)
            say(snapshot(folder, "1-arrastar-espaco-e-seta"), "V fotografia da janela: o espaço e a seta antes de \(before.id), \(pick.id) esbatida")
            endDrag()
            try? await Task.sleep(nanoseconds: 800_000_000)
            say(snapshot(folder, "3-depois-do-esc"), "V fotografia da janela depois do Esc")
        }
    }

    /// The window drawn into FOLDER/NAME.png, by the window's own views (it is transparent and off the screens: nothing
    /// reaches the screen). The library's panel is glass, which only the window server draws: its rows are drawn on
    /// their own, on the panel's colour, where they are in the window.
    private func snapshot(_ folder: URL, _ name: String) -> Bool {
        guard let window = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 600 }),
              let view = window.contentView?.superview ?? window.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        if let library = all(view).compactMap({ $0 as? NSScrollView }).first(where: {
            $0.convert($0.bounds, to: nil).minX < 20 && $0.frame.width < 400
        }), let panel = library.superview {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let frame = panel.convert(panel.bounds, to: nil)
            NSColor(Palette.panel).setFill()
            frame.fill()
            if let rows = panel.bitmapImageRepForCachingDisplay(in: panel.bounds) {
                panel.cacheDisplay(in: panel.bounds, to: rows)
                rows.draw(in: frame)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: folder.appendingPathComponent(name + ".png"))) != nil
    }

    /// `caffeinate -d` for as long as the check runs (`-w` this process): the display does not go to sleep in the middle
    /// of the checks of the views. It does not wake a display already asleep.
    static func keepTheDisplayAwake() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        p.arguments = ["-d", "-w", String(ProcessInfo.processInfo.processIdentifier)]
        try? p.run()
    }

    private func finishCheck(_ lines: [String], _ folder: URL) {
        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(to: folder.appendingPathComponent("resultado.txt"), atomically: true, encoding: .utf8)
        Self.log.info("move check:\n\(text, privacy: .public)")
        NSApp.terminate(nil)
    }
}
